// AR Shooter server: player profiles, friends, and rooms over mobile data.
//
// One WebSocket per phone.
// - Text messages are JSON: profile, friends, invites, making and joining rooms.
// - Binary messages are game packets, passed between the room maker and the others:
//   phone -> server: [int32 target][bytes]   (from a guest, always goes to the room maker)
//   server -> phone: [int32 from][bytes]
//   The room maker's target: >0 one phone, 0 everyone, <0 everyone but that phone.
//
// Profiles are kept in Supabase (table "players", see schema.sql) when SUPABASE_URL and
// SUPABASE_KEY are set; otherwise only in memory (for testing).
//
// Accounts: when GOOGLE_CLIENT_ID is set (the Web client ID from Google Cloud), a phone
// signs in once with a Google ID token; the server checks it (signature, aud, exp) and links
// the profile to the Google "sub". After that the phone uses its game id + token. Only the
// sub and the name are kept: no email, no picture.

const http = require("http");
const crypto = require("crypto");
const { WebSocketServer } = require("ws");

const PORT = process.env.PORT || 8080;
const SUPABASE_URL = (process.env.SUPABASE_URL || "").replace(/\/+$/, "");
const SUPABASE_KEY = process.env.SUPABASE_KEY || "";
const MAX_ROOM = 8;
// Supabase keys: the old service_role key is a JWT (eyJ...) and also goes in Authorization;
// the new secret key (sb_secret_...) goes only in apikey.
const DB_HEADERS = { apikey: SUPABASE_KEY };
if (SUPABASE_KEY.startsWith("eyJ")) DB_HEADERS.Authorization = `Bearer ${SUPABASE_KEY}`;
const MAX_FRIENDS = 100;
const GOOGLE_CLIENT_ID = process.env.GOOGLE_CLIENT_ID || "";
const GOOGLE_CERTS_URL = process.env.GOOGLE_CERTS_URL || "https://www.googleapis.com/oauth2/v3/certs";

// ---------------- storage ----------------

const cache = new Map(); // id -> profile

async function dbGet(id) {
  if (cache.has(id)) return cache.get(id);
  if (!SUPABASE_URL) return null;
  const r = await fetch(`${SUPABASE_URL}/rest/v1/players?id=eq.${encodeURIComponent(id)}&select=data`, {
    headers: DB_HEADERS,
  });
  if (!r.ok) throw new Error(`load ${r.status}`);
  const rows = await r.json();
  if (rows.length === 0) return null;
  const p = rows[0].data;
  cache.set(id, p);
  return p;
}

async function dbPut(p) {
  cache.set(p.id, p);
  if (!SUPABASE_URL) return;
  const r = await fetch(`${SUPABASE_URL}/rest/v1/players`, {
    method: "POST",
    headers: {
      ...DB_HEADERS,
      "Content-Type": "application/json",
      Prefer: "resolution=merge-duplicates,return=minimal",
    },
    body: JSON.stringify({ id: p.id, data: p }),
  });
  if (!r.ok) console.error("save failed", r.status, await r.text());
}

// the profile with this Google account, or null
async function dbBySub(sub) {
  for (const p of cache.values()) if (p.google_sub === sub && !p.merged_into) return p;
  if (!SUPABASE_URL) return null;
  const r = await fetch(
    `${SUPABASE_URL}/rest/v1/players?data->>google_sub=eq.${encodeURIComponent(sub)}&select=data`,
    { headers: DB_HEADERS });
  if (!r.ok) throw new Error(`find ${r.status}`);
  const rows = (await r.json()).map((x) => x.data).filter((p) => !p.merged_into);
  if (rows.length === 0) return null;
  cache.set(rows[0].id, rows[0]);
  return rows[0];
}

// an old profile moved into a Google one points to it
async function dbLive(id) {
  let p = await dbGet(id);
  if (p && p.merged_into) p = await dbGet(p.merged_into);
  return p;
}

// ---------------- Google sign-in ----------------

let googleKeys = { at: 0, keys: [] };

async function googleKey(kid) {
  const fresh = Date.now() - googleKeys.at < 3600 * 1000;
  let k = fresh && googleKeys.keys.find((x) => x.kid === kid);
  if (k) return k;
  const r = await fetch(GOOGLE_CERTS_URL);
  if (!r.ok) throw new Error(`google keys ${r.status}`);
  googleKeys = { at: Date.now(), keys: (await r.json()).keys || [] };
  return googleKeys.keys.find((x) => x.kid === kid) || null;
}

function b64json(part) {
  return JSON.parse(Buffer.from(part, "base64url").toString("utf8"));
}

