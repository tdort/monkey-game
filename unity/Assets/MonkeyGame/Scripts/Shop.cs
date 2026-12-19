// The ruby shop (port of scripts/shop.gd): a stand next to spawn where the
// accessories that are out right now are on display. Press an item's button once
// to pick it, again to buy it with rubies. Owned items are yours forever: their
// button wears / takes them off (WEAR on the computer cycles through them too).
//
// VR: push the button down with a hand, like the computer keys. PC: click it.
// Rubies: you start with 500 and get 100 every day you play (UTC days, by the
// server's clock). Saved on this device.
//
// Positions are written in Godot's local coordinates and mirrored with G().
using System.Collections.Generic;
using UnityEngine;

namespace MonkeyGame
{
    public class Shop : MonoBehaviour
    {
        public static Shop I;

        const int Slots = 4;
        const float SlotGap = 0.8f;
        const float PedTop = 0.45f;
        static readonly Vector2 BtnSize = new Vector2(0.36f, 0.18f);
        const float BtnZ = 0.12f;          // Godot local z (towards the player)
        const float PressHeight = 0.11f;
        const float ConfirmTime = 3f;

        class Slot
        {
            public float x;
            public Transform head, neck, btn;
            public GameObject item;
            public TextMesh label, btnLabel;
            public MeshRenderer btnRenderer;
            public string id = "?";
            public float confirm, flash;
        }

        readonly List<Slot> _slots = new List<Slot>();
        readonly bool[] _armed = { true, true };
        TextMesh _balance;
        string _notice = "";
        float _noticeTime, _refreshTimer, _startTime;
        bool _dailyDone;
        AudioSource _click, _cash;
        Material _btnMat, _btnOwnedMat, _btnHotMat;

        static Vector3 G(float x, float y, float z) { return new Vector3(x, y, -z); }

        public void Build()
        {
            I = this;
            BuildStand();
            _click = Sound(MakeClick());
            _cash = Sound(MakeCash());
            if (Accessories.I != null) Accessories.I.Changed += OnListChanged;
            GameSettings.Changed += Refresh;
            Refresh();
        }

        void Update()
        {
            float dt = Time.deltaTime;
            _startTime += dt;
            var acc = Accessories.I;
            // Daily reward, once the server's clock is known (or after 15 s without it).
            if (!_dailyDone && acc != null && (acc.loaded || _startTime > 15f))
            {
                _dailyDone = true;
                int got = GameSettings.ClaimDaily(acc.UtcDate());
                if (got > 0) { Notify("+" + got + " RUBIES - DAILY REWARD"); _cash.Play(); }
            }
            _noticeTime = Mathf.Max(_noticeTime - dt, 0f);
            foreach (var s in _slots)
            {
                s.confirm = Mathf.Max(s.confirm - dt, 0f);
                if (s.flash > 0f) { s.flash -= dt; if (s.flash <= 0f) Refresh(); }
                if (s.item != null) s.item.transform.Rotate(0f, -dt * 0.8f * Mathf.Rad2Deg, 0f, Space.Self);
            }

            // VR hands press buttons by pushing down on them. PC players click instead.
            var p = PlayerBase.I;
            if (p != null && p.IsVR && !p.IsRagdolled)
            {
                for (int i = 0; i < 2; i++)
                {
                    int k = ButtonAt(transform.InverseTransformPoint(p.HandPosition(i)));
                    if (k >= 0 && _armed[i]) { _armed[i] = false; Press(k, i); }
                    else if (k < 0) _armed[i] = true;
                }
            }

            _refreshTimer += dt;
            if (_refreshTimer >= 0.25f) { _refreshTimer = 0f; Refresh(); }
        }

        int ButtonAt(Vector3 p)
        {
            if (p.y > PedTop + PressHeight || p.y < PedTop - 0.05f) return -1;
            for (int k = 0; k < _slots.Count; k++)
                if (Mathf.Abs(p.x - _slots[k].x) < BtnSize.x * 0.5f && Mathf.Abs(p.z + BtnZ) < BtnSize.y * 0.5f) return k;
            return -1;
        }

