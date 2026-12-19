using UnityEngine;
using UnityEngine.UI;

namespace ArShooter
{
    /// <summary>
    /// Starts the app and draws the menus. Everything is built from code, so the
    /// project needs only one empty scene.
    /// </summary>
    public static class App
    {
        /// <summary>The game's name, shown on the home screen. Change it here.</summary>
        public const string GameName = "AR Shooter";

        static Canvas menu;
        static Camera menuCamera;

        [RuntimeInitializeOnLoadMethod(RuntimeInitializeLoadType.AfterSceneLoad)]
        static void Boot()
        {
            Screen.orientation = ScreenOrientation.LandscapeLeft;
            GameSettings.Apply();
            Sfx.Create();
            Ui.EnsureEventSystem();

            var camGo = new GameObject("MenuCamera");
            Object.DontDestroyOnLoad(camGo);
            menuCamera = camGo.AddComponent<Camera>();
            menuCamera.clearFlags = CameraClearFlags.SolidColor;
            menuCamera.backgroundColor = Ui.Bg;
            menuCamera.cullingMask = 0;
            menuCamera.depth = -10;

            ShowHome();
            UpdateChecker.Found += () => { if (onHome) ShowHome(); };
            UpdateChecker.Check();
        }

        static bool onHome;

        static RectTransform NewScreen()
        {
            if (menu != null) Object.Destroy(menu.gameObject);
            menu = Ui.MakeCanvas("Menu", 0);
            Object.DontDestroyOnLoad(menu.gameObject);
            menuCamera.enabled = true;
            onHome = false;
            var bg = Ui.Box(menu.transform, "Background", Ui.Bg);
            bg.sprite = null;
            bg.type = Image.Type.Simple;
            Ui.Fill(bg.rectTransform);
            return (RectTransform)menu.transform;
        }

        // ---------------- home ----------------

