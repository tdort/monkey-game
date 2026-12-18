// Builds the whole game at startup: lighting, map, player, computer,
// networking and voice. The scene only holds this one object.
using UnityEngine;

namespace MonkeyGame
{
    public class Bootstrap : MonoBehaviour
    {
        void Awake()
        {
            Application.targetFrameRate = 90;
            QualitySettings.vSyncCount = 0;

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
            new GameObject("RemotePlayers").AddComponent<RemotePlayers>().Build();

            // Spawn: Godot (0, 0, 2) facing -Z, mirrored = (0, 0, -2) facing +Z
            var playerGo = new GameObject("Player");
            playerGo.transform.position = new Vector3(0f, 0f, -2f);
            playerGo.AddComponent<CharacterController>();
            playerGo.AddComponent<GorillaPlayer>().Build();

            var computer = new GameObject("Computer");
            computer.transform.position = new Vector3(0f, 0f, 0.6f);
            computer.AddComponent<Computer>().Build();

            new GameObject("Voice").AddComponent<Voice>().Build();
        }
    }
}
