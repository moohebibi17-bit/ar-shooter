using System.Collections.Generic;
using UnityEngine;
using UnityEngine.UI;

namespace ArShooter
{
    /// <summary>
    /// Training mode, no camera: a simple yard, targets that pop up anywhere around you
    /// (360 degrees) and slide sideways. One round lasts 60 seconds.
    /// Same buttons, aim and sensitivity as the real game.
    /// </summary>
    public class Training : MonoBehaviour
    {
        const float RoundSeconds = 60f;
        const int MaxTargets = 3;
        const int StartGrenades = 2;

        PlayerLook look;
        Transform gun, muzzle;
        Vector3 gunHip = new Vector3(0.2f, -0.19f, 0.45f), gunAim = new Vector3(0f, -0.11f, 0.32f);
        float gunKick, muzzleUntil;

        readonly Weapon[] weapons = new Weapon[2];
        int current;
        int grenades;

        readonly List<Target> targets = new List<Target>();
        float nextSpawn, roundEnd, countdownEnd;
        bool running, paused, over;
        int score, shots, hits, heads;

        // interface
        Canvas canvas;
        Text timeText, scoreText, statusText, grenadeText, centerText;
        Button[] slotButtons = new Button[2];
        Image aimButton, crosshairDot;
        RectTransform[] arrows = new RectTransform[MaxTargets];
        HoldButton fire;
        GameObject pausePanel, resultPanel;
        float hitMarkUntil;

        public static void Begin()
        {
            new GameObject("Training").AddComponent<Training>();
        }

        void Start()
        {
            BuildWorld();
            look = PlayerLook.Create(new Vector3(0, 1.6f, 0));
            look.transform.SetParent(transform, true);
            BuildGun();
            BuildHud();
            Restart();
        }

        void OnDestroy()
        {
            if (canvas != null) Destroy(canvas.gameObject);
            foreach (var t in targets) if (t != null) Destroy(t.gameObject);
            Time.timeScale = 1f;
            Screen.sleepTimeout = SleepTimeout.SystemSetting;
        }

        // ---------------- world ----------------

        void BuildWorld()
        {
            RenderSettings.ambientMode = UnityEngine.Rendering.AmbientMode.Flat;
            RenderSettings.ambientLight = new Color(0.62f, 0.62f, 0.62f);
            RenderSettings.fog = false;

            var sun = new GameObject("Sun").AddComponent<Light>();
            sun.type = LightType.Directional;
            sun.shadows = LightShadows.None; // shadows cost a lot on phones
            sun.intensity = 0.9f;
            sun.transform.rotation = Quaternion.Euler(50, -30, 0);
            sun.transform.SetParent(transform);

            var ground = Block("Ground", new Vector3(0, -0.05f, 0), new Vector3(70, 0.1f, 70), Ui.Hex(0x9B917F));
            ground.GetComponent<Collider>().enabled = true;

            // a ring of low buildings around the yard, so turning around has landmarks
            var wall = Ui.Hex(0xCDB896);
            var window = Ui.Hex(0x5E6F7C);
            for (int i = 0; i < 12; i++)
            {
                float a = i * 30f;
                var dir = Quaternion.Euler(0, a, 0) * Vector3.forward;
                float h = 4f + (i % 3) * 1.5f;
                var b = Block("Building", dir * 26f + Vector3.up * h / 2f, new Vector3(13.5f, h, 2f), wall);
                b.transform.rotation = Quaternion.LookRotation(dir);
                for (int w = -1; w <= 1; w++)
                {
                    var win = Block("Window", Vector3.zero, new Vector3(1.4f, 1.8f, 0.1f), window);
                    win.transform.SetParent(b.transform, false);
                    win.transform.localPosition = new Vector3(w * 4f / 13.5f, 0.15f, -0.52f);
                    win.transform.localScale = new Vector3(1.4f / 13.5f, 1.8f / h, 0.1f / 2f);
                }
            }
            // a few crates for depth
            var crate = Ui.Hex(0x8A6A48);
            for (int i = 0; i < 6; i++)
            {
                var dir = Quaternion.Euler(0, i * 60f + 25f, 0) * Vector3.forward;
                Block("Crate", dir * (17f + (i % 2) * 3f) + Vector3.up * 0.6f, Vector3.one * 1.2f, crate);
            }
        }

