// Shared helpers for the Unity version of Monkey Game.
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Text;
using UnityEngine;

namespace MonkeyGame
{
    /// <summary>Server address. GitHub Actions fills this in from the SERVER_URL variable.</summary>
    public static class ServerConfig
    {
        public const string Url = "";
        public const string AccessoriesUrl = "https://api.monkeygame.cc.cd/v1/accessoriesdropdata.json";
        public const int ProtocolVersion = 1;
    }

    /// <summary>
    /// The Godot version and the server use Godot coordinates (right-handed, -Z forward).
    /// Unity is left-handed with +Z forward, so we mirror Z. The map, player poses
    /// and everything on the wire are converted with these.
    /// </summary>
    public static class Coords
    {
        public static Vector3 FromGodot(Vector3 v) { return new Vector3(v.x, v.y, -v.z); }
        public static Vector3 ToGodot(Vector3 v) { return new Vector3(v.x, v.y, -v.z); }
        public static Quaternion FromGodot(Quaternion q) { return new Quaternion(-q.x, -q.y, q.z, q.w); }
        public static Quaternion ToGodot(Quaternion q) { return new Quaternion(-q.x, -q.y, q.z, q.w); }
    }

    /// <summary>Settings and profile saved on the device (same meaning as the Godot version).</summary>
    public static class GameSettings
    {
        public static readonly Color[] Colors =
        {
            new Color(0.35f, 0.25f, 0.2f), new Color(0.55f, 0.35f, 0.2f), new Color(0.2f, 0.2f, 0.2f),
            new Color(0.8f, 0.2f, 0.2f), new Color(0.95f, 0.55f, 0.1f), new Color(0.95f, 0.85f, 0.2f),
            new Color(0.3f, 0.7f, 0.25f), new Color(0.2f, 0.55f, 0.9f), new Color(0.55f, 0.3f, 0.8f),
            new Color(0.95f, 0.5f, 0.7f), new Color(0.9f, 0.9f, 0.9f),
        };

        public static event Action Changed;

        public static string Name
        {
            get
            {
                string n = PlayerPrefs.GetString("name", "");
                if (n.Length == 0)
                {
                    n = "MONKE" + UnityEngine.Random.Range(0, 10000).ToString("0000");
                    PlayerPrefs.SetString("name", n);
                }
                return n;
            }
            set { PlayerPrefs.SetString("name", value); PlayerPrefs.Save(); Fire(); }
        }

        public static int ColorIndex
        {
            get
            {
                if (!PlayerPrefs.HasKey("color")) PlayerPrefs.SetInt("color", UnityEngine.Random.Range(0, Colors.Length));
                return Mathf.Clamp(PlayerPrefs.GetInt("color"), 0, Colors.Length - 1);
            }
            set { PlayerPrefs.SetInt("color", value % Colors.Length); PlayerPrefs.Save(); Fire(); }
        }

        public static Color FurColor { get { return Colors[ColorIndex]; } }

        public static bool Mic
        {
            get { return PlayerPrefs.GetInt("mic", 1) == 1; }
            set { PlayerPrefs.SetInt("mic", value ? 1 : 0); PlayerPrefs.Save(); Fire(); }
        }

        public const float MicGainMin = 0.5f, MicGainMax = 4f, MicGainStep = 0.5f;

        /// <summary>Your own mic volume, 0.5 - 4.0 (50% - 400%). MIC - / MIC + on the computer.</summary>
        public static float MicGain
        {
            get { return Mathf.Clamp(PlayerPrefs.GetFloat("mic_gain", 1f), MicGainMin, MicGainMax); }
            set { PlayerPrefs.SetFloat("mic_gain", Mathf.Clamp(Mathf.Round(value / MicGainStep) * MicGainStep, MicGainMin, MicGainMax)); PlayerPrefs.Save(); Fire(); }
        }

        // --- Rubies (shop currency) and owned accessories, saved on this device ---
        public const int StartRubies = 500, DailyRubies = 100;

        public static int Rubies
        {
            get { InitWallet(); return PlayerPrefs.GetInt("rubies", StartRubies); }
            set { PlayerPrefs.SetInt("rubies", Mathf.Max(value, 0)); PlayerPrefs.Save(); Fire(); }
        }

        public static List<string> Owned
        {
            get
            {
                InitWallet();
                var list = new List<string>();
                foreach (var id in PlayerPrefs.GetString("owned", "").Split(','))
                    if (id.Length > 0) list.Add(id);
                return list;
            }
        }

        public static bool Owns(string id) { return id.Length > 0 && Owned.Contains(id); }

        /// <summary>Buys an accessory. False if you already own it or can't afford it.</summary>
        public static bool Buy(string id, int price)
        {
            if (id.Length == 0 || Owns(id) || price < 0 || Rubies < price) return false;
            var owned = Owned;
            owned.Add(id);
            PlayerPrefs.SetString("owned", string.Join(",", owned.ToArray()));
            Rubies = Rubies - price;
            return true;
        }