        /// <summary>Which button a ray from a PC player's eye hits, or -1.</summary>
        public int RayButton(Vector3 from, Vector3 dir, float maxDist)
        {
            Vector3 lf = transform.InverseTransformPoint(from);
            Vector3 ld = transform.InverseTransformDirection(dir).normalized;
            float top = PedTop + 0.03f;
            if (ld.y >= -0.0001f) return -1;
            float t = (top - lf.y) / ld.y;
            if (t < 0f || t > maxDist) return -1;
            Vector3 hit = lf + ld * t;
            for (int k = 0; k < _slots.Count; k++)
                if (Mathf.Abs(hit.x - _slots[k].x) < BtnSize.x * 0.5f && Mathf.Abs(hit.z + BtnZ) < BtnSize.y * 0.5f) return k;
            return -1;
        }

        public void PressIndex(int k, int hand)
        {
            if (k >= 0 && k < _slots.Count) Press(k, hand);
        }

        void Press(int k, int hand)
        {
            var s = _slots[k];
            var acc = Accessories.I;
            if (acc == null || s.id.Length == 0 || s.id == "?") return;
            var item = acc.Get(s.id);
            if (item == null) return;
            s.flash = 0.12f;
            if (GameSettings.Owns(s.id))
            {
                GameSettings.Accessory = GameSettings.Accessory == s.id ? "" : s.id;
                Net.I.SendProfile();
                _click.Play();
            }
            else if (s.confirm <= 0f)
            {
                if (GameSettings.Rubies < item.price) Notify("NOT ENOUGH RUBIES (NEED " + (item.price - GameSettings.Rubies) + " MORE)");
                else s.confirm = ConfirmTime;
                _click.Play();
            }
            else
            {
                s.confirm = 0f;
                if (GameSettings.Buy(s.id, item.price))
                {
                    GameSettings.Accessory = s.id;
                    Net.I.SendProfile();
                    Notify("BOUGHT " + item.name + "!");
                    _cash.Play();
                }
                else { Notify("NOT ENOUGH RUBIES"); _click.Play(); }
            }
            if (PlayerBase.I != null) PlayerBase.I.Haptic(hand, 0.4f, 0.05f);
            Refresh();
        }

        void Notify(string text)
        {
            _notice = text;
            _noticeTime = 4f;
            Refresh();
        }

        void OnListChanged()
        {
            foreach (var s in _slots) s.id = "?";
            Refresh();
        }

        // --- Display ---------------------------------------------------------------

        List<string> ForSale()
        {
            var ids = Accessories.I != null ? Accessories.I.AvailableIds() : new List<string>();
            if (ids.Count > Slots) ids = ids.GetRange(ids.Count - Slots, Slots);
            return ids;
        }

        void Refresh()
        {
            if (_balance == null) return;
            var acc = Accessories.I;
            string bal = "YOU HAVE " + GameSettings.Rubies + " RUBIES";
            if (_noticeTime > 0f) bal += "\n" + _notice;
            else if (acc != null && !acc.loaded) bal += "\n" + acc.status;
            Art.SetText(_balance, bal);

            var ids = ForSale();
            for (int k = 0; k < _slots.Count; k++)
            {
                var s = _slots[k];
                string id = k < ids.Count ? ids[k] : "";
                if (id != s.id)
                {
                    s.id = id;
                    s.confirm = 0f;
                    if (s.item != null) Destroy(s.item);
                    s.item = id.Length > 0 && acc != null ? acc.Make(id, s.head) : null;
                }
                bool show = id.Length > 0;
                s.head.gameObject.SetActive(show);
                s.neck.gameObject.SetActive(show);
                s.btn.gameObject.SetActive(show);
                if (!show)
                {
                    Art.SetText(s.label, k == 0 && ids.Count == 0 ? "SOLD OUT" : "");
                    continue;
                }
                var item = acc.Get(id);
                bool owns = GameSettings.Owns(id);
                string leaves = item.until >= 0 ? "\nLEAVES IN " + Accessories.Countdown(item.until - acc.Now()) : "";
                Art.SetText(s.label, item.name + "\n" + (owns ? "OWNED" : item.price + " RUBIES") + leaves);
                bool pressed = s.flash > 0f;
                s.btn.localPosition = G(s.x, PedTop + (pressed ? 0.005f : 0.015f), BtnZ);
                if (owns)
                {
                    Art.SetText(s.btnLabel, GameSettings.Accessory == id ? "TAKE OFF" : "WEAR");
                    s.btnRenderer.sharedMaterial = pressed ? _btnHotMat : _btnOwnedMat;
                }
                else
                {
                    Art.SetText(s.btnLabel, s.confirm > 0f ? "SURE?" : "BUY");
                    s.btnRenderer.sharedMaterial = pressed || s.confirm > 0f ? _btnHotMat : _btnMat;
                }
            }
        }

