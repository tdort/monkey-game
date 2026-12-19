// Draws the other gorillas in your room (Godot or Unity players alike) and
// plays their voices from their heads.
using System.Collections.Generic;
using UnityEngine;

namespace MonkeyGame
{
    public class RemotePlayers : MonoBehaviour
    {
        public static RemotePlayers I;
        const float Smoothing = 14f;

        class Avatar
        {
            public GameObject root;
            public Transform head, body;
            public Transform[] hands = new Transform[2];
            public TextMesh label;
            public Material fur;
            public Vector3[] tPos = new Vector3[3];
            public Quaternion[] tRot = new Quaternion[3];
            public bool hasTarget;
            public VoiceStream voice;
            public float talkTime;
            public string accessory = "";
            public GameObject accessoryNode;
        }

        readonly Dictionary<int, Avatar> _avatars = new Dictionary<int, Avatar>();

        public void Build()
        {
            I = this;
            var net = Net.I;
            net.PlayerJoined += OnJoined;
            net.PlayerLeft += OnLeft;
            net.PlayerUpdated += OnUpdated;
            net.StatesReceived += OnStates;
            net.RoomChanged += Clear;
            net.VoiceReceived += OnVoice;
            if (Accessories.I != null) Accessories.I.Changed += RefreshAccessories;
        }

        /// <summary>Ids of players we can see (for punching).</summary>
        public List<int> Targets()
        {
            var o = new List<int>();
            foreach (var kv in _avatars) if (kv.Value.hasTarget) o.Add(kv.Key);
            return o;
        }

        public Vector3 HeadPosition(int id)
        {
            Avatar a;
            return _avatars.TryGetValue(id, out a) ? a.head.position : Vector3.one * 99999f;
        }

        void SetAccessory(Avatar a, string id)
        {
            if (id == a.accessory && (a.accessoryNode != null || id.Length == 0)) return;
            a.accessory = id;
            if (a.accessoryNode != null) Destroy(a.accessoryNode);
            a.accessoryNode = null;
            if (id.Length > 0 && Accessories.I != null) a.accessoryNode = Accessories.I.Make(id, a.head);
        }

        void RefreshAccessories()
        {
            foreach (var a in _avatars.Values)
            {
                string id = a.accessory;
                a.accessory = "?";
                SetAccessory(a, id);
            }
        }

        void OnJoined(Dictionary<string, object> info)
        {
            int id = (int)Json.Num(info, "id", -1);
            if (id < 0 || id == Net.I.myId || _avatars.ContainsKey(id)) return;
            var a = new Avatar();
            a.root = new GameObject("Player_" + id);
            a.root.transform.SetParent(transform, false);
            a.fur = Art.Solid(ColorOf(info, new Color(0.35f, 0.25f, 0.2f)));
            var face = Art.Solid(new Color(0.85f, 0.7f, 0.55f));
            var eye = Art.Solid(new Color(0.05f, 0.05f, 0.05f));

            a.head = new GameObject("Head").transform;
            a.head.SetParent(a.root.transform, false);
            Art.Sphere(a.head, 0.13f, a.fur, Vector3.zero, new Vector3(1f, 0.95f, 1f));
            // face towards +Z (Unity forward)
            Art.Sphere(a.head, 0.085f, face, new Vector3(0, -0.02f, 0.08f), new Vector3(1.1f, 0.8f, 0.6f));
            Art.Sphere(a.head, 0.02f, eye, new Vector3(-0.045f, 0.03f, 0.115f), Vector3.one);
            Art.Sphere(a.head, 0.02f, eye, new Vector3(0.045f, 0.03f, 0.115f), Vector3.one);

            var body = GameObject.CreatePrimitive(PrimitiveType.Capsule);
            Destroy(body.GetComponent<Collider>());
            body.transform.SetParent(a.root.transform, false);
            body.transform.localScale = new Vector3(0.34f, 0.25f, 0.34f);
            body.GetComponent<MeshRenderer>().sharedMaterial = a.fur;
            a.body = body.transform;

            for (int i = 0; i < 2; i++)
            {
                a.hands[i] = new GameObject("Hand").transform;
                a.hands[i].SetParent(a.root.transform, false);
                Art.Sphere(a.hands[i], 0.07f, a.fur, Vector3.zero, new Vector3(1f, 0.85f, 1.15f));
            }
            // Name tag: Godot's Label3D at font size 48 x 0.003 m per pixel, with an outline
            a.label = Art.Text(a.root.transform, Json.Text(info, "name", "MONKE"), 0.144f, Color.white, TextAnchor.MiddleCenter, true);
            SetAccessory(a, Json.Text(info, "acc"));

            a.voice = a.head.gameObject.AddComponent<VoiceStream>();
            a.root.SetActive(false);
            _avatars[id] = a;
        }

