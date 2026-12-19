// Builds the Quest APK from the command line (GitHub Actions runs this through
// GameCI with -executeMethod MonkeyGame.EditorTools.BuildScript.BuildAndroid).
//
// Everything is configured here in code, so the repo needs no hand-made
// settings assets: player settings (no Unity splash screen), the OpenXR loader
// with Meta Quest support, the scene, signing and the APK build.
//
// The PC versions (keyboard and mouse) are built with BuildWindows and BuildLinux.
//
// Optional command line arguments:
//   -versionName 0.2.0-build.1   -versionCode 42   -outputPath ../build/unity/MonkeyGame-Unity.apk
using System;
using System.IO;
using UnityEditor;
using UnityEditor.Build;
using UnityEditor.Build.Reporting;
using UnityEditor.SceneManagement;
using UnityEditor.XR.Management;
using UnityEditor.XR.Management.Metadata;
using UnityEditor.XR.OpenXR.Features;
using UnityEngine;
using UnityEngine.Rendering;
using UnityEngine.SceneManagement;
using UnityEngine.XR.Management;
using UnityEngine.XR.OpenXR;
using UnityEngine.XR.OpenXR.Features;
using UnityEngine.XR.OpenXR.Features.Interactions;
using UnityEngine.XR.OpenXR.Features.MetaQuestSupport;

namespace MonkeyGame.EditorTools
{
    public static class BuildScript
    {
        const string ScenePath = "Assets/Scenes/Main.unity";

        [MenuItem("Monkey Game/Build Quest APK")]
        public static void BuildAndroid()
        {
            try
            {
                string versionName = Arg("-versionName", "0.2.0-dev");
                int versionCode;
                if (!int.TryParse(Arg("-versionCode", "1"), out versionCode)) versionCode = 1;
                string output = Path.GetFullPath(Arg("-outputPath", "../build/unity/MonkeyGame-Unity.apk"));
                Directory.CreateDirectory(Path.GetDirectoryName(output));

                ConfigurePlayer(versionName, versionCode);
                ConfigureXR();
                CreateScene();

                var options = new BuildPlayerOptions
                {
                    scenes = new[] { ScenePath },
                    locationPathName = output,
                    target = BuildTarget.Android,
                    targetGroup = BuildTargetGroup.Android,
                    options = BuildOptions.None,
                };
                BuildReport report = BuildPipeline.BuildPlayer(options);
                Debug.Log("Monkey Game build: " + report.summary.result + ", " + report.summary.totalSize + " bytes -> " + output);
                if (report.summary.result != BuildResult.Succeeded)
                {
                    EditorApplication.Exit(1);
                }
            }
            catch (Exception e)
            {
                Debug.LogException(e);
                EditorApplication.Exit(1);
            }
        }

        [MenuItem("Monkey Game/Build PC (Windows)")]
        public static void BuildWindows()
        {
            BuildStandalone(BuildTarget.StandaloneWindows64, "../build/unity/win/MonkeyGame.exe");
        }

        [MenuItem("Monkey Game/Build PC (Linux)")]
        public static void BuildLinux()
        {
            BuildStandalone(BuildTarget.StandaloneLinux64, "../build/unity/linux/MonkeyGame.x86_64");
        }

        static void BuildStandalone(BuildTarget target, string defaultOutput)
        {
            try
            {
                string versionName = Arg("-versionName", "0.2.0-dev");
                string output = Path.GetFullPath(Arg("-outputPath", defaultOutput));
                Directory.CreateDirectory(Path.GetDirectoryName(output));
                if (EditorUserBuildSettings.activeBuildTarget != target)
                    EditorUserBuildSettings.SwitchActiveBuildTarget(BuildTargetGroup.Standalone, target);

                ConfigureCommon(versionName);
                PlayerSettings.SetApplicationIdentifier(NamedBuildTarget.Standalone, "com.tdort.monkeygame.unity");
                PlayerSettings.SetScriptingBackend(NamedBuildTarget.Standalone, ScriptingImplementation.Mono2x);
                PlayerSettings.fullScreenMode = FullScreenMode.FullScreenWindow;
                PlayerSettings.resizableWindow = true;
                PlayerSettings.runInBackground = true;
                PlayerSettings.usePlayerLog = true;
                PlayerSettings.visibleInBackground = true;
                // OpenXR refuses to build if its settings get loaded for the first time
                // during the build ("found in project but not yet loaded"), so load them now.
                FeatureHelpers.RefreshFeatures(BuildTargetGroup.Standalone);
                OpenXRSettings.GetSettingsForBuildTargetGroup(BuildTargetGroup.Standalone);
                DisableXR(BuildTargetGroup.Standalone);
                AssetDatabase.SaveAssets();
                CreateScene();

                var options = new BuildPlayerOptions
                {
                    scenes = new[] { ScenePath },
                    locationPathName = output,
                    target = target,
                    targetGroup = BuildTargetGroup.Standalone,
                    options = BuildOptions.None,
                };
                BuildReport report = BuildPipeline.BuildPlayer(options);
                Debug.Log("Monkey Game build: " + report.summary.result + ", " + report.summary.totalSize + " bytes -> " + output);
                if (report.summary.result != BuildResult.Succeeded) EditorApplication.Exit(1);
            }
            catch (Exception e)
            {
                Debug.LogException(e);
                EditorApplication.Exit(1);
            }
        }

