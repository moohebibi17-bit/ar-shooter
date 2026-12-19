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
    const r = await dbGet(rid);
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
      if (p && p.token !== msg.token) p = null;
    }
    if (!p) {
      p = {
        id: await newId(),
        token: crypto.randomBytes(24).toString("hex"),
        name: cleanName(msg.name),
        friends: [],
        requests: [],
        stats: { matches: 0, wins: 0, kills: 0 },
        created: Date.now(),
      };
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
      const fid = String(msg.id || "").trim();
      const f = /^\d{8}$/.test(fid) ? await dbGet(fid) : null;
      if (!f || fid === me.id) return send(ws, { t: "notice", msg: "ما لقيناش هذا الـ ID" });
      if (me.friends.includes(fid)) return send(ws, { t: "notice", msg: "راهو صاحبك من قبل" });
      if (me.requests.includes(fid)) {
        // they already asked me: this makes us friends
        await makeFriends(me, f);
        return send(ws, { t: "notice", msg: `ولّيتو صحاب مع ${f.name}` });
      }
      if (f.requests.length >= MAX_FRIENDS) return send(ws, { t: "notice", msg: "ما قدرناش نبعثو الطلب" });
      if (!f.requests.includes(me.id)) f.requests.push(me.id);
      await dbPut(f);
      await sendFriends(fid);
      send(ws, { t: "notice", msg: `بعثنا الطلب لـ ${f.name}` });
      break;
    }

    case "accept": {
      const fid = String(msg.id || "");
      const f = await dbGet(fid);
      if (!f || !me.requests.includes(fid)) return;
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
      if (!room) return send(ws, { t: "join_failed", msg: "ما لقيناش هذي الروم. شوف الكود" });
      if (room.peers.size + 1 >= MAX_ROOM) return send(ws, { t: "join_failed", msg: "الروم عامرة" });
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
      send(ws, { t: "notice", msg: "بعثنا العرض" });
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
        send(ws, { t: "notice", msg: "مشكل في السيرفر، عاود" });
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
}, 20000);

server.listen(PORT, () => {
  console.log(`listening on ${PORT}, storage: ${SUPABASE_URL ? "supabase" : "memory only"}`);
});