        /// <summary>The daily rubies, once per UTC day. today = "YYYY-MM-DD". Returns rubies given.</summary>
        public static int ClaimDaily(string today)
        {
            InitWallet();
            if (today.Length == 0 || PlayerPrefs.GetString("last_daily", "") == today) return 0;
            PlayerPrefs.SetString("last_daily", today);
            Rubies = Rubies + DailyRubies;
            return DailyRubies;
        }

        static void InitWallet()
        {
            if (PlayerPrefs.HasKey("rubies")) return;
            PlayerPrefs.SetInt("rubies", StartRubies);
            // First time with the shop: keep whatever you were already wearing.
            PlayerPrefs.SetString("owned", PlayerPrefs.GetString("accessory", ""));
            PlayerPrefs.Save();
        }

        public static string Accessory
        {
            get { return PlayerPrefs.GetString("accessory", ""); }
            set { PlayerPrefs.SetString("accessory", value); PlayerPrefs.Save(); Fire(); }
        }

        /// <summary>B (VR) / F (PC) toggles ragdoll when this is on.</summary>
        public static bool Ragdoll
        {
            get { return PlayerPrefs.GetInt("ragdoll", 1) == 1; }
            set { PlayerPrefs.SetInt("ragdoll", value ? 1 : 0); PlayerPrefs.Save(); Fire(); }
        }

        /// <summary>VR: darken the edges of your view when moving fast.</summary>
        public static bool Comfort
        {
            get { return PlayerPrefs.GetInt("comfort", 1) == 1; }
            set { PlayerPrefs.SetInt("comfort", value ? 1 : 0); PlayerPrefs.Save(); Fire(); }
        }

        public static float HeadHeight
        {
            get { return Mathf.Clamp(PlayerPrefs.GetFloat("head_height", 0.6f), 0.35f, 1.0f); }
            set { PlayerPrefs.SetFloat("head_height", Mathf.Clamp(value, 0.35f, 1.0f)); PlayerPrefs.Save(); }
        }

        static void Fire() { if (Changed != null) Changed(); }
    }

    /// <summary>Small JSON reader/writer: objects are Dictionary&lt;string, object&gt;,
    /// arrays are List&lt;object&gt;, numbers are double.</summary>
    public static class Json
    {
        public static object Parse(string s)
        {
            int i = 0;
            try
            {
                object v = Value(s, ref i);
                return v;
            }
            catch (Exception)
            {
                return null;
            }
        }

        static void Ws(string s, ref int i) { while (i < s.Length && char.IsWhiteSpace(s[i])) i++; }

        static object Value(string s, ref int i)
        {
            Ws(s, ref i);
            char c = s[i];
            if (c == '{')
            {
                var d = new Dictionary<string, object>();
                i++;
                Ws(s, ref i);
                if (s[i] == '}') { i++; return d; }
                while (true)
                {
                    Ws(s, ref i);
                    string k = Str(s, ref i);
                    Ws(s, ref i);
                    i++; // :
                    d[k] = Value(s, ref i);
                    Ws(s, ref i);
                    if (s[i] == ',') { i++; continue; }
                    i++; // }
                    return d;
                }
            }
            if (c == '[')
            {
                var l = new List<object>();
                i++;
                Ws(s, ref i);
                if (s[i] == ']') { i++; return l; }
                while (true)
                {
                    l.Add(Value(s, ref i));
                    Ws(s, ref i);
                    if (s[i] == ',') { i++; continue; }
                    i++; // ]
                    return l;
                }
            }
            if (c == '"') return Str(s, ref i);
            if (s.Substring(i).StartsWith("true")) { i += 4; return true; }
            if (s.Substring(i).StartsWith("false")) { i += 5; return false; }
            if (s.Substring(i).StartsWith("null")) { i += 4; return null; }
            int start = i;
            while (i < s.Length && "+-0123456789.eE".IndexOf(s[i]) >= 0) i++;
            return double.Parse(s.Substring(start, i - start), CultureInfo.InvariantCulture);
        }

        static string Str(string s, ref int i)
        {
            var sb = new StringBuilder();
            i++; // opening quote
            while (s[i] != '"')
            {
                char c = s[i++];
                if (c == '\\')
                {
                    char e = s[i++];
                    switch (e)
                    {
                        case 'n': sb.Append('\n'); break;
                        case 't': sb.Append('\t'); break;
                        case 'r': sb.Append('\r'); break;
                        case 'b': sb.Append('\b'); break;
                        case 'f': sb.Append('\f'); break;
                        case 'u':
                            sb.Append((char)Convert.ToInt32(s.Substring(i, 4), 16));
                            i += 4;
                            break;
                        default: sb.Append(e); break;
                    }
                }
                else sb.Append(c);
            }
            i++; // closing quote
            return sb.ToString();
        }