        static MaterialPropertyBlock block;

        GameObject Block(string name, Vector3 pos, Vector3 size, Color color)
        {
            var go = GameObject.CreatePrimitive(PrimitiveType.Cube);
            go.name = name;
            go.transform.SetParent(transform);
            go.transform.position = pos;
            go.transform.localScale = size;
            var r = go.GetComponent<Renderer>();
            r.shadowCastingMode = UnityEngine.Rendering.ShadowCastingMode.Off;
            r.receiveShadows = false;
            if (block == null) block = new MaterialPropertyBlock();
            block.SetColor("_Color", color);
            r.SetPropertyBlock(block);
            return go;
        }

        void BuildGun()
        {
            gun = new GameObject("Gun").transform;
            gun.SetParent(look.transform, false);
            gun.localPosition = gunHip;
            var dark = Ui.Hex(0x2B2E31);
            Piece(gun, new Vector3(0, 0, 0.05f), new Vector3(0.05f, 0.07f, 0.42f), dark);
            Piece(gun, new Vector3(0, -0.07f, 0.0f), new Vector3(0.04f, 0.1f, 0.06f), Ui.Hex(0x3A3F44));
            Piece(gun, new Vector3(0, -0.06f, -0.12f), new Vector3(0.04f, 0.09f, 0.05f), dark);
            muzzle = Piece(gun, new Vector3(0, 0, 0.3f), new Vector3(0.08f, 0.08f, 0.08f), Ui.Accent, PrimitiveType.Sphere).transform;
            muzzle.gameObject.SetActive(false);
        }

        GameObject Piece(Transform parent, Vector3 pos, Vector3 size, Color c, PrimitiveType type = PrimitiveType.Cube)
        {
            var go = GameObject.CreatePrimitive(type);
            Destroy(go.GetComponent<Collider>());
            go.transform.SetParent(parent, false);
            go.transform.localPosition = pos;
            go.transform.localScale = size;
            var r = go.GetComponent<Renderer>();
            r.shadowCastingMode = UnityEngine.Rendering.ShadowCastingMode.Off;
            if (block == null) block = new MaterialPropertyBlock();
            block.SetColor("_Color", c);
            r.SetPropertyBlock(block);
            return go;
        }

        // ---------------- interface ----------------

