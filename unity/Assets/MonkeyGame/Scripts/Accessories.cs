// Accessory drops (port of scripts/accessories.gd). Downloads the drop list from
// the API, works out which accessories are out, counts down to the next ones and
// builds their meshes. Same JSON as the Godot version:
//
//   {"version": 1, "accessories": [
//     {"id": "party_hat", "name": "Party Hat", "shape": "cone",
//      "color": "#ff4fa3", "drop_at": "2026-12-18T20:00:00Z",
//      "until": "2027-01-07T23:00:00Z"}   <- "until" is optional
//   ]}
using System;
using System.Collections;
using System.Collections.Generic;
using System.Globalization;
using UnityEngine;
using UnityEngine.Networking;

namespace MonkeyGame
{
    public class Accessories : MonoBehaviour
    {
        public static Accessories I;
        const float RefreshSeconds = 300f;
        static readonly string[] Shapes = { "cone", "top_hat", "crown", "sunglasses", "cap", "halo", "bow" };

        public class Item
        {
            public string id, name, shape;
            public Color color;
            public double drop, until = -1;
            public int price = DefaultPrice;
        }

        public const int DefaultPrice = 250;
        public readonly List<Item> items = new List<Item>();
        public bool loaded; // true once the list (and the server clock) came in
        public string status = "LOADING...";
        public event Action Changed;
        public string url = ServerConfig.AccessoriesUrl;
        double _clockOffset;

        void Awake() { I = this; }

        void Start() { StartCoroutine(FetchLoop()); }

        IEnumerator FetchLoop()
        {
            while (true)
            {
                yield return Fetch();
                yield return new WaitForSecondsRealtime(RefreshSeconds);
            }
        }

        IEnumerator Fetch()
        {
            if (string.IsNullOrEmpty(url))
            {
                status = "NO ACCESSORY LIST SET";
                Fire();
                yield break;
            }
            using (var req = UnityWebRequest.Get(url))
            {
                req.timeout = 10;
                yield return req.SendWebRequest();
                if (req.result != UnityWebRequest.Result.Success || req.responseCode != 200)
                {
                    if (items.Count == 0) status = "CAN'T LOAD ACCESSORIES";
                    Fire();
                    yield break;
                }
                string date = req.GetResponseHeader("Date");
                DateTime server;
                if (!string.IsNullOrEmpty(date) && DateTime.TryParse(date, CultureInfo.InvariantCulture,
                        DateTimeStyles.AdjustToUniversal | DateTimeStyles.AssumeUniversal, out server))
                    _clockOffset = Unix(server) - Unix(DateTime.UtcNow);
                Parse(req.downloadHandler.text);
            }
        }

        void Parse(string text)
        {
            var data = Json.Parse(text) as Dictionary<string, object>;
            object listObj;
            var list = data != null && data.TryGetValue("accessories", out listObj) ? listObj as List<object> : null;
            if (list == null) { status = "BAD ACCESSORY LIST"; Fire(); return; }
            var parsed = new List<Item>();
            foreach (var o in list)
            {
                var a = o as Dictionary<string, object>;
                if (a == null) continue;
                string id = Json.Text(a, "id").ToLowerInvariant();
                string shape = Json.Text(a, "shape");
                double drop = ParseIso(Json.Text(a, "drop_at"));
                if (id.Length == 0 || Array.IndexOf(Shapes, shape) < 0 || drop < 0) continue;
                Color c;
                if (!ColorUtility.TryParseHtmlString(Json.Text(a, "color", "#ffffff"), out c)) c = Color.white;
                parsed.Add(new Item
                {
                    id = id, shape = shape, color = c, drop = drop,
                    name = Json.Text(a, "name", id).ToUpperInvariant(),
                    until = a.ContainsKey("until") ? ParseIso(Json.Text(a, "until")) : -1,
                    price = Mathf.Max((int)Json.Num(a, "price", DefaultPrice), 0),
                });
            }
            parsed.Sort((x, y) => x.drop.CompareTo(y.drop));
            items.Clear();
            items.AddRange(parsed);
            loaded = true;
            status = "OK";
            Fire();
        }

        void Fire() { if (Changed != null) Changed(); }

