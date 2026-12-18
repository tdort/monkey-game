// Builds the map from Resources/MonkeyGame/map.json, which tools/export_map.gd
// exports from the Godot version, so both versions have the same world.
using System.Collections.Generic;
using UnityEngine;

namespace MonkeyGame
{
    public class Level : MonoBehaviour
    {
        public const int FarLayer = 8; // props on this layer aren't drawn beyond 85 m

        readonly Dictionary<string, Material> _mats = new Dictionary<string, Material>();
        readonly Dictionary<string, Mesh> _cylinders = new Dictionary<string, Mesh>();

        public void Build()
        {
            var asset = Resources.Load<TextAsset>("MonkeyGame/map");
            var map = asset != null ? Json.Parse(asset.text) as Dictionary<string, object> : null;
            if (map == null)
            {
                Debug.LogError("Monkey Game: map.json missing or unreadable");
                return;
            }
            MakeMaterials((Dictionary<string, object>)map["materials"]);
            int seed = 1;
            foreach (var o in (List<object>)map["shapes"]) AddShape((Dictionary<string, object>)o, seed++);
            foreach (var o in (List<object>)map["lights"]) AddLight((Dictionary<string, object>)o);
            foreach (var o in (List<object>)map["signs"]) AddSign((Dictionary<string, object>)o);
        }

        static Vector3 V3(object o)
        {
            var l = (List<object>)o;
            return Coords.FromGodot(new Vector3((float)Json.Num(l[0]), (float)Json.Num(l[1]), (float)Json.Num(l[2])));
        }

        static Quaternion Q(object o)
        {
            var l = (List<object>)o;
            return Coords.FromGodot(new Quaternion((float)Json.Num(l[0]), (float)Json.Num(l[1]), (float)Json.Num(l[2]), (float)Json.Num(l[3])));
        }

        static Color C(object o)
        {
            var l = (List<object>)o;
            return new Color((float)Json.Num(l[0]), (float)Json.Num(l[1]), (float)Json.Num(l[2]));
        }

        void AddShape(Dictionary<string, object> s, int seed)
        {
            string type = Json.Text(s, "t");
            bool solid = s.ContainsKey("solid") && (bool)s["solid"];
            bool far = s.ContainsKey("far") && (bool)s["far"];
            GameObject go;
            if (type == "box")
            {
                go = GameObject.CreatePrimitive(PrimitiveType.Cube);
                var l = (List<object>)s["s"];
                go.transform.localScale = new Vector3((float)Json.Num(l[0]), (float)Json.Num(l[1]), (float)Json.Num(l[2]));
                if (!solid) Destroy(go.GetComponent<Collider>());
            }
            else if (type == "cyl")
            {
                float top = (float)Json.Num(s, "top"), bottom = (float)Json.Num(s, "bottom"), h = (float)Json.Num(s, "h"), r = (float)Json.Num(s, "r");
                go = new GameObject("Cylinder");
                go.AddComponent<MeshFilter>().sharedMesh = Cylinder(top, bottom, h);
                go.AddComponent<MeshRenderer>();
                if (solid)
                {
                    var mc = go.AddComponent<MeshCollider>();
                    mc.sharedMesh = Cylinder(r, r, h);
                    mc.convex = true;
                }
            }
            else if (type == "sphere")
            {
                go = GameObject.CreatePrimitive(PrimitiveType.Sphere);
                go.transform.localScale = Vector3.one * (float)Json.Num(s, "r") * 2f;
                if (!solid) Destroy(go.GetComponent<Collider>());
            }
            else return;
            go.isStatic = true;
            go.layer = far ? FarLayer : 0;
            go.transform.SetParent(transform, false);
            go.transform.position = V3(s["p"]);
            go.transform.rotation = Q(s["q"]);
            Material m;
            if (!_mats.TryGetValue(Json.Text(s, "m"), out m)) m = _mats["rock"];
            go.GetComponent<MeshRenderer>().sharedMaterial = m;
            go.GetComponent<MeshRenderer>().shadowCastingMode = UnityEngine.Rendering.ShadowCastingMode.Off;
        }

        Mesh Cylinder(float top, float bottom, float h)
        {
            string key = top.ToString("F3") + "/" + bottom.ToString("F3") + "/" + h.ToString("F3");
            Mesh m;
            if (!_cylinders.TryGetValue(key, out m))
            {
                m = Art.Cylinder(top, bottom, h);
                _cylinders[key] = m;
            }
            return m;
        }

        void AddLight(Dictionary<string, object> l)
        {
            var go = new GameObject("Lamp");
            go.transform.SetParent(transform, false);
            go.transform.position = V3(l["p"]);
            var light = go.AddComponent<Light>();
            light.type = LightType.Point;
            light.color = C(l["c"]);
            light.intensity = (float)Json.Num(l, "e", 1) * 1.2f;
            light.range = (float)Json.Num(l, "range", 10);
            light.shadows = LightShadows.None;
            light.renderMode = LightRenderMode.ForcePixel;
        }