        void BuildHud()
        {
            canvas = Ui.MakeCanvas("TrainingHud", 10);
            var root = (RectTransform)canvas.transform;

            // empty screen = drag to fine-tune aim
            var pad = Ui.Box(root, "LookPad", new Color(0, 0, 0, 0));
            pad.raycastTarget = true;
            Ui.Fill(pad.rectTransform);
            pad.gameObject.AddComponent<LookPad>().Look = look;

            // crosshair
            var cross = Ui.Place(Ui.Node(root, "Crosshair"), 0.5f, 0.5f, 0, 0, 40, 40);
            crosshairDot = Ui.Box(cross, "Dot", Color.white, Ui.Circle);
            Ui.Place(crosshairDot.rectTransform, 0.5f, 0.5f, 0, 0, 5, 5);
            foreach (var p in new[] { new Vector4(0, 12, 2.5f, 9), new Vector4(0, -12, 2.5f, 9), new Vector4(12, 0, 9, 2.5f), new Vector4(-12, 0, 9, 2.5f) })
                Ui.Place(Ui.Box(cross, "Bar", Color.white, Ui.Circle).rectTransform, 0.5f, 0.5f, p.x, p.y, p.z, p.w);

            // arrows that point to targets you cannot see
            for (int i = 0; i < arrows.Length; i++)
            {
                // a chevron: two short bars meeting at the tip
                var a = Ui.Place(Ui.Node(root, "Arrow"), 0.5f, 0.5f, 0, 0, 30, 30);
                var l = Ui.Box(a, "L", Ui.Accent, Ui.Circle);
                Ui.Place(l.rectTransform, 0.5f, 0.5f, -5, 0, 6, 20).localRotation = Quaternion.Euler(0, 0, -40);
                var r = Ui.Box(a, "R", Ui.Accent, Ui.Circle);
                Ui.Place(r.rectTransform, 0.5f, 0.5f, 5, 0, 6, 20).localRotation = Quaternion.Euler(0, 0, 40);
                arrows[i] = a;
                a.gameObject.SetActive(false);
            }

            // top: time and points
            timeText = Pill(root, 0.5f, 1f, 58, -10, 116);
            scoreText = Pill(root, 0.5f, 1f, -58, -10, 116);
            centerText = Ui.Label(root, "", 44, Color.white, TextAnchor.MiddleCenter);
            Ui.Place(centerText.rectTransform, 0.5f, 0.5f, 0, 60, 400, 60);
            statusText = Ui.Label(root, "", 15, Color.white, TextAnchor.MiddleCenter);
            Ui.Place(statusText.rectTransform, 0.5f, 0.5f, 0, -42, 300, 24);

            var pause = Ui.Button(root, "II", Ui.Glass, Color.white, 16, Pause);
            Ui.Place((RectTransform)pause.transform, 1f, 1f, -16, -10, 44, 44);
            var tag = Ui.Label(root, "تدريب", 13, Color.white, TextAnchor.MiddleCenter);
            var tagBg = Ui.Box(root, "TagBg", Ui.Glass);
            Ui.Place(tagBg.rectTransform, 0f, 1f, 16, -10, 70, 26);
            tag.transform.SetParent(tagBg.transform, false);
            Ui.Fill(tag.rectTransform);

            // left: aim (tap to aim, tap again to stop)
            var aim = Ui.Button(root, "إيم", Color.white, Color.white, 17, ToggleAim, Ui.Circle);
            aimButton = (Image)aim.targetGraphic;
            Ui.Place((RectTransform)aim.transform, 0f, 0f, 44, 54, 88, 88);
            Ui.Ring(aimButton, Color.white, Ui.Glass, 3);

            // right: fire, reload, grenade
            fire = Ui.Hold(root, "", Color.white, Color.white, 14);
            Ui.Place((RectTransform)fire.transform, 1f, 0f, -36, 54, 88, 88);
            Ui.Ring(fire.GetComponent<Image>(), Color.white, new Color(1f, 0.35f, 0.3f, 0.85f), 3);
            var fireIcon = Ui.Box(fire.transform, "Icon", Color.white, Ui.Circle);
            Ui.Place(fireIcon.rectTransform, 0.5f, 0.5f, 0, 0, 16, 16);
            fire.Pressed += () => { if (!CurrentWeapon.Def.Automatic) TryFire(); };

            var reload = Ui.Button(root, "ريلود", Color.white, Color.white, 11, Reload, Ui.Circle);
            Ui.Place((RectTransform)reload.transform, 1f, 0f, -142, 50, 50, 50);
            Ui.Ring((Image)reload.targetGraphic, new Color(1, 1, 1, 0.7f), Ui.Glass, 2);

            var nade = Ui.Button(root, "", Color.white, Color.white, 11, ThrowGrenade, Ui.Circle);
            Ui.Place((RectTransform)nade.transform, 1f, 0f, -52, 156, 50, 50);
            Ui.Ring((Image)nade.targetGraphic, new Color(1, 1, 1, 0.7f), Ui.Glass, 2);
            grenadeText = Ui.Label(nade.transform, "", 11, Color.white, TextAnchor.MiddleCenter);
            Ui.Fill(grenadeText.rectTransform);

            // bottom middle: the two weapons
            for (int i = 0; i < 2; i++)
            {
                int idx = i;
                var b = Ui.Button(root, "", Ui.Glass, Color.white, 13, () => Switch(idx));
                Ui.Place((RectTransform)b.transform, 0.5f, 0f, i == 0 ? 71 : -71, 14, 136, 44);
                slotButtons[i] = b;
                var t = Ui.Label(b.transform, "", 13, Color.white, TextAnchor.MiddleCenter);
                Ui.Fill(t.rectTransform);
            }
        }

