// The in-game computer (port of scripts/computer.gd). VR players tap the keys with
// their hands, PC players click them. Same layout, text sizes and font as the Godot
// version. Positions are written in Godot's local coordinates and mirrored with G().
//
//   0-9 A-Z      type into the selected field
//   DEL          delete a letter
//   ROOM / NAME  choose which field you're typing in
//   COLOR        next fur colour
//   JOIN / LEAVE join the typed room code / leave the room
//   WEAR         cycle through the accessories that are out
//   RAGDOLL      allow / block ragdoll (B on VR, F on PC)
//   COMFORT      VR comfort vignette on / off
//   MIC - / +    your own microphone volume, 50% - 400%
//   MIC          mute / unmute your microphone
using System.Collections.Generic;
using UnityEngine;

namespace MonkeyGame
{
    public class Computer : MonoBehaviour
    {
        public static Computer I;

        const float Key = 0.1f;
        const float DeskTop = 0.32f;
        const float PressDepth = 0.06f;
        const float PressHeight = 0.09f;
        const float DeskDepth = 0.8f;
        const int MaxCode = 10, MaxName = 12;

        class KeyInfo
        {
            public string label;
            public Vector3 pos;     // Unity local position of the key's top centre
            public Vector2 size;    // x across, y along the depth
            public Transform root;  // moves down when pressed
            public MeshRenderer cap;
            public Material mat;
            public float flash;
        }

        readonly List<KeyInfo> _keys = new List<KeyInfo>();
        readonly bool[] _armed = { true, true };
        bool _nameField;
        string _roomText = "", _nameText = "";
        TextMesh _screen, _board;
        float _blink, _boardTimer, _screenTimer;
        AudioSource _click;
        Material _keyMat, _wideMat, _hotMat;

        static Vector3 G(float x, float y, float z) { return new Vector3(x, y, -z); }

        public void Build()
        {
            I = this;
            _nameText = GameSettings.Name;
            BuildDesk();
            BuildKeys();
            BuildScreen();
            BuildBoard();
            _click = gameObject.AddComponent<AudioSource>();
            _click.clip = MakeClick();
            _click.spatialBlend = 1f;
            _click.playOnAwake = false;
            Net.I.StatusChanged += Refresh;
            GameSettings.Changed += Refresh;
            if (Accessories.I != null) Accessories.I.Changed += RefreshBoard;
            Refresh();
            RefreshBoard();
        }