        public static string Write(object o)
        {
            var sb = new StringBuilder();
            Write(sb, o);
            return sb.ToString();
        }

        static void Write(StringBuilder sb, object o)
        {
            if (o == null) { sb.Append("null"); return; }
            if (o is string) { WriteStr(sb, (string)o); return; }
            if (o is bool) { sb.Append((bool)o ? "true" : "false"); return; }
            if (o is int || o is long) { sb.Append(Convert.ToInt64(o).ToString(CultureInfo.InvariantCulture)); return; }
            if (o is float || o is double)
            {
                double d = Convert.ToDouble(o);
                if (double.IsNaN(d) || double.IsInfinity(d)) d = 0;
                sb.Append(Math.Round(d, 3).ToString("R", CultureInfo.InvariantCulture));
                return;
            }
            var dict = o as IDictionary<string, object>;
            if (dict != null)
            {
                sb.Append('{');
                bool first = true;
                foreach (var kv in dict)
                {
                    if (!first) sb.Append(',');
                    first = false;
                    WriteStr(sb, kv.Key);
                    sb.Append(':');
                    Write(sb, kv.Value);
                }
                sb.Append('}');
                return;
            }
            var list = o as System.Collections.IEnumerable;
            if (list != null)
            {
                sb.Append('[');
                bool first = true;
                foreach (var v in list)
                {
                    if (!first) sb.Append(',');
                    first = false;
                    Write(sb, v);
                }
                sb.Append(']');
                return;
            }
            WriteStr(sb, o.ToString());
        }

        static void WriteStr(StringBuilder sb, string s)
        {
            sb.Append('"');
            foreach (char c in s)
            {
                if (c == '"') sb.Append("\\\"");
                else if (c == '\\') sb.Append("\\\\");
                else if (c == '\n') sb.Append("\\n");
                else if (c < 32) sb.Append("\\u").Append(((int)c).ToString("x4"));
                else sb.Append(c);
            }
            sb.Append('"');
        }

        // Convenience getters
        public static double Num(object o, double fallback = 0)
        {
            if (o is double) return (double)o;
            if (o is int) return (int)o;
            return fallback;
        }

        public static string Text(IDictionary<string, object> d, string key, string fallback = "")
        {
            object v;
            return d != null && d.TryGetValue(key, out v) && v is string ? (string)v : fallback;
        }

        public static double Num(IDictionary<string, object> d, string key, double fallback = 0)
        {
            object v;
            return d != null && d.TryGetValue(key, out v) ? Num(v, fallback) : fallback;
        }
    }

    /// <summary>Builds simple materials and meshes in code (no asset files).</summary>
    public static class Art
    {
        static Font _font;
        static Material _textMat;

        public static Material Solid(Color c, Color? emission = null)
        {
            var m = new Material(Shader.Find("MonkeyGame/Color"));
            m.SetColor("_Color", c);
            m.SetColor("_Emission", emission.HasValue ? emission.Value : Color.black);
            return m;
        }

        /// <summary>
        /// Gives a box or sphere a real collider (or removes it). Don't rely on the collider
        /// CreatePrimitive adds: in a stripped IL2CPP build the collider classes can be
        /// removed when no code names them, and then everything is walk-through.
        /// </summary>
        public static void SetSolid(GameObject go, bool solid)
        {
            Collider existing = go.GetComponent<Collider>();
            if (!solid)
            {
                if (existing != null) UnityEngine.Object.Destroy(existing);
                return;
            }
            var mf = go.GetComponent<MeshFilter>();
            bool sphere = mf != null && mf.sharedMesh != null && mf.sharedMesh.name.StartsWith("Sphere");
            if (sphere)
            {
                if (go.GetComponent<SphereCollider>() == null)
                {
                    if (existing != null) UnityEngine.Object.DestroyImmediate(existing);
                    go.AddComponent<SphereCollider>();
                }
            }
            else if (go.GetComponent<BoxCollider>() == null)
            {
                if (existing != null) UnityEngine.Object.DestroyImmediate(existing);
                go.AddComponent<BoxCollider>();
            }
        }

        public static Font Font
        {
            get
            {
                // Same font as the Godot version (Open Sans SemiBold, Godot's default).
                if (_font == null) _font = Resources.Load<Font>("MonkeyGame/OpenSans-SemiBold");
                if (_font == null) _font = Resources.GetBuiltinResource<Font>("LegacyRuntime.ttf");
                return _font;
            }
        }