        Text Pill(RectTransform root, float ax, float ay, float x, float y, float w)
        {
            var bg = Ui.Box(root, "Pill", Ui.Glass);
            Ui.Place(bg.rectTransform, ax, ay, x, y, w, 28);
            var t = Ui.Label(bg.transform, "", 14, Color.white, TextAnchor.MiddleCenter);
            Ui.Fill(t.rectTransform);
            return t;
        }

        // ---------------- round ----------------

        Weapon CurrentWeapon => weapons[current];

        void Restart()
        {
            foreach (var t in targets) if (t != null) Destroy(t.gameObject);
            targets.Clear();
            weapons[0] = new Weapon(WeaponDef.Rifle());
            weapons[1] = new Weapon(WeaponDef.Pistol());
            current = 0;
            grenades = StartGrenades;
            score = shots = hits = heads = 0;
            look.Aiming = false;
            look.Recenter();
            over = false;
            paused = false;
            Time.timeScale = 1f;
            if (pausePanel != null) Destroy(pausePanel);
            if (resultPanel != null) Destroy(resultPanel);
            countdownEnd = Time.time + 3f;
            running = false;
            Screen.sleepTimeout = SleepTimeout.NeverSleep;
        }

        void Update()
        {
            if (paused || over) { RefreshHud(); return; }
            float now = Time.time;

            if (!running)
            {
                float left = countdownEnd - now;
                Ui.Set(centerText, left > 0 ? Mathf.CeilToInt(left).ToString() : "");
                if (left <= 0)
                {
                    running = true;
                    roundEnd = now + RoundSeconds;
                    nextSpawn = now;
                }
            }
            else
            {
                if (now >= nextSpawn) SpawnTarget();
                if (now >= roundEnd) EndRound();
            }

            foreach (var w in weapons) w.Tick(now);
            if (CurrentWeapon.Mag == 0 && CurrentWeapon.StartReload(now))
                Sfx.Play(Sfx.I.Reload); // empty magazine: reload by itself
            if (fire.Held && CurrentWeapon.Def.Automatic) TryFire();

            // gun sway back after each shot, and move to the middle when aiming
            gunKick = Mathf.Lerp(gunKick, 0, Time.deltaTime * 18f);
            gun.localPosition = Vector3.Lerp(gun.localPosition, look.Aiming ? gunAim : gunHip, Time.deltaTime * 14f) - Vector3.forward * gunKick;
            if (muzzle.gameObject.activeSelf && now > muzzleUntil) muzzle.gameObject.SetActive(false);

            RefreshHud();
        }

        void SpawnTarget()
        {
            targets.RemoveAll(t => t == null);
            nextSpawn = Time.time + Random.Range(0.7f, 1.3f);
            if (targets.Count >= MaxTargets) return;
            var t = Target.Spawn(Vector3.zero, Random.Range(0f, 360f), Random.Range(7f, 16f),
                                 Random.Range(-2.2f, 2.2f), Random.Range(2.6f, 3.6f));
            t.transform.SetParent(transform, true);
            t.Killed += OnKilled;
            targets.Add(t);
        }

        void OnKilled(Target t, bool head)
        {
            score += head ? 150 : 100;
            if (head) heads++;
            hitMarkUntil = Time.time + 0.12f;
            GameSettings.Vibrate();
        }

