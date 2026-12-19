using UnityEngine;

namespace ArShooter
{
    /// <summary>Player settings, saved on the phone between sessions.</summary>
    public static class GameSettings
    {
        public static readonly int[] FpsOptions = { 30, 45, 60, 90 };

        public static int Fps
        {
            get => PlayerPrefs.GetInt("fps", 30);
            set { PlayerPrefs.SetInt("fps", value); Apply(); }
        }

        /// <summary>Aim sensitivity, 1 to 100.</summary>
        public static int Sensitivity
        {
            get => PlayerPrefs.GetInt("sens", 60);
            set { PlayerPrefs.SetInt("sens", Mathf.Clamp(value, 1, 100)); }
        }

        /// <summary>Sound volume, 0 to 100.</summary>
        public static int Volume
        {
            get => PlayerPrefs.GetInt("vol", 80);
            set { PlayerPrefs.SetInt("vol", Mathf.Clamp(value, 0, 100)); Apply(); }
        }

        public static bool Vibration
        {
            get => PlayerPrefs.GetInt("vib", 1) == 1;
            set => PlayerPrefs.SetInt("vib", value ? 1 : 0);
        }

        /// <summary>Lowers quality to keep the phone cool.</summary>
        public static bool BatterySaver
        {
            get => PlayerPrefs.GetInt("saver", 1) == 1;
            set { PlayerPrefs.SetInt("saver", value ? 1 : 0); Apply(); }
        }

        /// <summary>Camera quality for the camera modes: 0 low, 1 medium, 2 high.</summary>
        public static int CameraQuality
        {
            get => PlayerPrefs.GetInt("camq", 1);
            set => PlayerPrefs.SetInt("camq", Mathf.Clamp(value, 0, 2));
        }

        public static int BestTrainingScore
        {
            get => PlayerPrefs.GetInt("best", 0);
            set => PlayerPrefs.SetInt("best", value);
        }

        /// <summary>Refresh rate of the phone's screen, in Hz.</summary>
        public static float ScreenHz
        {
            get
            {
#if UNITY_2022_2_OR_NEWER
                return (float)Screen.currentResolution.refreshRateRatio.value;
#else
                return Screen.currentResolution.refreshRate;
#endif
            }
        }

        /// <summary>90 FPS is offered only on screens that can show it.</summary>
        public static bool Supports(int fps) => fps <= 60 || ScreenHz >= fps - 1;

        static int nativeWidth, nativeHeight;

        public static void Apply()
        {
            int fps = Fps;
            if (!Supports(fps)) fps = 60;
            QualitySettings.vSyncCount = 0;
            Application.targetFrameRate = fps;
            AudioListener.volume = Volume / 100f;

            // Battery saver draws the 3D view at 75% resolution: much less work for the GPU.
            if (Application.isMobilePlatform)
            {
                if (nativeWidth == 0) { nativeWidth = Screen.width; nativeHeight = Screen.height; }
                float scale = BatterySaver ? 0.75f : 1f;
                Screen.SetResolution((int)(nativeWidth * scale), (int)(nativeHeight * scale), true);
            }
            PlayerPrefs.Save();
        }

        public static void Vibrate()
        {
#if UNITY_ANDROID || UNITY_IOS
            if (Vibration) Handheld.Vibrate();
#endif
        }
    }
}