// Checks a Google ID token: Google's signature, for our app, not expired.
// Returns { sub, name } or throws with a reason.
async function checkGoogleToken(token) {
  const parts = String(token || "").split(".");
  if (parts.length !== 3) throw new Error("shape");
  const head = b64json(parts[0]);
  if (head.alg !== "RS256") throw new Error("alg");
  const jwk = await googleKey(head.kid);
  if (!jwk) throw new Error("key");
  const key = crypto.createPublicKey({ key: jwk, format: "jwk" });
  const ok = crypto.verify("RSA-SHA256", Buffer.from(parts[0] + "." + parts[1]),
    key, Buffer.from(parts[2], "base64url"));
  if (!ok) throw new Error("signature");
  const c = b64json(parts[1]);
  const now = Date.now() / 1000;
  if (c.iss !== "accounts.google.com" && c.iss !== "https://accounts.google.com") throw new Error("iss");
  if (c.aud !== GOOGLE_CLIENT_ID) throw new Error("aud");
  if (!(c.exp > now - 60)) throw new Error("expired");
  if (c.iat && c.iat > now + 300) throw new Error("iat");
  if (!c.sub) throw new Error("sub");
  return { sub: String(c.sub), name: c.name || "" };
}

// The old profile (played before accounts) goes into the Google one: friends, requests, numbers.
async function mergeInto(acct, old) {
  for (const fid of old.friends) {
    if (fid === acct.id) continue;
    if (!acct.friends.includes(fid)) acct.friends.push(fid);
    const f = await dbGet(fid);
    if (!f) continue;
    f.friends = f.friends.filter((x) => x !== old.id);
    if (!f.friends.includes(acct.id)) f.friends.push(acct.id);
    f.requests = f.requests.filter((x) => x !== old.id && x !== acct.id);
    await dbPut(f);
  }
  for (const rid of old.requests) {
    if (rid !== acct.id && !acct.friends.includes(rid) && !acct.requests.includes(rid)) acct.requests.push(rid);
  }
  acct.requests = acct.requests.filter((x) => !acct.friends.includes(x));
  for (const k of ["matches", "wins", "kills"]) acct.stats[k] += old.stats[k] || 0;
  old.friends = [];
  old.requests = [];
  old.merged_into = acct.id;
  old.token = crypto.randomBytes(24).toString("hex");
  await dbPut(old);
  await dbPut(acct);
}

function newProfile(id, name) {
  return {
    id,
    token: crypto.randomBytes(24).toString("hex"),
    name: cleanName(name),
    friends: [],
    requests: [],
    stats: { matches: 0, wins: 0, kills: 0 },
    created: Date.now(),
  };
}

async function newId() {
  for (;;) {
    const id = String(crypto.randomInt(10000000, 100000000)); // 8 digits
    if (!(await dbGet(id))) return id;
  }
}

// ---------------- who is online ----------------

const online = new Map(); // id -> socket
const rooms = new Map(); // code -> { host: socket, peers: Map<peerId, socket>, next: int }

function send(ws, msg) {
  if (ws && ws.readyState === 1) ws.send(JSON.stringify(msg));
}

function cleanName(n) {
  n = String(n || "").replace(/[\u0000-\u001f]/g, "").trim().slice(0, 16);
  return n || "لاعب";
}

async function friendsList(p) {
  const list = [];
  for (const fid of p.friends) {
    const f = await dbGet(fid);
    if (!f) continue;
    const ws = online.get(fid);
    list.push({ id: fid, name: f.name, online: !!ws, in_room: !!(ws && ws.room) });
  }
  const requests = [];
  for (const rid of p.requests) {
    const r = await dbLive(rid);
    if (r) requests.push({ id: rid, name: r.name });
  }
  return { t: "friends", list, requests };
}

async function sendFriends(id) {
  const ws = online.get(id);
  if (!ws) return;
  const p = await dbGet(id);
  if (p) send(ws, await friendsList(p));
}

// tell my online friends something about me changed (online, name, in a room)
async function tellFriends(p) {
  for (const fid of p.friends) await sendFriends(fid);
}

function publicProfile(p, withToken) {
  const out = { t: "me", id: p.id, name: p.name, stats: p.stats };
  if (withToken) out.token = p.token;
  return out;
}

// ---------------- rooms ----------------

function newCode() {
  for (;;) {
    const c = String(crypto.randomInt(100000, 1000000));
    if (!rooms.has(c)) return c;
  }
}

