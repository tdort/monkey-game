// The in-game computer: tap keys with your hands to type a room code, then JOIN.
// Same layout as the Godot version (positions are written in Godot's local
// coordinates and mirrored with G()).
using System.Collections.Generic;
using UnityEngine;

namespace MonkeyGame
{
    public class Computer : MonoBehaviour
    {
        const float Key = 0.1f;
        const float DeskTop = 0.32f;
        const float PressDepth = 0.06f;
        const float PressHeight = 0.09f;
        const float DeskDepth = 0.8f;
        const int MaxCode = 10, MaxName = 12;

        class KeyInfo { public string label; public Vector3 pos; public Vector2 size; public Transform mesh; public Material mat; }

        readonly List<KeyInfo> _keys = new List<KeyInfo>();
        readonly bool[] _armed = { true, true };
        bool _nameField;
        string _roomText = "", _nameText = "";
        TextMesh _screen;
        float _blink;
        AudioSource _click;
        Material _keyMat, _wideMat, _hotMat;

        static Vector3 G(float x, float y, float z) { return new Vector3(x, y, -z); }

        public void Build()
        {
            _nameText = GameSettings.Name;
            BuildDesk();
            BuildKeys();
            BuildScreen();
            _click = gameObject.AddComponent<AudioSource>();
            _click.clip = MakeClick();
            _click.spatialBlend = 1f;
            _click.playOnAwake = false;
            Net.I.StatusChanged += Refresh;
            Refresh();
        }

        void Update()
        {
            var p = GorillaPlayer.I;
            if (p != null)
            {
                for (int i = 0; i < 2; i++)
                {
                    Vector3 local = transform.InverseTransformPoint(p.HandPosition(i));
                    int k = KeyAt(local);
                    if (k >= 0 && _armed[i]) { _armed[i] = false; Press(_keys[k], i); }
                    else if (k < 0 && (local.y > DeskTop + PressHeight || !OverKeyboard(local))) _armed[i] = true;
                }
            }
            _blink += Time.deltaTime;
            if (_blink > 0.5f) { _blink = 0f; Refresh(); }
        }

        int KeyAt(Vector3 p)
        {
            if (p.y > DeskTop + PressHeight || p.y < DeskTop - PressDepth) return -1;
            for (int i = 0; i < _keys.Count; i++)
            {
                var k = _keys[i];
                if (Mathf.Abs(p.x - k.pos.x) < k.size.x * 0.5f && Mathf.Abs(p.z - k.pos.z) < k.size.y * 0.5f) return i;
            }
            return -1;
        }

        bool OverKeyboard(Vector3 p) { return Mathf.Abs(p.x) < 0.6f && Mathf.Abs(p.z) < DeskDepth * 0.5f; }

        void Press(KeyInfo k, int hand)
        {
            switch (k.label)
            {
                case "DEL":
                    if (_nameField) { if (_nameText.Length > 0) _nameText = _nameText.Substring(0, _nameText.Length - 1); }
                    else if (_roomText.Length > 0) _roomText = _roomText.Substring(0, _roomText.Length - 1);
                    break;
                case "ROOM": _nameField = false; break;
                case "NAME": _nameField = true; break;
                case "COLOR":
                    GameSettings.ColorIndex = GameSettings.ColorIndex + 1;
                    Net.I.SendProfile();
                    break;
                case "JOIN":
                    if (_nameField) { CommitName(); _nameField = false; }
                    Net.I.Join(_roomText);
                    break;
                case "LEAVE": Net.I.Leave(); break;
                case "MIC": GameSettings.Mic = !GameSettings.Mic; break;
                default:
                    if (_nameField) { if (_nameText.Length < MaxName) _nameText += k.label; }
                    else if (_roomText.Length < MaxCode) _roomText += k.label;
                    break;
            }
            if (_nameField && k.label != "NAME") CommitName();
            StartCoroutine(Flash(k));
            _click.pitch = Random.Range(0.95f, 1.1f);
            _click.Play();
            if (GorillaPlayer.I != null) GorillaPlayer.I.Haptic(hand, 0.35f, 0.04f);
            Refresh();
        }