        void Update()
        {
            // VR hands press keys by pushing down into them. PC players click instead.
            var p = PlayerBase.I;
            if (p != null && p.IsVR && !p.IsRagdolled)
            {
                for (int i = 0; i < 2; i++)
                {
                    Vector3 local = transform.InverseTransformPoint(p.HandPosition(i));
                    int k = KeyAt(local);
                    if (k >= 0 && _armed[i]) { _armed[i] = false; Press(_keys[k], i); }
                    else if (k < 0 && (local.y > DeskTop + PressHeight || !OverKeyboard(local))) _armed[i] = true;
                }
            }
            foreach (var k in _keys)
            {
                if (k.flash <= 0f) continue;
                k.flash -= Time.deltaTime;
                if (k.flash <= 0f)
                {
                    k.cap.sharedMaterial = k.mat;
                    k.root.localPosition = k.pos;
                }
            }
            _blink += Time.deltaTime;
            if (_blink > 0.5f) _blink = 0f;
            _screenTimer += Time.deltaTime;
            if (_screenTimer >= 0.1f) { _screenTimer = 0f; Refresh(); }
            _boardTimer += Time.deltaTime;
            if (_boardTimer >= 1f) { _boardTimer = 0f; RefreshBoard(); }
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

        // --- Mouse clicks (PC players) ---------------------------------------------

        /// <summary>Which key a ray from a PC player's eye hits, or -1.</summary>
        public int RayKey(Vector3 from, Vector3 dir, float maxDist)
        {
            Vector3 lf = transform.InverseTransformPoint(from);
            Vector3 ld = transform.InverseTransformDirection(dir).normalized;
            float top = DeskTop + 0.0125f;
            if (ld.y >= -0.0001f) return -1;
            float t = (top - lf.y) / ld.y;
            if (t < 0f || t > maxDist) return -1;
            Vector3 hit = lf + ld * t;
            for (int i = 0; i < _keys.Count; i++)
            {
                var k = _keys[i];
                if (Mathf.Abs(hit.x - k.pos.x) < k.size.x * 0.5f && Mathf.Abs(hit.z - k.pos.z) < k.size.y * 0.5f) return i;
            }
            return -1;
        }

        public void PressIndex(int i, int hand)
        {
            if (i >= 0 && i < _keys.Count) Press(_keys[i], hand);
        }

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
                case "WEAR": NextAccessory(); break;
                case "RAGDOLL": GameSettings.Ragdoll = !GameSettings.Ragdoll; break;
                case "COMFORT": GameSettings.Comfort = !GameSettings.Comfort; break;
                case "MIC": GameSettings.Mic = !GameSettings.Mic; break;
                case "MIC -": GameSettings.MicGain = GameSettings.MicGain - GameSettings.MicGainStep; break;
                case "MIC +": GameSettings.MicGain = GameSettings.MicGain + GameSettings.MicGainStep; break;
                default:
                    if (_nameField) { if (_nameText.Length < MaxName) _nameText += k.label; }
                    else if (_roomText.Length < MaxCode) _roomText += k.label;
                    break;
            }
            if (_nameField && k.label != "NAME") CommitName();
            // Feedback: key dips and lights up, click, buzz.
            k.cap.sharedMaterial = _hotMat;
            k.root.localPosition = k.pos + new Vector3(0f, -0.01f, 0f);
            k.flash = 0.12f;
            _click.pitch = Random.Range(0.95f, 1.1f);
            _click.Play();
            if (PlayerBase.I != null) PlayerBase.I.Haptic(hand, 0.35f, 0.04f);
            Refresh();
        }

        void NextAccessory()
        {
            var acc = Accessories.I;
            if (acc == null) return;
            // Only accessories you own (buy them at the ruby shop).
            var ids = new List<string> { "" };
            foreach (var id in GameSettings.Owned) if (acc.Get(id) != null) ids.Add(id);
            int i = ids.IndexOf(GameSettings.Accessory);
            GameSettings.Accessory = i >= 0 ? ids[(i + 1) % ids.Count] : ids[Mathf.Min(1, ids.Count - 1)];
            Net.I.SendProfile();
        }

        void CommitName()
        {
            if (_nameText.Length == 0) return;
            GameSettings.Name = _nameText;
            Net.I.SendProfile();
        }

        // --- Screen and drop board ---------------------------------------------------

        void Refresh()
        {
            if (_screen == null) return;
            var net = Net.I;
            string cursor = _blink < 0.25f ? "_" : " ";
            var lines = new List<string>
            {
                "MONKEY GAME COMPUTER",
                "",
                (_nameField ? "  " : "> ") + "ROOM:  " + _roomText + (_nameField ? "" : cursor),
                (_nameField ? "> " : "  ") + "NAME:  " + _nameText + (_nameField ? cursor : ""),
                "",
                "STATUS: " + net.status,
                net.room.Length > 0 ? string.Format("ROOM {0}  PLAYERS {1}/{2}", net.room, net.playerCount, net.maxPlayers) : "TYPE A CODE, THEN PRESS JOIN",
                "",
            };
            string wearing = "NOTHING";
            if (GameSettings.Accessory.Length > 0)
            {
                var item = Accessories.I != null ? Accessories.I.Get(GameSettings.Accessory) : null;
                wearing = item != null ? item.name : GameSettings.Accessory.ToUpperInvariant();
            }
            lines.Add("WEARING: " + wearing + "    RUBIES: " + GameSettings.Rubies);
            lines.Add("RAGDOLL: " + (GameSettings.Ragdoll ? "ON" : "OFF") + " (B ON VR, F ON PC)");
            lines.Add("COMFORT VIGNETTE: " + (GameSettings.Comfort ? "ON" : "OFF"));
            string mic = GameSettings.Mic ? (Voice.I != null && Voice.I.micRunning ? "ON" : "ON (NO MICROPHONE)") : "OFF (MUTED)";
            if (GameSettings.Mic && Voice.I != null && Voice.I.talking) mic += "  - TALKING";
            lines.Add("MIC: " + mic);
            lines.Add("MIC VOLUME: " + Mathf.RoundToInt(GameSettings.MicGain * 100f) + "%  (MIC - / MIC +)");
            lines.RemoveAll(l => l.Length == 0); // like the Godot screen: no blank lines, so it all fits
            Art.SetText(_screen, string.Join("\n", lines.ToArray()));
        }