        // --- Building ----------------------------------------------------------------

        void BuildStand()
        {
            var wood = Art.Solid(new Color(0.42f, 0.28f, 0.18f));
            var dark = Art.Solid(new Color(0.16f, 0.1f, 0.1f));
            var cloth = Art.Solid(new Color(0.6f, 0.08f, 0.12f));
            var headMat = Art.Solid(new Color(0.55f, 0.55f, 0.58f));
            _btnMat = Art.Solid(new Color(0.9f, 0.15f, 0.22f));
            _btnOwnedMat = Art.Solid(new Color(0.35f, 0.75f, 0.4f));
            _btnHotMat = Art.Solid(new Color(1f, 0.85f, 0.3f), new Color(0.6f, 0.45f, 0.1f));

            float width = Slots * SlotGap + 0.2f;
            Box(G(0, 1.1f, -0.45f), new Vector3(width, 2.2f, 0.1f), wood, true);
            Box(G(0, 1.1f, -0.39f), new Vector3(width - 0.2f, 1.9f, 0.02f), cloth, false);
            Box(G(-width * 0.5f, 1.2f, 0.3f), new Vector3(0.12f, 2.4f, 0.12f), wood, true);
            Box(G(width * 0.5f, 1.2f, 0.3f), new Vector3(0.12f, 2.4f, 0.12f), wood, true);
            Box(G(0, 2.45f, -0.05f), new Vector3(width + 0.3f, 0.1f, 1.0f), dark, true);

            // Godot: font 96 x 0.004 m, and 48 x 0.0035 m
            Art.Text(Holder(G(0, 2.1f, -0.37f)), "RUBY SHOP", 0.384f, new Color(1f, 0.35f, 0.4f), TextAnchor.MiddleCenter, true);
            Gem(G(-1.05f, 2.1f, -0.32f));
            Gem(G(1.05f, 2.1f, -0.32f));
            _balance = Art.Text(Holder(G(0, 1.82f, -0.37f)), "", 0.168f, new Color(1f, 0.9f, 0.75f), TextAnchor.UpperCenter, true);

            for (int k = 0; k < Slots; k++)
            {
                float x = (k - (Slots - 1) * 0.5f) * SlotGap;
                Box(G(x, PedTop * 0.5f, 0f), new Vector3(0.6f, PedTop, 0.5f), wood, true);
                var s = new Slot { x = x };
                s.head = Holder(G(x, PedTop + 0.37f, -0.08f));
                Art.Sphere(s.head, 0.13f, headMat, Vector3.zero, Vector3.one);
                var neck = new GameObject("Neck");
                neck.transform.SetParent(transform, false);
                neck.transform.localPosition = G(x, PedTop + 0.125f, -0.08f);
                neck.AddComponent<MeshFilter>().sharedMesh = Art.Cylinder(0.04f, 0.06f, 0.25f, 10);
                neck.AddComponent<MeshRenderer>().sharedMaterial = dark;
                s.neck = neck.transform;
                // Name and price (Godot: font 40 x 0.0028 m), above the head
                s.label = Art.Text(Holder(G(x, PedTop + 0.78f, -0.08f)), "", 0.112f, Color.white, TextAnchor.LowerCenter, true);
                // Button with its label lying on top (Godot: font 64 x 0.0011 m)
                var btn = new GameObject("Button").transform;
                btn.SetParent(transform, false);
                btn.localPosition = G(x, PedTop + 0.015f, BtnZ);
                var cap = GameObject.CreatePrimitive(PrimitiveType.Cube);
                Art.SetSolid(cap, false);
                cap.transform.SetParent(btn, false);
                cap.transform.localScale = new Vector3(BtnSize.x, 0.03f, BtnSize.y);
                s.btnRenderer = cap.GetComponent<MeshRenderer>();
                s.btnRenderer.sharedMaterial = _btnMat;
                var lab = new GameObject("Label").transform;
                lab.SetParent(btn, false);
                lab.localPosition = new Vector3(0f, 0.017f, 0f);
                lab.localRotation = Quaternion.Euler(90f, 0f, 0f);
                s.btnLabel = Art.Text(lab, "", 0.0704f, Color.white, TextAnchor.MiddleCenter, true);
                s.btn = btn;
                _slots.Add(s);
            }
        }