        void TryFire()
        {
            if (!running) return;
            float now = Time.time;
            var w = CurrentWeapon;
            if (w.Reloading) return;
            if (w.Mag == 0)
            {
                if (w.Reserve == 0 && fire.Held) Sfx.Play(Sfx.I.Empty, 0.6f);
                return;
            }
            if (!w.CanFire(now)) return;
            w.OnFired(now);
            shots++;
            Sfx.Play(w.Def.Sound(), 0.8f);
            look.Kick(w.Def.Recoil * (look.Aiming ? 0.6f : 1f));
            gunKick = 0.05f;
            muzzle.gameObject.SetActive(true);
            muzzleUntil = now + 0.04f;

            float spread = w.Def.Spread * (look.Aiming ? 0.2f : 1f);
            var cam = look.Cam.transform;
            var dir = Quaternion.AngleAxis(Random.Range(-spread, spread), cam.up) *
                      Quaternion.AngleAxis(Random.Range(-spread, spread), cam.right) * cam.forward;
            if (Physics.Raycast(cam.position, dir, out var hit, 100f))
            {
                var part = hit.collider.GetComponent<TargetPart>();
                if (part != null && part.Owner != null && part.Owner.Alive)
                {
                    hits++;
                    Sfx.Play(part.IsHead ? Sfx.I.Head : Sfx.I.Hit);
                    part.Owner.Hit(part.IsHead);
                }
            }
        }

        void Reload()
        {
            if (CurrentWeapon.StartReload(Time.time)) Sfx.Play(Sfx.I.Reload);
        }

        void Switch(int idx)
        {
            if (idx == current) return;
            CurrentWeapon.CancelReload();
            current = idx;
            Sfx.Play(Sfx.I.Click);
        }

        void ToggleAim()
        {
            look.Aiming = !look.Aiming;
            Sfx.Play(Sfx.I.Click, 0.5f);
        }

        void ThrowGrenade()
        {
            if (!running || grenades <= 0) return;
            grenades--;
            var cam = look.Cam.transform;
            var g = Grenade.Throw(cam.position, cam.forward);
            g.transform.SetParent(transform, true);
        }

        void EndRound()
        {
            running = false;
            over = true;
            foreach (var t in targets) if (t != null) Destroy(t.gameObject);
            targets.Clear();
            bool best = score > GameSettings.BestTrainingScore;
            if (best) GameSettings.BestTrainingScore = score;
            Ui.Set(centerText, "");
            ShowResults(best);
        }

        // ---------------- hud refresh ----------------

        void RefreshHud()
        {
            float left = running ? Mathf.Max(0, roundEnd - Time.time) : (over ? 0 : RoundSeconds);
            int s = Mathf.CeilToInt(left);
            Ui.Set(timeText, "الوقت " + (s / 60) + ":" + (s % 60).ToString("00"));
            Ui.Set(scoreText, "النقاط " + score);

            for (int i = 0; i < 2; i++)
            {
                var w = weapons[i];
                var t = slotButtons[i].GetComponentInChildren<Text>();
                Ui.Set(t, w.Def.Name + "   " + w.Mag + " / " + w.Reserve);
                var img = (Image)slotButtons[i].targetGraphic;
                img.color = i == current ? new Color(0.055f, 0.067f, 0.078f, 0.88f) : Ui.Glass;
                t.color = i == current ? Ui.Accent : Ui.Muted;
            }

            var cw = CurrentWeapon;
            string status = cw.Reloading ? "ريلود..." : (cw.Mag == 0 && cw.Reserve == 0 ? "ما بقاش الرصاص: بدّل السلاح" : "");
            Ui.Set(statusText, status);
            Ui.Set(grenadeText, "نيدة ×" + grenades);

            aimButton.transform.GetChild(0).GetComponent<Image>().color = look.Aiming ? new Color(1f, 0.54f, 0.24f, 0.9f) : Ui.Glass;
            crosshairDot.color = Time.time < hitMarkUntil ? Ui.Red : Color.white;
            crosshairDot.rectTransform.sizeDelta = Vector2.one * (Time.time < hitMarkUntil ? 10 : 5);

            UpdateArrows();
        }

