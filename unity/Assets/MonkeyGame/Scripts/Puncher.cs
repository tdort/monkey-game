// Punching (port of scripts/puncher.gd): a hand moving faster than MinSpeed that
// reaches another gorilla's head or body sends a hit. Their game knocks itself back.
using System.Collections.Generic;
using UnityEngine;

namespace MonkeyGame
{
    public class Puncher
    {
        const float MinSpeed = 2.5f;
        const float HeadRadius = 0.22f;
        const float BodyRadius = 0.26f;
        const float Cooldown = 0.4f;
        const float MaxPunch = 8f;

        public System.Action<int, int, float> Punched; // target id, hand, strength

        readonly Vector3[] _prev = new Vector3[2];
        readonly bool[] _ready = new bool[2];
        readonly Dictionary<string, float> _cooldown = new Dictionary<string, float>();
        readonly List<string> _expired = new List<string>();

        public void Reset() { _ready[0] = _ready[1] = false; }

        public void Update(Vector3 left, Vector3 right, Vector3 bodyVelocity, float dt)
        {
            _expired.Clear();
            var keys = new List<string>(_cooldown.Keys);
            foreach (var k in keys)
            {
                _cooldown[k] -= dt;
                if (_cooldown[k] <= 0f) _expired.Add(k);
            }
            foreach (var k in _expired) _cooldown.Remove(k);
            if (dt <= 0f) return;
            var net = Net.I;
            var remote = RemotePlayers.I;
            for (int i = 0; i < 2; i++)
            {
                Vector3 p = i == 0 ? left : right;
                if (!_ready[i]) { _prev[i] = p; _ready[i] = true; continue; }
                Vector3 armVel = (p - _prev[i]) / dt - bodyVelocity;
                _prev[i] = p;
                float speed = armVel.magnitude;
                if (speed < MinSpeed || net == null || remote == null || net.room.Length == 0) continue;
                foreach (int id in remote.Targets())
                {
                    string key = id + ":" + i;
                    if (_cooldown.ContainsKey(key)) continue;
                    Vector3 head = remote.HeadPosition(id);
                    Vector3 body = head + new Vector3(0f, -0.38f, 0f);
                    if (Vector3.Distance(p, head) > HeadRadius + 0.07f && Vector3.Distance(p, body) > BodyRadius + 0.07f) continue;
                    float strength = Mathf.Clamp(speed * 1.3f, 2f, MaxPunch);
                    Vector3 v = (armVel.normalized + Vector3.up * 0.25f).normalized * strength;
                    net.SendHit(id, v);
                    _cooldown[key] = Cooldown;
                    if (Punched != null) Punched(id, i, strength);
                }
            }
        }
    }
}
