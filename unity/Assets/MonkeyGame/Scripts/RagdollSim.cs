// Limp-body simulation shared by the VR and PC players (port of scripts/ragdoll.gd).
// The body falls, bounces and tumbles; the arms dangle. Other players see the
// tumbling head and floppy hands. In VR your own view never tilts.
using UnityEngine;

namespace MonkeyGame
{
    public class RagdollSim
    {
        const float ArmLength = 0.42f;
        const float Bounce = 0.35f;
        const float FloorFriction = 2.5f;

        public bool active;
        public Quaternion tilt = Quaternion.identity;
        public Vector3 spin;
        public Vector3 velocity;
        readonly Vector3[] _hand = new Vector3[2];
        readonly Vector3[] _prev = new Vector3[2];
        Vector3 _lastHitNormal;
        bool _hitThisFrame;

        public void Start(Transform body, Vector3 velocity0, Vector3 leftHand, Vector3 rightHand)
        {
            active = true;
            velocity = velocity0;
            tilt = Quaternion.Euler(0f, body.eulerAngles.y, 0f);
            spin = new Vector3(Random.Range(-2f, 2f), Random.Range(-1f, 1f), Random.Range(-2f, 2f));
            _hand[0] = _prev[0] = leftHand;
            _hand[1] = _prev[1] = rightHand;
        }

        public void Stop() { active = false; }

        /// <summary>Call from OnControllerColliderHit.</summary>
        public void OnHit(Vector3 normal)
        {
            _lastHitNormal = normal;
            _hitThisFrame = true;
        }

        public void StepBody(CharacterController cc, float dt, float gravity)
        {
            velocity.y -= gravity * dt;
            Vector3 before = velocity;
            _hitThisFrame = false;
            CollisionFlags flags = cc.Move(velocity * dt);
            if (_hitThisFrame)
            {
                float into = Vector3.Dot(before, _lastHitNormal);
                if (into < -1f)
                {
                    velocity += -_lastHitNormal * into * (1f + Bounce);
                    spin += Vector3.Cross(_lastHitNormal, before) * 0.6f;
                }
                else if (into < 0f)
                {
                    velocity -= _lastHitNormal * into; // slide along
                }
            }
            if ((flags & CollisionFlags.Below) != 0)
            {
                float k = Mathf.Clamp01(FloorFriction * dt);
                velocity.x = Mathf.Lerp(velocity.x, 0f, k);
                velocity.z = Mathf.Lerp(velocity.z, 0f, k);
                Vector3 flat = new Vector3(velocity.x, 0f, velocity.z);
                spin = Vector3.Lerp(spin, Vector3.Cross(Vector3.up, flat) * 3f, Mathf.Clamp01(4f * dt));
            }
            spin *= Mathf.Exp(-0.8f * dt);
            if (spin.sqrMagnitude > 0.000001f)
                tilt = Quaternion.AngleAxis(spin.magnitude * dt * Mathf.Rad2Deg, spin.normalized) * tilt;
        }

        public Vector3 StepHand(int i, Vector3 head, float dt, float gravity)
        {
            float side = i == 0 ? -1f : 1f;
            Vector3 shoulder = head + tilt * new Vector3(side * 0.2f, -0.22f, 0f);
            Vector3 p = _hand[i];
            Vector3 v = (p - _prev[i]) * 0.97f;
            _prev[i] = p;
            p += v + Vector3.down * gravity * dt * dt;
            Vector3 d = p - shoulder;
            if (d.magnitude > ArmLength) p = shoulder + d.normalized * ArmLength;
            if (Vector3.Distance(p, shoulder) > 1.5f)
            {
                p = shoulder + Vector3.down * ArmLength;
                _prev[i] = p;
            }
            _hand[i] = p;
            return p;
        }
    }
}