        /// <summary>The PC version is flat-screen: make sure no VR runtime starts with it.</summary>
        static void DisableXR(BuildTargetGroup group)
        {
            XRGeneralSettingsPerBuildTarget perTarget;
            EditorBuildSettings.TryGetConfigObject(XRGeneralSettings.k_SettingsKey, out perTarget);
            if (perTarget == null || !perTarget.HasManagerSettingsForBuildTarget(group)) return;
            XRGeneralSettings general = perTarget.SettingsForBuildTarget(group);
            general.InitManagerOnStart = false;
            XRPackageMetadataStore.RemoveLoader(general.Manager, typeof(OpenXRLoader).FullName, group);
            EditorUtility.SetDirty(general);
        }

        /// <summary>Settings shared by every platform: name, version, no Unity splash, colours.</summary>
        static void ConfigureCommon(string versionName)
        {
            PlayerSettings.companyName = "tdort";
            PlayerSettings.productName = "Monkey Game (Unity Alpha)";
            PlayerSettings.bundleVersion = versionName;
            // No "Made with Unity" splash (allowed on Unity Personal since Unity 6).
            PlayerSettings.SplashScreen.show = false;
            PlayerSettings.SplashScreen.showUnityLogo = false;
            PlayerSettings.colorSpace = ColorSpace.Linear;
            // The Input System must be on ("Both" keeps the old input APIs working too).
            var assets = AssetDatabase.LoadAllAssetsAtPath("ProjectSettings/ProjectSettings.asset");
            if (assets != null && assets.Length > 0)
            {
                var so = new SerializedObject(assets[0]);
                var handler = so.FindProperty("activeInputHandler");
                if (handler != null)
                {
                    handler.intValue = 2;
                    so.ApplyModifiedProperties();
                }
            }
        }

        static string Arg(string name, string fallback)
        {
            string[] args = Environment.GetCommandLineArgs();
            for (int i = 0; i < args.Length - 1; i++)
                if (args[i] == name) return args[i + 1];
            return fallback;
        }