function leaveRoom(ws) {
  const room = ws.room && rooms.get(ws.room);
  ws.room = null;
  if (!room) return;
  if (room.host === ws) {
    rooms.delete(ws.roomCode);
    for (const [, peer] of room.peers) {
      peer.room = null;
      send(peer, { t: "room_closed" });
    }
  } else {
    room.peers.delete(ws.peerId);
    send(room.host, { t: "peer_leave", id: ws.peerId });
  }
  ws.peerId = 0;
}

function relay(ws, data) {
  const room = ws.room && rooms.get(ws.room);
  if (!room || data.length < 4) return;
  const target = data.readInt32LE(0);
  const out = Buffer.from(data);
  out.writeInt32LE(ws.peerId, 0);
  if (room.host !== ws) {
    if (room.host.readyState === 1) room.host.send(out);
    return;
  }
  if (target > 0) {
    const peer = room.peers.get(target);
    if (peer && peer.readyState === 1) peer.send(out);
    return;
  }
  for (const [pid, peer] of room.peers) {
    if (target < 0 && pid === -target) continue;
    if (peer.readyState === 1) peer.send(out);
  }
}

// ---------------- messages ----------------

async function onText(ws, msg) {
  const t = msg.t;
  if (t === "hello") {
    let p = null;
    let fresh = false;
    if (msg.id && msg.token) {
      p = await dbGet(String(msg.id));
      if (p && (p.token !== msg.token || p.merged_into)) p = null;
    }
    if (GOOGLE_CLIENT_ID && msg.google) {
      // signing in with Google (the first time on this phone, or again after signing out)
      let who;
      try {
        who = await checkGoogleToken(msg.google);
      } catch (e) {
        return send(ws, { t: "auth_failed", msg: "تعذّر التحقق من حساب Google. حاول مجددًا" });
      }
      const acct = await dbBySub(who.sub);
      if (acct) {
        if (p && p.id !== acct.id && !p.google_sub) await mergeInto(acct, p);
        p = acct;
      } else if (p && !p.google_sub) {
        p.google_sub = who.sub;   // the old profile keeps its number
        await dbPut(p);
      } else {
        p = newProfile(await newId(), who.name || msg.name);
        p.google_sub = who.sub;
        await dbPut(p);
      }
      fresh = true;   // send the token: this phone may not have it
    } else if (GOOGLE_CLIENT_ID && !(p && p.google_sub)) {
      // accounts are on: playing online needs a Google sign-in
      return send(ws, { t: "sign_in_needed" });
    }
    if (!p) {
      p = newProfile(await newId(), msg.name);
      fresh = true;
      await dbPut(p);
    }
    const old = online.get(p.id);
    if (old && old !== ws) old.close(4000, "other phone");
    ws.pid = p.id;
    online.set(p.id, ws);
    send(ws, publicProfile(p, fresh));
    send(ws, await friendsList(p));
    await tellFriends(p);
    return;
  }
  if (!ws.pid) return send(ws, { t: "error", msg: "hello first" });
  const me = await dbGet(ws.pid);
  if (!me) return;

  switch (t) {
    case "name":
      me.name = cleanName(msg.name);
      await dbPut(me);
      send(ws, publicProfile(me, false));
      await tellFriends(me);
      break;

    case "friends":
      send(ws, await friendsList(me));
      break;

    case "add": {
      const f = /^\d{8}$/.test(String(msg.id || "").trim()) ? await dbLive(String(msg.id).trim()) : null;
      const fid = f ? f.id : "";
      if (!f || fid === me.id) return send(ws, { t: "notice", msg: "لم يتم العثور على هذا المعرّف" });
      if (me.friends.includes(fid)) return send(ws, { t: "notice", msg: "هو صديقك بالفعل" });
      if (me.requests.includes(fid)) {
        // they already asked me: this makes us friends
        await makeFriends(me, f);
        return send(ws, { t: "notice", msg: `أصبحت صديقًا لـ ${f.name}` });
      }
      if (f.requests.length >= MAX_FRIENDS) return send(ws, { t: "notice", msg: "تعذّر إرسال الطلب" });
      if (!f.requests.includes(me.id)) f.requests.push(me.id);
      await dbPut(f);
      await sendFriends(fid);
      send(ws, { t: "notice", msg: `تم إرسال الطلب إلى ${f.name}` });
      break;
    }

    case "accept": {
      const fid = String(msg.id || "");
      if (!me.requests.includes(fid)) return;
      const f = await dbLive(fid);
      if (!f || f.id === me.id) return;
      me.requests = me.requests.filter((x) => x !== fid);
      await makeFriends(me, f);
      break;
    }

    case "refuse":
      me.requests = me.requests.filter((x) => x !== String(msg.id));
      await dbPut(me);
      send(ws, await friendsList(me));
      break;

    case "remove": {
      const fid = String(msg.id || "");
      me.friends = me.friends.filter((x) => x !== fid);
      await dbPut(me);
      const f = await dbGet(fid);
      if (f) {
        f.friends = f.friends.filter((x) => x !== me.id);
        await dbPut(f);
        await sendFriends(fid);
      }
      send(ws, await friendsList(me));
      break;
    }

    case "stats":
      me.stats.matches += 1;
      if (msg.win) me.stats.wins += 1;
      me.stats.kills += Math.max(0, Math.min(50, parseInt(msg.kills, 10) || 0));
      await dbPut(me);
      send(ws, publicProfile(me, false));
      break;

    case "host": {
      leaveRoom(ws);
      const code = newCode();
      rooms.set(code, { host: ws, peers: new Map(), next: 2 });
      ws.room = code;
      ws.roomCode = code;
      ws.peerId = 1;
      send(ws, { t: "room", code, me: 1 });
      await tellFriends(me);
      break;
    }

    case "join": {
      const code = String(msg.code || "").trim();
      const room = rooms.get(code);
      if (!room) return send(ws, { t: "join_failed", msg: "لم يتم العثور على هذه الغرفة. تحقق من الرمز" });
      if (room.peers.size + 1 >= MAX_ROOM) return send(ws, { t: "join_failed", msg: "الغرفة ممتلئة" });
      leaveRoom(ws);
      const pid = room.next++;
      room.peers.set(pid, ws);
      ws.room = code;
      ws.roomCode = code;
      ws.peerId = pid;
      send(ws, { t: "room", code, me: pid });
      send(room.host, { t: "peer_join", id: pid });
      await tellFriends(me);
      break;
    }

    case "leave_room":
      leaveRoom(ws);
      await tellFriends(me);
      break;

    case "kick": {
      // the room maker sends a phone out of the room
      const room = ws.room && rooms.get(ws.room);
      if (!room || room.host !== ws) return;
      const peer = room.peers.get(parseInt(msg.id, 10));
      if (peer) {
        room.peers.delete(peer.peerId);
        peer.room = null;
        send(peer, { t: "room_closed" });
      }
      break;
    }

    case "invite": {
      const fid = String(msg.id || "");
      if (!ws.room || !me.friends.includes(fid)) return;
      send(online.get(fid), { t: "invite", from: me.id, name: me.name, code: ws.roomCode });
      send(ws, { t: "notice", msg: "تم إرسال الدعوة" });
      break;
    }
  }
}

