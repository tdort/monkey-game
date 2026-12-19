// Builds the whole game at startup: lighting, map, player, computer,
// networking and voice. The scene only holds this one object.
using UnityEngine;

namespace MonkeyGame
{
    public class Bootstrap : MonoBehaviour
    {
        void Awake()
        {
#if UNITY_ANDROID
            Application.targetFrameRate = 90;
            QualitySettings.vSyncCount = 0;
#else
            QualitySettings.vSyncCount = 1;      // PC: smooth, no tearing
            Time.fixedDeltaTime = 1f / 60f;      // PC movement steps at 60 Hz like the Godot PC client
#endif

            RenderSettings.ambientMode = UnityEngine.Rendering.AmbientMode.Flat;
            RenderSettings.ambientLight = new Color(0.75f, 0.8f, 0.9f) * 0.6f;
            RenderSettings.fog = true;
            RenderSettings.fogMode = FogMode.Exponential;
            RenderSettings.fogDensity = 0.008f;
            RenderSettings.fogColor = new Color(0.6f, 0.75f, 0.9f);

            var sun = new GameObject("Sun").AddComponent<Light>();
            sun.type = LightType.Directional;
            sun.color = new Color(1f, 0.96f, 0.88f);
            sun.intensity = 1.1f;
            sun.shadows = LightShadows.None;
            // Godot's sun: rotation (-55, 35, 0) degrees, mirrored to Unity
            sun.transform.rotation = Coords.FromGodot(Quaternion.Euler(-55f, 35f, 0f));

            new GameObject("Level").AddComponent<Level>().Build();
            new GameObject("Network").AddComponent<Net>();
            new GameObject("Accessories").AddComponent<Accessories>();
            new GameObject("RemotePlayers").AddComponent<RemotePlayers>().Build();

            // Spawn: Godot (0, 0, 2) facing -Z, mirrored = (0, 0, -2) facing +Z
            var playerGo = new GameObject("Player");
            playerGo.transform.position = new Vector3(0f, 0f, -2f);
            playerGo.AddComponent<CharacterController>();
#if UNITY_ANDROID
            playerGo.AddComponent<GorillaPlayer>().Build();   // Quest: VR arm movement
#else
            playerGo.AddComponent<PcPlayer>().Build();        // Windows / Linux: keyboard and mouse
#endif
            Net.I.HitReceived += (from, v) => { if (PlayerBase.I != null) PlayerBase.I.ApplyHit(v); };

            var computer = new GameObject("Computer");
            computer.transform.position = new Vector3(0f, 0f, 0.6f);
            computer.AddComponent<Computer>().Build();

            // Ruby shop left of spawn, facing the spawn (Godot: x -3.2, turned 90 degrees)
            var shop = new GameObject("Shop");
            shop.transform.position = new Vector3(-3.2f, 0f, 0f);
            shop.transform.rotation = Quaternion.Euler(0f, -90f, 0f);
            shop.AddComponent<Shop>().Build();

            new GameObject("Voice").AddComponent<Voice>().Build();
        }
    }
}