        void AddSign(Dictionary<string, object> s)
        {
            var go = new GameObject("Sign");
            go.transform.SetParent(transform, false);
            go.transform.position = V3(s["p"]);
            go.transform.rotation = Q(s["q"]);
            Art.Text(go.transform, Json.Text(s, "text"), (float)Json.Num(s, "size", 1), new Color(1f, 0.92f, 0.6f));
        }

        // --- Textures: same colours and noise style as the Godot version ---------

        void MakeMaterials(Dictionary<string, object> mats)
        {
            var shader = Shader.Find("MonkeyGame/Triplanar");
            int seed = 7;
            foreach (var kv in mats)
            {
                var d = (Dictionary<string, object>)kv.Value;
                Material m;
                if (d.ContainsKey("light"))
                {
                    m = new Material(shader);
                    bool cellular = Json.Text(d, "noise") == "cellular";
                    m.mainTexture = NoiseTexture(C(d["light"]), C(d["dark"]), cellular, (float)Json.Num(d, "freq", 0.1), seed++);
                    var sc = (List<object>)d["scale"];
                    float sx = (float)Json.Num(sc[0]), sy = (float)Json.Num(sc[1]), sz = (float)Json.Num(sc[2]);
                    m.SetFloat("_Scale", 1f);
                    m.SetVector("_Stretch", new Vector4(sx, sy, sz, 0));
                }
                else
                {
                    Color c = d.ContainsKey("color") ? C(d["color"]) : Color.white;
                    object e;
                    Color? glow = d.TryGetValue("emission", out e) && e != null ? (Color?)C(e) : null;
                    m = Art.Solid(c, glow.HasValue ? glow.Value * 1.5f : (Color?)null);
                }
                _mats[kv.Key] = m;
            }
        }

        static Texture2D NoiseTexture(Color light, Color dark, bool cellular, float freq, int seed)
        {
            const int size = 256;
            var tex = new Texture2D(size, size, TextureFormat.RGBA32, true);
            tex.wrapMode = TextureWrapMode.Repeat;
            tex.filterMode = FilterMode.Trilinear;
            tex.anisoLevel = 4;
            var px = new Color32[size * size];
            var rng = new System.Random(seed);
            float ox = (float)rng.NextDouble() * 1000f, oy = (float)rng.NextDouble() * 1000f;
            // Worley points for the cellular look, tiled so the texture is seamless
            int cells = Mathf.Max(2, Mathf.RoundToInt(size * freq * 0.5f));
            var pts = new Vector2[cells * cells];
            for (int i = 0; i < pts.Length; i++) pts[i] = new Vector2((float)rng.NextDouble(), (float)rng.NextDouble());
            for (int y = 0; y < size; y++)
            {
                for (int x = 0; x < size; x++)
                {
                    float u = (float)x / size, v = (float)y / size;
                    float n;
                    if (cellular)
                    {
                        float cx = u * cells, cy = v * cells;
                        int ix = Mathf.FloorToInt(cx), iy = Mathf.FloorToInt(cy);
                        float best = 9f;
                        for (int dy = -1; dy <= 1; dy++)
                            for (int dx = -1; dx <= 1; dx++)
                            {
                                int gx = ix + dx, gy = iy + dy;
                                int wx = ((gx % cells) + cells) % cells, wy = ((gy % cells) + cells) % cells;
                                Vector2 p = pts[wy * cells + wx] + new Vector2(gx, gy);
                                best = Mathf.Min(best, Vector2.Distance(p, new Vector2(cx, cy)));
                            }
                        n = Mathf.Clamp01(best * 1.1f);
                    }
                    else
                    {
                        // seamless fractal noise: blend four shifted samples
                        n = 0f;
                        float amp = 0.5f, f = freq * size * 0.25f;
                        for (int o = 0; o < 3; o++)
                        {
                            float a = Mathf.PerlinNoise(ox + u * f, oy + v * f);
                            float b = Mathf.PerlinNoise(ox + (u - 1f) * f, oy + v * f);
                            float c = Mathf.PerlinNoise(ox + u * f, oy + (v - 1f) * f);
                            float d = Mathf.PerlinNoise(ox + (u - 1f) * f, oy + (v - 1f) * f);
                            float s = Mathf.Lerp(Mathf.Lerp(a, b, u), Mathf.Lerp(c, d, u), v);
                            n += s * amp;
                            amp *= 0.5f;
                            f *= 2f;
                        }
                        n = Mathf.Clamp01((n - 0.2f) * 1.6f);
                    }
                    px[y * size + x] = Color.Lerp(dark, light, n);
                }
            }
            tex.SetPixels32(px);
            tex.Apply(true, true);
            return tex;
        }
    }
}
