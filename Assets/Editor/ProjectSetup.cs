using System.IO;
using UnityEditor;
using UnityEditor.Build.Reporting;
using UnityEditor.SceneManagement;
using UnityEngine;
#if UNITY_2021_2_OR_NEWER
using UnityEditor.Build;
#endif

namespace ArShooter.EditorTools
{
    /// <summary>
    /// Prepares the project the first time it opens (scene, phone settings) and adds a
    /// "Game" menu at the top of Unity with: Setup Project, and Build Android APK.
    /// </summary>
    [InitializeOnLoad]
    public static class ProjectSetup
    {
        const string ScenePath = "Assets/Scenes/Main.unity";
        const string AppId = "com.arshooter.game";
        const string ApkPath = "Builds/ArShooter.apk";

        static ProjectSetup()
        {
            EditorApplication.delayCall += () =>
            {
                if (!File.Exists(ScenePath)) Setup();
            };
        }

        [MenuItem("Game/Setup Project")]
        public static void Setup()
        {
            // 1) one empty scene: the game builds everything else from code
            if (!File.Exists(ScenePath))
            {
                Directory.CreateDirectory("Assets/Scenes");
                var scene = EditorSceneManager.NewScene(NewSceneSetup.EmptyScene, NewSceneMode.Single);
                EditorSceneManager.SaveScene(scene, ScenePath);
                AssetDatabase.Refresh();
            }
            EditorBuildSettings.scenes = new[] { new EditorBuildSettingsScene(ScenePath, true) };
            if (EditorSceneManager.GetActiveScene().path != ScenePath)
                EditorSceneManager.OpenScene(ScenePath);

            // 2) phone settings: landscape only, light build
            PlayerSettings.companyName = "ArShooter";
            PlayerSettings.productName = App.GameName;
            PlayerSettings.defaultInterfaceOrientation = UIOrientation.LandscapeLeft;
            PlayerSettings.allowedAutorotateToPortrait = false;
            PlayerSettings.allowedAutorotateToPortraitUpsideDown = false;
            PlayerSettings.allowedAutorotateToLandscapeLeft = true;
            PlayerSettings.allowedAutorotateToLandscapeRight = false;
            PlayerSettings.Android.minSdkVersion = AndroidSdkVersions.AndroidApiLevel24;
            PlayerSettings.Android.targetArchitectures = AndroidArchitecture.ARM64;
#if UNITY_2021_2_OR_NEWER
            PlayerSettings.SetApplicationIdentifier(NamedBuildTarget.Android, AppId);
            PlayerSettings.SetScriptingBackend(NamedBuildTarget.Android, ScriptingImplementation.IL2CPP);
            PlayerSettings.SetApplicationIdentifier(NamedBuildTarget.iOS, AppId);
#else
            PlayerSettings.SetApplicationIdentifier(BuildTargetGroup.Android, AppId);
            PlayerSettings.SetScriptingBackend(BuildTargetGroup.Android, ScriptingImplementation.IL2CPP);
            PlayerSettings.SetApplicationIdentifier(BuildTargetGroup.iOS, AppId);
#endif
            // the camera mode will need the camera; ask in plain words
            PlayerSettings.iOS.cameraUsageDescription = "اللعبة تستعمل الكاميرا باش تشوف البلاصة واللاعبين";

            AssetDatabase.SaveAssets();
            Debug.Log("[Game] Project is set up. Press Play to try it, or Game > Build Android APK.");
        }

        [MenuItem("Game/Build Android APK")]
        public static void BuildAndroid()
        {
            Setup();
            if (EditorUserBuildSettings.activeBuildTarget != BuildTarget.Android &&
                !EditorUserBuildSettings.SwitchActiveBuildTarget(BuildTargetGroup.Android, BuildTarget.Android))
            {
                EditorUtility.DisplayDialog("Android",
                    "Unity could not switch to Android. Install the Android Build Support module from Unity Hub (Installs > your version > Add modules), then try again.", "OK");
                return;
            }
            Directory.CreateDirectory("Builds");
            var report = BuildPipeline.BuildPlayer(new BuildPlayerOptions
            {
                scenes = new[] { ScenePath },
                locationPathName = ApkPath,
                target = BuildTarget.Android,
                options = BuildOptions.None,
            });
            if (report.summary.result == BuildResult.Succeeded)
            {
                Debug.Log("[Game] APK ready: " + Path.GetFullPath(ApkPath));
                EditorUtility.RevealInFinder(ApkPath);
            }
            else
            {
                Debug.LogError("[Game] Build failed: " + report.summary.result + ". See the errors above in the Console.");
            }
        }
    }
}