        /// <summary>
        /// World-space text, sized like Godot's Label3D: em = font_size * pixel_size from the
        /// Godot version (the height of the font in metres). outline adds a dark edge like
        /// Godot's Label3D outline, for signs and name tags.
        /// </summary>
        public static TextMesh Text(Transform parent, string text, float em, Color color,
            TextAnchor anchor = TextAnchor.MiddleCenter, bool outline = false)
        {
            var go = new GameObject("Text");
            go.transform.SetParent(parent, false);
            var tm = MakeTextMesh(go, text, em, color, anchor);
            if (outline)
            {
                float d = em * 0.045f;
                Vector2[] offsets = { new Vector2(d, 0), new Vector2(-d, 0), new Vector2(0, d), new Vector2(0, -d) };
                foreach (var o in offsets)
                {
                    var back = new GameObject("Outline");
                    back.transform.SetParent(go.transform, false);
                    back.transform.localPosition = new Vector3(o.x, o.y, em * 0.02f);
                    MakeTextMesh(back, text, em, new Color(0f, 0f, 0f, 0.9f), anchor);
                }
            }
            return tm;
        }

        /// <summary>Changes the text of a TextMesh made by Text(), outline included.</summary>
        public static void SetText(TextMesh tm, string text)
        {
            if (tm.text == text) return;
            tm.text = text;
            foreach (Transform child in tm.transform)
            {
                var back = child.GetComponent<TextMesh>();
                if (back != null) back.text = text;
            }
        }

        static TextMesh MakeTextMesh(GameObject go, string text, float em, Color color, TextAnchor anchor)
        {
            var tm = go.AddComponent<TextMesh>();
            tm.font = Font;
            tm.fontSize = 64; // rendered crisp, then scaled to em
            // A TextMesh is fontSize * characterSize / 10 units tall per em.
            tm.characterSize = em * 10f / tm.fontSize;
            tm.anchor = anchor;
            tm.alignment = anchor == TextAnchor.UpperLeft || anchor == TextAnchor.MiddleLeft || anchor == TextAnchor.LowerLeft
                ? TextAlignment.Left : TextAlignment.Center;
            tm.color = color;
            tm.text = text;
            if (_textMat == null)
            {
                _textMat = new Material(Shader.Find("MonkeyGame/Text"));
                _textMat.mainTexture = Font.material.mainTexture;
                Font.textureRebuilt += f => { if (f == Font && _textMat != null) _textMat.mainTexture = f.material.mainTexture; };
            }
            go.GetComponent<MeshRenderer>().sharedMaterial = _textMat;
            return tm;
        }

        public static GameObject Sphere(Transform parent, float radius, Material mat, Vector3 localPos, Vector3 scale)
        {
            var go = GameObject.CreatePrimitive(PrimitiveType.Sphere);
            UnityEngine.Object.Destroy(go.GetComponent<Collider>());
            go.transform.SetParent(parent, false);
            go.transform.localPosition = localPos;
            go.transform.localScale = Vector3.Scale(scale, Vector3.one * radius * 2f);
            go.GetComponent<MeshRenderer>().sharedMaterial = mat;
            return go;
        }

        /// <summary>A cylinder (or cone) mesh with separate top and bottom radius, centred on the origin.</summary>
        public static Mesh Cylinder(float top, float bottom, float height, int sides = 10)
        {
            var verts = new List<Vector3>();
            var tris = new List<int>();
            float h = height * 0.5f;
            for (int i = 0; i < sides; i++)
            {
                float a0 = Mathf.PI * 2f * i / sides, a1 = Mathf.PI * 2f * (i + 1) / sides;
                Vector3 b0 = new Vector3(Mathf.Cos(a0) * bottom, -h, Mathf.Sin(a0) * bottom);
                Vector3 b1 = new Vector3(Mathf.Cos(a1) * bottom, -h, Mathf.Sin(a1) * bottom);
                Vector3 t0 = new Vector3(Mathf.Cos(a0) * top, h, Mathf.Sin(a0) * top);
                Vector3 t1 = new Vector3(Mathf.Cos(a1) * top, h, Mathf.Sin(a1) * top);
                int v = verts.Count;
                verts.Add(b0); verts.Add(b1); verts.Add(t1); verts.Add(t0);
                tris.Add(v); tris.Add(v + 2); tris.Add(v + 1);
                tris.Add(v); tris.Add(v + 3); tris.Add(v + 2);
                // caps
                v = verts.Count;
                verts.Add(new Vector3(0, h, 0)); verts.Add(t0); verts.Add(t1);
                tris.Add(v); tris.Add(v + 2); tris.Add(v + 1);
                v = verts.Count;
                verts.Add(new Vector3(0, -h, 0)); verts.Add(b0); verts.Add(b1);
                tris.Add(v); tris.Add(v + 1); tris.Add(v + 2);
            }
            var m = new Mesh();
            m.SetVertices(verts);
            m.SetTriangles(tris, 0);
            m.RecalculateNormals();
            m.RecalculateBounds();
            return m;
        }
    }
}