        static void ConfigurePlayer(string versionName, int versionCode)
        {
            if (EditorUserBuildSettings.activeBuildTarget != BuildTarget.Android)
                EditorUserBuildSettings.SwitchActiveBuildTarget(BuildTargetGroup.Android, BuildTarget.Android);

            PlayerSettings.companyName = "tdort";
            PlayerSettings.productName = "Monkey Game (Unity Alpha)";
            // Own package name, so it installs next to the Godot version instead of over it.
            PlayerSettings.SetApplicationIdentifier(NamedBuildTarget.Android, "com.tdort.monkeygame.unity");
            PlayerSettings.bundleVersion = versionName;
            PlayerSettings.Android.bundleVersionCode = versionCode;

            // No "Made with Unity" splash (allowed on Unity Personal since Unity 6).
            PlayerSettings.SplashScreen.show = false;
            PlayerSettings.SplashScreen.showUnityLogo = false;

            PlayerSettings.SetScriptingBackend(NamedBuildTarget.Android, ScriptingImplementation.IL2CPP);
            PlayerSettings.Android.targetArchitectures = AndroidArchitecture.ARM64;
            PlayerSettings.Android.minSdkVersion = (AndroidSdkVersions)32;
            PlayerSettings.Android.forceInternetPermission = true;
            PlayerSettings.colorSpace = ColorSpace.Linear;
            PlayerSettings.SetUseDefaultGraphicsAPIs(BuildTarget.Android, false);
            PlayerSettings.SetGraphicsAPIs(BuildTarget.Android, new[] { GraphicsDeviceType.Vulkan });
            EditorUserBuildSettings.androidBuildSubtarget = MobileTextureSubtarget.ASTC;

            // Same sideload key as the Godot builds.
            string keystore = Path.GetFullPath("../tools/sideload.keystore");
            if (File.Exists(keystore))
            {
                PlayerSettings.Android.useCustomKeystore = true;
                PlayerSettings.Android.keystoreName = keystore;
                PlayerSettings.Android.keystorePass = "monkeygame";
                PlayerSettings.Android.keyaliasName = "monkeygame";
                PlayerSettings.Android.keyaliasPass = "monkeygame";
            }

            // OpenXR needs the Input System enabled ("Both" keeps the old XR input API working too).
            var assets = AssetDatabase.LoadAllAssetsAtPath("ProjectSettings/ProjectSettings.asset");
            if (assets != null && assets.Length > 0)
            {
                var so = new SerializedObject(assets[0]);
                var handler = so.FindProperty("activeInputHandler");
                if (handler != null)
                {
                    handler.intValue = 2;
                    so.ApplyModifiedProperties();
                }
            }
            AssetDatabase.SaveAssets();
        }

        static void ConfigureXR()
        {
            XRGeneralSettingsPerBuildTarget perTarget;
            EditorBuildSettings.TryGetConfigObject(XRGeneralSettings.k_SettingsKey, out perTarget);
            if (perTarget == null)
            {
                Directory.CreateDirectory("Assets/XR");
                perTarget = ScriptableObject.CreateInstance<XRGeneralSettingsPerBuildTarget>();
                AssetDatabase.CreateAsset(perTarget, "Assets/XR/XRGeneralSettingsPerBuildTarget.asset");
                EditorBuildSettings.AddConfigObject(XRGeneralSettings.k_SettingsKey, perTarget, true);
            }
            if (!perTarget.HasManagerSettingsForBuildTarget(BuildTargetGroup.Android))
                perTarget.CreateDefaultManagerSettingsForBuildTarget(BuildTargetGroup.Android);

            XRGeneralSettings general = perTarget.SettingsForBuildTarget(BuildTargetGroup.Android);
            general.InitManagerOnStart = true;
            XRPackageMetadataStore.AssignLoader(general.Manager, typeof(OpenXRLoader).FullName, BuildTargetGroup.Android);
            EditorUtility.SetDirty(general);
            EditorUtility.SetDirty(general.Manager);
            EditorUtility.SetDirty(perTarget);
            AssetDatabase.SaveAssets();

            // Creates the OpenXR settings if needed and lists every feature.
            FeatureHelpers.RefreshFeatures(BuildTargetGroup.Android);
            OpenXRSettings openxr = OpenXRSettings.GetSettingsForBuildTargetGroup(BuildTargetGroup.Android);
            if (openxr == null) throw new Exception("OpenXR settings for Android could not be created");
            foreach (OpenXRFeature feature in openxr.GetFeatures())
            {
                if (feature is MetaQuestFeature || feature is OculusTouchControllerProfile || feature is MetaQuestTouchPlusControllerProfile)
                {
                    feature.enabled = true;
                    EditorUtility.SetDirty(feature);
                    Debug.Log("Monkey Game build: enabled OpenXR feature " + feature.GetType().Name);
                }
            }
            openxr.renderMode = OpenXRSettings.RenderMode.SinglePassInstanced;
            EditorUtility.SetDirty(openxr);
            AssetDatabase.SaveAssets();
        }

        static void CreateScene()
        {
            Directory.CreateDirectory("Assets/Scenes");
            Scene scene = EditorSceneManager.NewScene(NewSceneSetup.EmptyScene, NewSceneMode.Single);
            new GameObject("Game").AddComponent<MonkeyGame.Bootstrap>();
            EditorSceneManager.SaveScene(scene, ScenePath);
            EditorBuildSettings.scenes = new[] { new EditorBuildSettingsScene(ScenePath, true) };
        }
    }
}