        public static void ShowHome()
        {
            var root = NewScreen();
            onHome = true;

            var title = Ui.Label(root, GameName, 24, Ui.Text, TextAnchor.MiddleCenter);
            Ui.Place(title.rectTransform, 0.5f, 1f, 0, -22, 400, 40);

            var settings = Ui.Button(root, "الإعدادات", Ui.Panel, Ui.Text, 14, ShowSettings);
            Ui.Place((RectTransform)settings.transform, 0f, 1f, 28, -20, 110, 44);

            // big card: battle royale with the camera (next phase)
            var br = Ui.Button(root, "", Ui.Accent, Ui.OnAccent, 14, null);
            br.interactable = false;
            var brRt = Ui.Place((RectTransform)br.transform, 1f, 0f, -28, 24, 430, 258);
            var brTag = Ui.Label(brRt, "بالكاميرا (AR)", 14, Ui.OnAccent);
            Ui.Place(brTag.rectTransform, 1f, 1f, -22, -18, 300, 24);
            var brTitle = Ui.Label(brRt, "باتل روايال", 34, Ui.OnAccent);
            Ui.Place(brTitle.rectTransform, 1f, 0.5f, -22, 14, 380, 48);
            var brSub = Ui.Label(brRt, "العبو في نفس البلاصة، شوفو بعضاكم في الكاميرا", 14, Ui.OnAccent);
            Ui.Place(brSub.rectTransform, 1f, 0.5f, -22, -22, 380, 24);
            var soon = Ui.Box(brRt, "Soon", Ui.OnAccent);
            Ui.Place(soon.rectTransform, 1f, 0f, -22, 20, 110, 42);
            var soonText = Ui.Label(soon.transform, "قريباً", 16, Ui.Accent, TextAnchor.MiddleCenter);
            Ui.Fill(soonText.rectTransform);

            // training card
            var tr = Ui.Button(root, "", Ui.Panel, Ui.Text, 14, StartTraining);
            var trRt = Ui.Place((RectTransform)tr.transform, 0f, 0f, 28, 24, 320, 258);
            var trTitle = Ui.Label(trRt, "تدريب", 30, Ui.Text);
            Ui.Place(trTitle.rectTransform, 1f, 0.5f, -22, 40, 280, 44);
            var trSub = Ui.Label(trRt, "بلا كاميرا · أهداف تتحرك 360°", 14, Ui.Muted);
            Ui.Place(trSub.rectTransform, 1f, 0.5f, -22, 6, 280, 24);
            var trBest = Ui.Label(trRt, "أحسن نتيجة " + GameSettings.BestTrainingScore, 14, Ui.Muted);
            Ui.Place(trBest.rectTransform, 1f, 0.5f, -22, -20, 280, 24);
            var play = Ui.Box(trRt, "Play", Ui.Accent);
            Ui.Place(play.rectTransform, 1f, 0f, -22, 20, 110, 42);
            var playText = Ui.Label(play.transform, "ابدا", 16, Ui.OnAccent, TextAnchor.MiddleCenter);
            Ui.Fill(playText.rectTransform);

            // version, bottom middle
            int build = UpdateChecker.LocalBuild;
            var ver = Ui.Label(root, build > 0 ? "نسخة " + build : "نسخة تجريبية", 11, Ui.Muted, TextAnchor.MiddleCenter);
            Ui.Place(ver.rectTransform, 0.5f, 0f, 0, 4, 200, 16);

            // a new build is out: offer it at the top
            if (UpdateChecker.UpdateAvailable)
            {
                var bar = Ui.Button(root, "", Ui.Green, Ui.OnAccent, 14, UpdateChecker.Download);
                Ui.Place((RectTransform)bar.transform, 0.5f, 1f, 0, -66, 330, 36);
                var barText = Ui.Label(bar.transform, "كاين تحديث جديد (نسخة " + UpdateChecker.LatestBuild + ") · اضغط باش تحمّلو", 14, Ui.OnAccent, TextAnchor.MiddleCenter);
                Ui.Fill(barText.rectTransform);
            }
        }

        static void StartTraining()
        {
            if (menu != null) Object.Destroy(menu.gameObject);
            menuCamera.enabled = false;
            Training.Begin();
        }

        // ---------------- settings ----------------