        // --- Queries ----------------------------------------------------------------

        public double Now() { return Unix(DateTime.UtcNow) + _clockOffset; }

        public Item Get(string id)
        {
            foreach (var a in items) if (a.id == id) return a;
            return null;
        }

        public bool IsAvailable(string id)
        {
            var a = Get(id);
            if (a == null) return false;
            double t = Now();
            return t >= a.drop && (a.until < 0 || t < a.until);
        }

        public List<string> AvailableIds()
        {
            var o = new List<string>();
            foreach (var a in items) if (IsAvailable(a.id)) o.Add(a.id);
            return o;
        }

        /// <summary>One line per accessory for the drop board, e.g. "TOP HAT  DROPS IN 5D 20:49:12".</summary>
        public List<string> BoardLines()
        {
            var o = new List<string>();
            if (items.Count == 0) { o.Add(status); return o; }
            double t = Now();
            foreach (var a in items)
            {
                string when;
                if (t < a.drop) when = "DROPS IN " + Countdown(a.drop - t);
                else if (a.until >= 0 && t >= a.until) when = "GONE";
                else if (a.until >= 0) when = "OUT NOW, LEAVES IN " + Countdown(a.until - t);
                else when = "OUT NOW";
                o.Add(a.name + "  " + when);
            }
            return o;
        }

        /// <summary>Today's date in UTC ("2026-12-19"), by the server's clock once known.</summary>
        public string UtcDate()
        {
            return new DateTime(1970, 1, 1, 0, 0, 0, DateTimeKind.Utc).AddSeconds(Now()).ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);
        }

        public static string Countdown(double seconds)
        {
            long s = (long)Math.Ceiling(seconds);
            long d = s / 86400, h = s % 86400 / 3600, m = s % 3600 / 60, sec = s % 60;
            return d > 0 ? string.Format("{0}D {1:00}:{2:00}:{3:00}", d, h, m, sec) : string.Format("{0:00}:{1:00}:{2:00}", h, m, sec);
        }

        static double Unix(DateTime utc) { return (utc - new DateTime(1970, 1, 1, 0, 0, 0, DateTimeKind.Utc)).TotalSeconds; }

        static double ParseIso(string s)
        {
            DateTimeOffset t;
            if (string.IsNullOrEmpty(s) || !DateTimeOffset.TryParse(s.Trim(), CultureInfo.InvariantCulture,
                    DateTimeStyles.AssumeUniversal, out t)) return -1;
            if (t.Year < 2000) return -1;
            return Unix(t.UtcDateTime);
        }

        // --- Meshes -----------------------------------------------------------------
        // Head-local space: the head is a sphere of radius 0.13 at the origin, face
        // towards +Z (the Godot version's -Z, mirrored).