        Transform Holder(Vector3 pos)
        {
            var t = new GameObject("Holder").transform;
            t.SetParent(transform, false);
            t.localPosition = pos;
            return t;
        }

        void Gem(Vector3 pos)
        {
            var mat = Art.Solid(new Color(0.9f, 0.05f, 0.15f), new Color(0.5f, 0f, 0.05f));
            var go = new GameObject("Gem");
            go.transform.SetParent(transform, false);
            go.transform.localPosition = pos;
            // Two cones tip to tip make a gem shape
            var top = new GameObject("Top");
            top.transform.SetParent(go.transform, false);
            top.transform.localPosition = new Vector3(0f, 0.04f, 0f);
            top.AddComponent<MeshFilter>().sharedMesh = Art.Cylinder(0.04f, 0.09f, 0.08f, 6);
            top.AddComponent<MeshRenderer>().sharedMaterial = mat;
            var bottom = new GameObject("Bottom");
            bottom.transform.SetParent(go.transform, false);
            bottom.transform.localPosition = new Vector3(0f, -0.06f, 0f);
            bottom.AddComponent<MeshFilter>().sharedMesh = Art.Cylinder(0.09f, 0f, 0.12f, 6);
            bottom.AddComponent<MeshRenderer>().sharedMaterial = mat;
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

        AudioSource Sound(AudioClip clip)
        {
            var a = gameObject.AddComponent<AudioSource>();
            a.clip = clip;
            a.spatialBlend = 1f;
            a.playOnAwake = false;
            return a;
        }

        static AudioClip MakeClick()
        {
            return Wav(t => (Mathf.Sin(2f * Mathf.PI * 1500f * t) * 0.5f + Random.Range(-0.4f, 0.4f)) * Mathf.Exp(-t * 150f) * 0.8f, 0.04f);
        }

        static AudioClip MakeCash()
        {
            // Two bright "ding"s.
            return Wav(t =>
            {
                float a = Mathf.Sin(2f * Mathf.PI * 1318.5f * t) * Mathf.Exp(-t * 9f);
                float b = t > 0.09f ? Mathf.Sin(2f * Mathf.PI * 1760f * (t - 0.09f)) * Mathf.Exp(-(t - 0.09f) * 7f) : 0f;
                return (a + b) * 0.35f;
            }, 0.6f);
        }

        static AudioClip Wav(System.Func<float, float> f, float seconds)
        {
            int rate = 22050, n = (int)(rate * seconds);
            var data = new float[n];
            for (int i = 0; i < n; i++) data[i] = Mathf.Clamp(f((float)i / rate), -1f, 1f);
            var clip = AudioClip.Create("sfx", n, 1, rate, false);
            clip.SetData(data, 0);
            return clip;
        }
    }
}