        void RefreshBoard()
        {
            if (_board == null) return;
            var lines = new List<string> { "ACCESSORY DROPS", "" };
            if (Accessories.I != null) lines.AddRange(Accessories.I.BoardLines());
            else lines.Add("NOT AVAILABLE");
            lines.Add("");
            lines.Add("BUY THEM AT THE RUBY SHOP, TAP WEAR TO PUT ONE ON");
            lines.RemoveAll(l => l.Length == 0);
            Art.SetText(_board, string.Join("\n", lines.ToArray()));
        }

        // --- Building ----------------------------------------------------------------

        void BuildDesk()
        {
            var wood = Art.Solid(new Color(0.45f, 0.32f, 0.2f));
            var dark = Art.Solid(new Color(0.15f, 0.15f, 0.17f));
            float w = 1.2f, d = DeskDepth;
            // Frame around the keyboard (solid, so you can lean on it) and four legs.
            Box(G(0, DeskTop - 0.03f, -d * 0.5f + 0.02f), new Vector3(w, 0.06f, 0.04f), wood, true);
            Box(G(0, DeskTop - 0.03f, d * 0.5f - 0.02f), new Vector3(w, 0.06f, 0.04f), wood, true);
            Box(G(-w * 0.5f + 0.02f, DeskTop - 0.03f, 0), new Vector3(0.04f, 0.06f, d), wood, true);
            Box(G(w * 0.5f - 0.02f, DeskTop - 0.03f, 0), new Vector3(0.04f, 0.06f, d), wood, true);
            Box(G(0, DeskTop - 0.05f, 0), new Vector3(w - 0.08f, 0.02f, d - 0.08f), dark, false);
            for (int x = -1; x <= 1; x += 2)
                for (int z = -1; z <= 1; z += 2)
                    Box(G(x * (w * 0.5f - 0.06f), (DeskTop - 0.06f) * 0.5f, z * (d * 0.5f - 0.06f)), new Vector3(0.06f, DeskTop - 0.06f, 0.06f), wood, true);
            // Monitor stand and screen housing behind the keyboard
            Box(G(0, DeskTop + 0.2f, -d * 0.5f - 0.05f), new Vector3(0.1f, 0.4f, 0.06f), wood, true);
            Box(G(0, DeskTop + 0.72f, -d * 0.5f - 0.08f), new Vector3(1.1f, 0.72f, 0.06f), dark, true);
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
                if (r == 3) x0 -= Key; // leave room for DEL on the right
                for (int c = 0; c < row.Length; c++) AddKey(row[c].ToString(), G(x0 + c * Key, DeskTop, z), new Vector2(Key, Key));
                if (r == 3) AddKey("DEL", G(x0 + row.Length * Key + Key * 0.5f, DeskTop, z), new Vector2(Key * 2, Key));
                z += Key;
            }
            string[] wide = { "ROOM", "NAME", "COLOR", "JOIN", "LEAVE" };
            float ww = 0.21f, wx0 = -(wide.Length - 1) * ww * 0.5f;
            for (int i = 0; i < wide.Length; i++) AddKey(wide[i], G(wx0 + i * ww, DeskTop, z + 0.01f), new Vector2(ww - 0.01f, Key));
            string[] extra = { "WEAR", "RAGDOLL", "COMFORT", "MIC", "MIC -", "MIC +" };
            float ew = 0.185f, ex0 = -(extra.Length - 1) * ew * 0.5f;
            for (int i = 0; i < extra.Length; i++) AddKey(extra[i], G(ex0 + i * ew, DeskTop, z + 0.12f), new Vector2(ew - 0.01f, Key));
        }

        void AddKey(string label, Vector3 pos, Vector2 size)
        {
            // An unscaled root holds the key cap and its label, so the label never
            // gets stretched by the cap's scale.
            var root = new GameObject("Key_" + label).transform;
            root.SetParent(transform, false);
            root.localPosition = pos;

            var cap = GameObject.CreatePrimitive(PrimitiveType.Cube);
            Art.SetSolid(cap, false);
            cap.transform.SetParent(root, false);
            cap.transform.localScale = new Vector3(size.x - 0.012f, 0.025f, size.y - 0.012f);
            var mat = label.Length > 1 ? _wideMat : _keyMat;
            var r = cap.GetComponent<MeshRenderer>();
            r.sharedMaterial = mat;

            // Label lying on top of the key, the right way up for the player standing
            // in front of the desk. Godot: font 64 (letters) / 36 (words) x 0.0008 m.
            var holder = new GameObject("Label").transform;
            holder.SetParent(root, false);
            holder.localPosition = new Vector3(0f, 0.014f, 0f);
            holder.localRotation = Quaternion.Euler(90f, 0f, 0f);
            Art.Text(holder, label, label.Length == 1 ? 0.0512f : 0.0288f, new Color(0.1f, 0.1f, 0.1f));

            _keys.Add(new KeyInfo { label = label, pos = pos, size = size, root = root, cap = r, mat = mat });
        }

        void BuildScreen()
        {
            Box(G(0, DeskTop + 0.72f, -DeskDepth * 0.5f - 0.045f), new Vector3(1.0f, 0.64f, 0.01f),
                Art.Solid(new Color(0.02f, 0.06f, 0.03f), new Color(0f, 0.08f, 0.02f)), false);
            var holder = new GameObject("Screen").transform;
            holder.SetParent(transform, false);
            holder.localPosition = G(-0.46f, DeskTop + 1.01f, -DeskDepth * 0.5f - 0.035f);
            // Godot: font 40 x 0.0011 m per pixel
            _screen = Art.Text(holder, "", 0.044f, new Color(0.55f, 1f, 0.55f), TextAnchor.UpperLeft);
        }

        void BuildBoard()
        {
            // A sign next to the computer with the accessory drop countdowns.
            var wood = Art.Solid(new Color(0.4f, 0.28f, 0.18f));
            var face = Art.Solid(new Color(0.12f, 0.09f, 0.07f));
            float x = 1.35f;
            Box(G(x - 0.5f, 0.55f, -0.2f), new Vector3(0.06f, 1.1f, 0.06f), wood, true);
            Box(G(x + 0.5f, 0.55f, -0.2f), new Vector3(0.06f, 1.1f, 0.06f), wood, true);
            Box(G(x, 0.85f, -0.2f), new Vector3(1.06f, 0.62f, 0.04f), face, true);
            var holder = new GameObject("Board").transform;
            holder.SetParent(transform, false);
            holder.localPosition = G(x - 0.45f, 1.13f, -0.175f);
            // Godot: font 36 x 0.0011 m per pixel
            _board = Art.Text(holder, "", 0.0396f, new Color(1f, 0.85f, 0.45f), TextAnchor.UpperLeft);
        }

        void Box(Vector3 pos, Vector3 size, Material mat, bool solid)
        {
            var go = GameObject.CreatePrimitive(PrimitiveType.Cube);
            Art.SetSolid(go, solid);
            go.transform.SetParent(transform, false);
            go.transform.localPosition = pos;
            go.transform.localScale = size;
            go.GetComponent<MeshRenderer>().sharedMaterial = mat;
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