        static Color ColorOf(Dictionary<string, object> info, Color fallback)
        {
            object c;
            var l = info.TryGetValue("color", out c) ? c as List<object> : null;
            if (l == null || l.Count != 3) return fallback;
            return new Color((float)Json.Num(l[0]), (float)Json.Num(l[1]), (float)Json.Num(l[2]));
        }

        void OnUpdated(Dictionary<string, object> info)
        {
            Avatar a;
            if (!_avatars.TryGetValue((int)Json.Num(info, "id", -1), out a)) return;
            if (info.ContainsKey("name")) Art.SetText(a.label, Json.Text(info, "name"));
            if (info.ContainsKey("acc")) SetAccessory(a, Json.Text(info, "acc"));
            a.fur.SetColor("_Color", ColorOf(info, a.fur.GetColor("_Color")));
        }

        void OnLeft(int id)
        {
            Avatar a;
            if (!_avatars.TryGetValue(id, out a)) return;
            Destroy(a.root);
            _avatars.Remove(id);
        }

        void Clear()
        {
            foreach (var a in _avatars.Values) Destroy(a.root);
            _avatars.Clear();
        }

        void OnStates(List<object> list)
        {
            foreach (var o in list)
            {
                var e = o as List<object>;
                if (e == null || e.Count != 22) continue;
                int id = (int)Json.Num(e[0]);
                Avatar a;
                if (id == Net.I.myId || !_avatars.TryGetValue(id, out a)) continue;
                for (int part = 0; part < 3; part++)
                {
                    int k = 1 + part * 7;
                    var p = new Vector3((float)Json.Num(e[k]), (float)Json.Num(e[k + 1]), (float)Json.Num(e[k + 2]));
                    var q = new Quaternion((float)Json.Num(e[k + 3]), (float)Json.Num(e[k + 4]), (float)Json.Num(e[k + 5]), (float)Json.Num(e[k + 6]));
                    if (q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w < 0.0001f) q = Quaternion.identity;
                    a.tPos[part] = Coords.FromGodot(p);
                    a.tRot[part] = Coords.FromGodot(Quaternion.Normalize(q));
                }
                if (!a.hasTarget)
                {
                    a.hasTarget = true;
                    a.root.SetActive(true);
                    Apply(a, 1f);
                }
            }
        }

        void OnVoice(int id, byte[] mulaw)
        {
            Avatar a;
            if (!_avatars.TryGetValue(id, out a)) return;
            a.voice.Push(mulaw);
            a.talkTime = 0.3f;
        }

        void Update()
        {
            float w = 1f - Mathf.Exp(-Smoothing * Time.deltaTime);
            var cam = PlayerBase.I != null ? PlayerBase.I.Camera : null;
            foreach (var a in _avatars.Values)
            {
                if (!a.hasTarget) continue;
                Apply(a, w);
                a.talkTime = Mathf.Max(a.talkTime - Time.deltaTime, 0f);
                a.label.color = a.talkTime > 0f ? new Color(0.5f, 1f, 0.5f) : Color.white;
                if (cam != null)
                    a.label.transform.rotation = Quaternion.LookRotation(a.label.transform.position - cam.transform.position);
            }
        }

        static void Apply(Avatar a, float w)
        {
            Transform[] parts = { a.head, a.hands[0], a.hands[1] };
            for (int i = 0; i < 3; i++)
            {
                parts[i].position = Vector3.Lerp(parts[i].position, a.tPos[i], w);
                parts[i].rotation = Quaternion.Slerp(parts[i].rotation, a.tRot[i], w);
            }
            float yaw = a.head.rotation.eulerAngles.y;
            a.body.SetPositionAndRotation(a.head.position + new Vector3(0, -0.38f, 0), Quaternion.Euler(0, yaw, 0));
            a.label.transform.position = a.head.position + new Vector3(0, 0.3f, 0);
        }
    }
}