        public GameObject Make(string id, Transform head)
        {
            var a = Get(id);
            if (a == null) return null;
            var root = new GameObject("Accessory");
            root.transform.SetParent(head, false);
            var mat = Art.Solid(a.color, a.shape == "halo" ? a.color : (Color?)null);
            var dark = Art.Solid(Color.Lerp(a.color, Color.black, 0.45f));
            Transform r = root.transform;
            switch (a.shape)
            {
                case "cone":
                    Cyl(r, 0f, 0.075f, 0.2f, G(0, 0.2f, 0), mat);
                    Art.Sphere(r, 0.025f, dark, G(0, 0.31f, 0), Vector3.one);
                    break;
                case "top_hat":
                    Cyl(r, 0.15f, 0.15f, 0.015f, G(0, 0.115f, 0), mat);
                    Cyl(r, 0.085f, 0.085f, 0.16f, G(0, 0.2f, 0), mat);
                    Cyl(r, 0.087f, 0.087f, 0.03f, G(0, 0.14f, 0), dark);
                    break;
                case "crown":
                    Cyl(r, 0.1f, 0.1f, 0.05f, G(0, 0.14f, 0), mat);
                    for (int k = 0; k < 5; k++)
                    {
                        float ang = Mathf.PI * 2f * k / 5f;
                        Cyl(r, 0f, 0.025f, 0.06f, G(Mathf.Cos(ang) * 0.085f, 0.19f, Mathf.Sin(ang) * 0.085f), mat);
                    }
                    break;
                case "sunglasses":
                    Box(r, new Vector3(0.07f, 0.04f, 0.01f), G(-0.045f, 0.03f, -0.125f), mat);
                    Box(r, new Vector3(0.07f, 0.04f, 0.01f), G(0.045f, 0.03f, -0.125f), mat);
                    Box(r, new Vector3(0.03f, 0.01f, 0.01f), G(0, 0.04f, -0.125f), mat);
                    break;
                case "cap":
                    Art.Sphere(r, 0.135f, mat, G(0, 0.04f, 0), new Vector3(1f, 0.6f, 1f));
                    Box(r, new Vector3(0.16f, 0.012f, 0.12f), G(0, 0.07f, -0.15f), dark);
                    break;
                case "halo":
                    var ring = new GameObject("Halo");
                    ring.transform.SetParent(r, false);
                    ring.transform.localPosition = G(0, 0.24f, 0);
                    ring.AddComponent<MeshFilter>().sharedMesh = Torus(0.08f, 0.1f);
                    ring.AddComponent<MeshRenderer>().sharedMaterial = mat;
                    break;
                case "bow":
                    Art.Sphere(r, 0.025f, dark, G(0, 0.13f, -0.02f), Vector3.one);
                    Art.Sphere(r, 0.05f, mat, G(-0.055f, 0.13f, -0.02f), new Vector3(1f, 0.7f, 0.5f));
                    Art.Sphere(r, 0.05f, mat, G(0.055f, 0.13f, -0.02f), new Vector3(1f, 0.7f, 0.5f));
                    break;
            }
            return root;
        }

        static Vector3 G(float x, float y, float z) { return new Vector3(x, y, -z); }

        static void Box(Transform parent, Vector3 size, Vector3 pos, Material mat)
        {
            var go = GameObject.CreatePrimitive(PrimitiveType.Cube);
            Art.SetSolid(go, false);
            go.transform.SetParent(parent, false);
            go.transform.localPosition = pos;
            go.transform.localScale = size;
            go.GetComponent<MeshRenderer>().sharedMaterial = mat;
        }

        static readonly Dictionary<string, Mesh> _meshes = new Dictionary<string, Mesh>();

        static void Cyl(Transform parent, float top, float bottom, float h, Vector3 pos, Material mat)
        {
            string key = top + "/" + bottom + "/" + h;
            Mesh m;
            if (!_meshes.TryGetValue(key, out m)) _meshes[key] = m = Art.Cylinder(top, bottom, h, 14);
            var go = new GameObject("Part");
            go.transform.SetParent(parent, false);
            go.transform.localPosition = pos;
            go.AddComponent<MeshFilter>().sharedMesh = m;
            go.AddComponent<MeshRenderer>().sharedMaterial = mat;
        }

        static Mesh Torus(float inner, float outer)
        {
            const int seg = 24, side = 8;
            float tube = (outer - inner) * 0.5f, ring = (outer + inner) * 0.5f;
            var v = new List<Vector3>();
            var n = new List<Vector3>();
            var t = new List<int>();
            for (int i = 0; i <= seg; i++)
            {
                float a = Mathf.PI * 2f * i / seg;
                Vector3 c = new Vector3(Mathf.Cos(a), 0f, Mathf.Sin(a));
                for (int j = 0; j <= side; j++)
                {
                    float b = Mathf.PI * 2f * j / side;
                    Vector3 dir = c * Mathf.Cos(b) + Vector3.up * Mathf.Sin(b);
                    v.Add(c * ring + dir * tube);
                    n.Add(dir);
                }
            }
            for (int i = 0; i < seg; i++)
                for (int j = 0; j < side; j++)
                {
                    int a0 = i * (side + 1) + j, b0 = (i + 1) * (side + 1) + j;
                    t.Add(a0); t.Add(a0 + 1); t.Add(b0);
                    t.Add(b0); t.Add(a0 + 1); t.Add(b0 + 1);
                }
            var m = new Mesh();
            m.SetVertices(v);
            m.SetNormals(n);
            m.SetTriangles(t, 0);
            return m;
        }
    }
}