async function makeFriends(a, b) {
  a.requests = a.requests.filter((x) => x !== b.id);
  b.requests = b.requests.filter((x) => x !== a.id);
  if (!a.friends.includes(b.id) && a.friends.length < MAX_FRIENDS) a.friends.push(b.id);
  if (!b.friends.includes(a.id) && b.friends.length < MAX_FRIENDS) b.friends.push(a.id);
  await dbPut(a);
  await dbPut(b);
  await sendFriends(a.id);
  await sendFriends(b.id);
}

// ---------------- server ----------------

const server = http.createServer((req, res) => {
  res.writeHead(200, { "Content-Type": "text/plain" });
  res.end("ar-shooter ok\n");
});

const wss = new WebSocketServer({ server, maxPayload: 256 * 1024 });

wss.on("connection", (ws) => {
  ws.pid = null;
  ws.room = null;
  ws.peerId = 0;
  ws.alive = true;
  ws.on("pong", () => (ws.alive = true));
  // one message at a time per phone, in order
  let chain = Promise.resolve();
  ws.on("message", (data, isBinary) => {
    if (isBinary) return relay(ws, data);
    chain = chain.then(async () => {
      let msg;
      try {
        msg = JSON.parse(data.toString());
      } catch {
        return;
      }
      try {
        await onText(ws, msg);
      } catch (e) {
        console.error("message failed", e);
        send(ws, { t: "notice", msg: "خطأ في الخادم، حاول مجددًا" });
      }
    });
  });
  ws.on("close", async () => {
    leaveRoom(ws);
    if (ws.pid && online.get(ws.pid) === ws) {
      online.delete(ws.pid);
      const p = await dbGet(ws.pid).catch(() => null);
      if (p) await tellFriends(p).catch(() => {});
    }
  });
});

// drop phones that stopped answering
setInterval(() => {
  for (const ws of wss.clients) {
    if (!ws.alive) {
      ws.terminate();
      continue;
    }
    ws.alive = false;
    ws.ping();
  }
}, 10000);

server.listen(PORT, () => {
  console.log(`listening on ${PORT}, storage: ${SUPABASE_URL ? "supabase" : "memory only"}`);
});
