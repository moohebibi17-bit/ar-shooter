using System;
using System.Collections;
using UnityEngine;
using UnityEngine.Networking;

namespace ArShooter
{
    /// <summary>
    /// Looks on GitHub for a newer build of the game. Each cloud build publishes a release
    /// named build-N with the APK. If N is newer than this app's own build number, the home
    /// screen offers the download; Android then installs it over the old one (same signing
    /// key, so settings and best scores are kept).
    /// </summary>
    public class UpdateChecker : MonoBehaviour
    {
        public const string Repo = "moohebibi17-bit/ar-shooter";

        /// <summary>This app's build number, written by the cloud build. 0 = a local build.</summary>
        public static int LocalBuild
        {
            get
            {
                var file = Resources.Load<TextAsset>("build");
                return file != null && int.TryParse(file.text.Trim(), out var n) ? n : 0;
            }
        }

        public static int LatestBuild { get; private set; }
        public static string ApkUrl { get; private set; }
        public static bool UpdateAvailable => ApkUrl != null && LatestBuild > LocalBuild;
        public static event Action Found;

        public static void Check()
        {
            if (LocalBuild == 0) return; // builds made on a computer don't look for updates
            var go = new GameObject("UpdateChecker");
            DontDestroyOnLoad(go);
            var checker = go.AddComponent<UpdateChecker>();
            checker.StartCoroutine(checker.Run());
        }

        IEnumerator Run()
        {
            using (var req = UnityWebRequest.Get("https://api.github.com/repos/" + Repo + "/releases/latest"))
            {
                req.SetRequestHeader("Accept", "application/vnd.github+json");
                req.SetRequestHeader("User-Agent", "ArShooter-Updater");
                req.timeout = 15;
                yield return req.SendWebRequest();
                if (req.result != UnityWebRequest.Result.Success) { Destroy(gameObject); yield break; }

                Release r = null;
                try { r = JsonUtility.FromJson<Release>(req.downloadHandler.text); } catch { }
                if (r != null && r.tag_name != null && r.tag_name.StartsWith("build-") &&
                    int.TryParse(r.tag_name.Substring(6), out var n) && r.assets != null)
                {
                    foreach (var a in r.assets)
                        if (a.name != null && a.name.EndsWith(".apk"))
                        {
                            LatestBuild = n;
                            ApkUrl = a.browser_download_url;
                            break;
                        }
                    if (UpdateAvailable) Found?.Invoke();
                }
            }
            Destroy(gameObject);
        }

        /// <summary>Opens the APK link: the phone downloads it, then tap it to install.</summary>
        public static void Download()
        {
            if (ApkUrl != null) Application.OpenURL(ApkUrl);
        }

#pragma warning disable 0649 // filled in by JsonUtility
        [Serializable] class Release { public string tag_name; public Asset[] assets; }
        [Serializable] class Asset { public string name; public string browser_download_url; }
#pragma warning restore 0649
    }
}