        System.Collections.IEnumerator Flash(KeyInfo k)
        {
            var r = k.mesh.GetComponent<MeshRenderer>();
            r.sharedMaterial = _hotMat;
            k.mesh.localPosition = k.pos + new Vector3(0, -0.01f, 0);
            yield return new WaitForSeconds(0.12f);
            r.sharedMaterial = k.mat;
            k.mesh.localPosition = k.pos;
        }

        void CommitName()
        {
            if (_nameText.Length == 0) return;
            GameSettings.Name = _nameText;
            Net.I.SendProfile();
        }

        void Refresh()
        {
            if (_screen == null) return;
            var net = Net.I;
            string cursor = _blink < 0.25f ? "_" : " ";
            var lines = new List<string>
            {
                "MONKEY GAME COMPUTER  (UNITY ALPHA)",
                "",
                (_nameField ? "  " : "> ") + "ROOM:  " + _roomText + (_nameField ? "" : cursor),
                (_nameField ? "> " : "  ") + "NAME:  " + _nameText + (_nameField ? cursor : ""),
                "",
                "STATUS: " + net.status,
                net.room.Length > 0 ? string.Format("ROOM {0}  PLAYERS {1}/{2}", net.room, net.playerCount, net.maxPlayers) : "TYPE A CODE, THEN PRESS JOIN",
                "",
            };
            string mic = GameSettings.Mic ? (Voice.I != null && Voice.I.micRunning ? "ON" : "ON (NO MICROPHONE)") : "OFF (MUTED)";
            if (GameSettings.Mic && Voice.I != null && Voice.I.talking) mic += "  - TALKING";
            lines.Add("MIC: " + mic);
            _screen.text = string.Join("\n", lines.ToArray());
        }

        // --- Building ------------------------------------------------------------

        void BuildDesk()
        {
            var wood = Art.Solid(new Color(0.45f, 0.32f, 0.2f));
            var dark = Art.Solid(new Color(0.15f, 0.15f, 0.17f));
            float w = 1.2f, d = DeskDepth;
            SolidBox(G(0, DeskTop - 0.03f, -d * 0.5f + 0.02f), new Vector3(w, 0.06f, 0.04f), wood);
            SolidBox(G(0, DeskTop - 0.03f, d * 0.5f - 0.02f), new Vector3(w, 0.06f, 0.04f), wood);
            SolidBox(G(-w * 0.5f + 0.02f, DeskTop - 0.03f, 0), new Vector3(0.04f, 0.06f, d), wood);
            SolidBox(G(w * 0.5f - 0.02f, DeskTop - 0.03f, 0), new Vector3(0.04f, 0.06f, d), wood);
            Box(G(0, DeskTop - 0.05f, 0), new Vector3(w - 0.08f, 0.02f, d - 0.08f), dark, false);
            for (int x = -1; x <= 1; x += 2)
                for (int z = -1; z <= 1; z += 2)
                    SolidBox(G(x * (w * 0.5f - 0.06f), (DeskTop - 0.06f) * 0.5f, z * (d * 0.5f - 0.06f)), new Vector3(0.06f, DeskTop - 0.06f, 0.06f), wood);
            SolidBox(G(0, DeskTop + 0.2f, -d * 0.5f - 0.05f), new Vector3(0.1f, 0.4f, 0.06f), wood);
            SolidBox(G(0, DeskTop + 0.72f, -d * 0.5f - 0.08f), new Vector3(1.1f, 0.72f, 0.06f), dark);
        }