        public static void ShowSettings()
        {
            var root = NewScreen();

            var back = Ui.Button(root, "رجوع", Ui.Panel, Ui.Text, 14, ShowHome);
            Ui.Place((RectTransform)back.transform, 1f, 1f, -28, -18, 80, 44);
            var title = Ui.Label(root, "الإعدادات", 22, Ui.Text);
            Ui.Place(title.rectTransform, 1f, 1f, -122, -18, 300, 44);

            // right panel: performance
            var perf = Ui.Box(root, "Performance", Ui.Panel).rectTransform;
            Ui.Place(perf, 1f, 0f, -28, 20, 384, 290);
            Heading(perf, "الأداء", -14);

            Row(perf, "الفريمات (FPS)", -44);
            var fpsLabels = new string[GameSettings.FpsOptions.Length];
            for (int i = 0; i < fpsLabels.Length; i++) fpsLabels[i] = GameSettings.FpsOptions[i].ToString();
            var fpsRow = Ui.Segmented(perf, fpsLabels,
                () => System.Array.IndexOf(GameSettings.FpsOptions, GameSettings.Fps),
                i => GameSettings.Fps = GameSettings.FpsOptions[i],
                i => GameSettings.Supports(GameSettings.FpsOptions[i]), 352, 36, 15);
            Ui.Place(Seg(perf), 1f, 1f, -16, -76, 352, 36);
            Note(perf, GameSettings.Supports(90)
                ? "كل ما تطلع، يسخن التيليفون أكثر"
                : "الشاشة تاعك ما تدعمش 90، أكبر حاجة 60", -116);

            Row(perf, "جودة الكاميرا", -150);
            Ui.Segmented(perf, new[] { "منخفضة", "متوسطة", "عالية" },
                () => GameSettings.CameraQuality, i => GameSettings.CameraQuality = i, null, 200, 32, 13);
            Ui.Place(Seg(perf), 0f, 1f, 16, -146, 200, 32);

            Row(perf, "توفير البطارية", -200);
            Note(perf, "ينقص دقة الصورة باش يسخن أقل", -224);
            Switch(perf, -204, () => GameSettings.BatterySaver, v => GameSettings.BatterySaver = v);

            // left panel: controls and sound
            var ctl = Ui.Box(root, "Controls", Ui.Panel).rectTransform;
            Ui.Place(ctl, 0f, 0f, 28, 20, 384, 290);
            Heading(ctl, "التحكم والصوت", -14);

            Row(ctl, "حساسية الإيم", -48);
            var sensValue = Value(ctl, GameSettings.Sensitivity, -48);
            var sens = Ui.Slider(ctl, 1, 100, GameSettings.Sensitivity, v => { GameSettings.Sensitivity = (int)v; Ui.Set(sensValue, ((int)v).ToString()); });
            Ui.Place((RectTransform)sens.transform, 0.5f, 1f, 0, -80, 352, 28);

            Row(ctl, "الصوت", -124);
            var volValue = Value(ctl, GameSettings.Volume, -124);
            var vol = Ui.Slider(ctl, 0, 100, GameSettings.Volume, v => { GameSettings.Volume = (int)v; Ui.Set(volValue, ((int)v).ToString()); });
            Ui.Place((RectTransform)vol.transform, 0.5f, 1f, 0, -156, 352, 28);

            Row(ctl, "فيبرور كي تتضرب", -204);
            Switch(ctl, -204, () => GameSettings.Vibration, v => GameSettings.Vibration = v);
        }

        static RectTransform Seg(RectTransform panel) => (RectTransform)panel.GetChild(panel.childCount - 1);

        static void Heading(RectTransform panel, string text, float y)
        {
            var t = Ui.Label(panel, text, 13, Ui.Muted);
            Ui.Place(t.rectTransform, 1f, 1f, -16, y, 300, 22);
        }

        static void Row(RectTransform panel, string text, float y)
        {
            var t = Ui.Label(panel, text, 16, Ui.Text);
            Ui.Place(t.rectTransform, 1f, 1f, -16, y, 200, 28);
        }

        static void Note(RectTransform panel, string text, float y)
        {
            var t = Ui.Label(panel, text, 12, Ui.Muted);
            Ui.Place(t.rectTransform, 1f, 1f, -16, y, 352, 20);
        }

        static Text Value(RectTransform panel, int value, float y)
        {
            var t = Ui.Label(panel, value.ToString(), 15, Ui.Text, TextAnchor.MiddleLeft);
            Ui.Place(t.rectTransform, 0f, 1f, 16, y, 60, 28);
            return t;
        }

        /// <summary>An on/off switch: orange with the knob on the left when on.</summary>
        static void Switch(RectTransform panel, float y, System.Func<bool> get, System.Action<bool> set)
        {
            var b = Ui.Button(panel, "", Ui.Line, Ui.Text, 12, null);
            var rt = Ui.Place((RectTransform)b.transform, 0f, 1f, 16, y, 56, 30);
            var knob = Ui.Box(rt, "Knob", Ui.Text, Ui.Circle);
            System.Action draw = () =>
            {
                bool on = get();
                ((Image)b.targetGraphic).color = on ? Ui.Accent : Ui.Line;
                knob.color = on ? Ui.OnAccent : Ui.Muted;
                Ui.Place(knob.rectTransform, on ? 0f : 1f, 0.5f, on ? 4 : -4, 0, 22, 22);
            };
            b.onClick.AddListener(() => { set(!get()); draw(); });
            draw();
        }
    }
}