        void UpdateArrows()
        {
            int shown = 0;
            var cam = look.Cam;
            var half = ((RectTransform)canvas.transform).rect.size * 0.5f;
            foreach (var t in targets)
            {
                if (t == null || !t.Alive || shown >= arrows.Length) continue;
                var local = cam.transform.InverseTransformPoint(t.transform.position + Vector3.up);
                var vp = cam.WorldToViewportPoint(t.transform.position + Vector3.up);
                bool visible = vp.z > 0 && vp.x > 0.05f && vp.x < 0.95f && vp.y > 0.05f && vp.y < 0.95f;
                if (visible) continue;
                var dir = new Vector2(local.x, local.y);
                if (dir.sqrMagnitude < 0.0001f) dir = Vector2.right;
                dir.Normalize();
                var a = arrows[shown++];
                a.gameObject.SetActive(true);
                a.anchoredPosition = new Vector2(dir.x * (half.x - 40), dir.y * (half.y - 40));
                a.localRotation = Quaternion.Euler(0, 0, Mathf.Atan2(dir.y, dir.x) * Mathf.Rad2Deg - 90f);
            }
            for (int i = shown; i < arrows.Length; i++) arrows[i].gameObject.SetActive(false);
        }

        // ---------------- panels ----------------

        void Pause()
        {
            if (over || paused) return;
            paused = true;
            Time.timeScale = 0f;
            pausePanel = Panel("وقفت اللعب", null, out var box);
            Row(box, -60, "كمّل", Ui.Accent, Ui.OnAccent, () => { paused = false; Time.timeScale = 1f; Destroy(pausePanel); });
            Row(box, -114, "عاود من الأول", Ui.Line, Ui.Text, Restart);
            Row(box, -168, "الرئيسية", Ui.Line, Ui.Text, Quit);
        }

        void ShowResults(bool best)
        {
            int acc = shots > 0 ? Mathf.RoundToInt(100f * hits / shots) : 0;
            resultPanel = Panel(best ? "رقم جديد!" : "كمل الوقت", "النقاط " + score, out var box);
            var line = Ui.Label(box, "ضربات " + hits + " من " + shots + "   ·   الدقة " + acc + "%   ·   في الراس " + heads, 14, Ui.Muted, TextAnchor.MiddleCenter);
            Ui.Place(line.rectTransform, 0.5f, 1f, 0, -96, 380, 22);
            var bestLine = Ui.Label(box, "أحسن نتيجة " + GameSettings.BestTrainingScore, 13, Ui.Muted, TextAnchor.MiddleCenter);
            Ui.Place(bestLine.rectTransform, 0.5f, 1f, 0, -120, 380, 20);
            Row(box, -150, "عاود", Ui.Accent, Ui.OnAccent, Restart);
            Row(box, -204, "الرئيسية", Ui.Line, Ui.Text, Quit);
        }

        GameObject Panel(string title, string big, out RectTransform box)
        {
            var dim = Ui.Box(canvas.transform, "Panel", new Color(0, 0, 0, 0.6f));
            dim.raycastTarget = true;
            Ui.Fill(dim.rectTransform);
            var card = Ui.Box(dim.transform, "Card", Ui.Panel);
            box = Ui.Place(card.rectTransform, 0.5f, 0.5f, 0, 0, 420, big != null ? 270 : 230);
            var t = Ui.Label(box, title, 20, Ui.Text, TextAnchor.MiddleCenter);
            Ui.Place(t.rectTransform, 0.5f, 1f, 0, big != null ? -14 : -16, 380, 30);
            if (big != null)
            {
                var b = Ui.Label(box, big, 32, Ui.Accent, TextAnchor.MiddleCenter);
                Ui.Place(b.rectTransform, 0.5f, 1f, 0, -46, 380, 44);
            }
            return dim.gameObject;
        }

        void Row(RectTransform box, float y, string text, Color bg, Color fg, UnityEngine.Events.UnityAction action)
        {
            var b = Ui.Button(box, text, bg, fg, 16, action);
            Ui.Place((RectTransform)b.transform, 0.5f, 1f, 0, y, 300, 46);
        }

        void Quit()
        {
            Destroy(gameObject);
            App.ShowHome();
        }
    }
}