        void BuildKeys()
        {
            _keyMat = Art.Solid(new Color(0.85f, 0.85f, 0.8f));
            _wideMat = Art.Solid(new Color(0.4f, 0.65f, 0.95f));
            _hotMat = Art.Solid(new Color(0.4f, 1f, 0.45f), new Color(0.2f, 0.6f, 0.2f));
            string[] rows = { "1234567890", "QWERTYUIOP", "ASDFGHJKL", "ZXCVBNM" };
            float z = -0.29f;
            for (int r = 0; r < rows.Length; r++)
            {
                string row = rows[r];
                float x0 = -(row.Length - 1) * Key * 0.5f;
                if (r == 3) x0 -= Key;
                for (int c = 0; c < row.Length; c++) AddKey(row[c].ToString(), G(x0 + c * Key, DeskTop, z), new Vector2(Key, Key));
                if (r == 3) AddKey("DEL", G(x0 + row.Length * Key + Key * 0.5f, DeskTop, z), new Vector2(Key * 2, Key));
                z += Key;
            }
            string[] wide = { "ROOM", "NAME", "COLOR", "JOIN", "LEAVE" };
            float ww = 0.21f, wx0 = -(wide.Length - 1) * ww * 0.5f;
            for (int i = 0; i < wide.Length; i++) AddKey(wide[i], G(wx0 + i * ww, DeskTop, z + 0.01f), new Vector2(ww - 0.01f, Key));
            AddKey("MIC", G(0, DeskTop, z + 0.12f), new Vector2(0.25f, Key));
        }

        void AddKey(string label, Vector3 pos, Vector2 size)
        {
            var go = GameObject.CreatePrimitive(PrimitiveType.Cube);
            Destroy(go.GetComponent<Collider>());
            go.transform.SetParent(transform, false);
            go.transform.localPosition = pos;
            go.transform.localScale = new Vector3(size.x - 0.012f, 0.025f, size.y - 0.012f);
            var mat = label.Length > 1 ? _wideMat : _keyMat;
            go.GetComponent<MeshRenderer>().sharedMaterial = mat;
            // label lying on the key, readable from the player's side
            var holder = new GameObject("Label").transform;
            holder.SetParent(transform, false);
            holder.localPosition = pos + new Vector3(0, 0.014f, 0);
            holder.localRotation = Quaternion.Euler(90f, 0f, 0f);
            Art.Text(holder, label, label.Length == 1 ? 0.05f : 0.028f, new Color(0.1f, 0.1f, 0.1f));
            holder.SetParent(go.transform, true);
            _keys.Add(new KeyInfo { label = label, pos = pos, size = size, mesh = go.transform, mat = mat });
        }

        void BuildScreen()
        {
            Box(G(0, DeskTop + 0.72f, -DeskDepth * 0.5f - 0.045f), new Vector3(1.0f, 0.64f, 0.01f),
                Art.Solid(new Color(0.02f, 0.06f, 0.03f), new Color(0f, 0.08f, 0.02f)), false);
            var holder = new GameObject("Screen").transform;
            holder.SetParent(transform, false);
            holder.localPosition = G(-0.46f, DeskTop + 1.01f, -DeskDepth * 0.5f - 0.035f);
            _screen = Art.Text(holder, "", 0.04f, new Color(0.55f, 1f, 0.55f), TextAnchor.UpperLeft);
        }

        Transform SolidBox(Vector3 pos, Vector3 size, Material mat) { return Box(pos, size, mat, true); }

        Transform Box(Vector3 pos, Vector3 size, Material mat, bool solid)
        {
            var go = GameObject.CreatePrimitive(PrimitiveType.Cube);
            if (!solid) Destroy(go.GetComponent<Collider>());
            go.transform.SetParent(transform, false);
            go.transform.localPosition = pos;
            go.transform.localScale = size;
            go.GetComponent<MeshRenderer>().sharedMaterial = mat;
            return go.transform;
        }

        static AudioClip MakeClick()
        {
            int rate = 22050, n = (int)(rate * 0.035f);
            var data = new float[n];
            for (int i = 0; i < n; i++)
            {
                float t = (float)i / rate;
                data[i] = (Mathf.Sin(2f * Mathf.PI * 1800f * t) * 0.5f + Random.Range(-0.5f, 0.5f)) * Mathf.Exp(-t * 160f) * 0.8f;
            }
            var clip = AudioClip.Create("click", n, 1, rate, false);
            clip.SetData(data, 0);
            return clip;
        }
    }
}
