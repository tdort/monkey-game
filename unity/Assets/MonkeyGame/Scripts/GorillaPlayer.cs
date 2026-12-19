// Gorilla arm locomotion for Quest (Unity port of scripts/player.gd).
//
// Each hand is a small sphere that can't pass through the world. A hand pressed
// into a surface sticks and pushes the body the other way; let go mid-swing
// and you keep the speed. Free hands travel with the body, so flying doesn't
// drag them into the ground. Tracking glitches are ignored.
using System.Collections.Generic;
using UnityEngine;
using UnityEngine.XR;

namespace MonkeyGame
{
    [RequireComponent(typeof(CharacterController))]
    public class GorillaPlayer : PlayerBase
    {
        // --- Tuning (same as the Godot version) ---
        public float handRadius = 0.07f;
        public Vector3 handOffset = new Vector3(0f, -0.01f, -0.03f);
        public float maxArmLength = 1.1f;
        public float unstickDistance = 0.3f;
        public float glitchDistance = 0.3f;
        public float maxPushSpeed = 12f;
        public float jumpMultiplier = 1.3f;
        public float maxJumpSpeed = 8.5f;
        public float minLaunchSpeed = 0.5f;
        public float gravity = 9.8f;
        public float groundFriction = 10f;
        public float snapTurnDegrees = 45f;
        public float respawnHeight = -25f;

        public const int WorldMask = (1 << 0) | (1 << 8);
        const int VelocityHistory = 4;

        class Hand
        {
            public XRNode node;
            public Transform controller;
            public Transform visual;
            public AudioSource audio;
            public Vector3 pos, local, lastTarget;
            public bool touching, initialised;
            public bool tracked;
        }

        Transform _origin;
        Camera _camera;
        CharacterController _body;
        readonly Hand[] _hands = new Hand[2];
        Vector3 _velocity;
        readonly List<Vector3> _history = new List<Vector3>();
        bool _wasTouching;
        bool _turnReady = true, _heightStickReady = true;
        bool _calibrated;
        int _trackedFrames;
        bool _lastY;
        Vector3 _spawnPos;
        Quaternion _spawnRot;
        AudioClip _tap, _punchSound;
        readonly RagdollSim _rag = new RagdollSim();
        readonly Puncher _puncher = new Puncher();
        float _noGrip;
        Vector3 _lastBodyPos, _bodyVelocity;
        bool _lastB;
        Material _vignette;
        GameObject _vignetteQuad;
        float _vignetteAmount;

        public override Camera Camera { get { return _camera; } }
        public override bool IsVR { get { return true; } }
        public override Vector3 HeadPosition { get { return _camera.transform.position; } }
        public override Quaternion HeadRotation { get { return _rag.active ? _rag.tilt : _camera.transform.rotation; } }
        public override Vector3 HandPosition(int i) { return _hands[i].pos; }
        public override Quaternion HandRotation(int i) { return _hands[i].controller.rotation; }
        public override bool IsRagdolled { get { return _rag.active; } }
        public bool HandTracked(int i) { return _hands[i].tracked; }

        public void Build()
        {
            I = this;
            gameObject.layer = 2; // Ignore Raycast: hands and other queries skip our own body
            _spawnPos = transform.position;
            _spawnRot = transform.rotation;

            _body = GetComponent<CharacterController>();
            _body.radius = 0.18f;
            _body.height = 1.0f;
            _body.center = new Vector3(0, 0.5f, 0);
            _body.skinWidth = 0.02f;
            _body.stepOffset = 0.1f;
            _body.slopeLimit = 50f;
            _body.minMoveDistance = 0f;

            _origin = new GameObject("XROrigin").transform;
            _origin.SetParent(transform, false);
            var camGo = new GameObject("Camera");
            camGo.tag = "MainCamera";
            camGo.transform.SetParent(_origin, false);
            camGo.transform.localPosition = new Vector3(0, 1.6f, 0);
            _camera = camGo.AddComponent<Camera>();
            _camera.nearClipPlane = 0.05f;
            _camera.farClipPlane = 300f;
            _camera.clearFlags = CameraClearFlags.SolidColor;
            _camera.backgroundColor = new Color(0.55f, 0.75f, 0.95f);
            var cull = new float[32];
            cull[8] = 85f; // far props (layer 8) aren't drawn beyond 85 m
            _camera.layerCullDistances = cull;
            _camera.layerCullSpherical = true;
            camGo.AddComponent<AudioListener>();

            _tap = MakeTapSound(140f);
            _punchSound = MakeTapSound(70f);
            _puncher.Punched = OnPunched;
            _lastBodyPos = transform.position;
            BuildVignette();
            GameSettings.Changed += () => { if (_rag.active && !GameSettings.Ragdoll) ToggleRagdoll(); };
            for (int i = 0; i < 2; i++)
            {
                var h = new Hand();
                h.node = i == 0 ? XRNode.LeftHand : XRNode.RightHand;
                h.controller = new GameObject(i == 0 ? "LeftController" : "RightController").transform;
                h.controller.SetParent(_origin, false);
                h.controller.localPosition = new Vector3(i == 0 ? -0.25f : 0.25f, 1.1f, 0.3f);
                h.visual = MakeHandVisual(i == 0);
                h.audio = h.visual.gameObject.AddComponent<AudioSource>();
                h.audio.clip = _tap;
                h.audio.spatialBlend = 1f;
                h.audio.playOnAwake = false;
                _hands[i] = h;
            }
        }

        void Start()
        {
            var subsystems = new List<XRInputSubsystem>();
            SubsystemManager.GetSubsystems(subsystems);
            foreach (var s in subsystems) s.TrySetTrackingOriginMode(TrackingOriginModeFlags.Floor);
            Application.onBeforeRender += UpdateTracking;
        }

        void OnDestroy() { Application.onBeforeRender -= UpdateTracking; }

        // --- Tracking ---------------------------------------------------------

        void UpdateTracking()
        {
            var head = InputDevices.GetDeviceAtXRNode(XRNode.CenterEye);
            Vector3 p;
            Quaternion r;
            if (head.TryGetFeatureValue(CommonUsages.centerEyePosition, out p) || head.TryGetFeatureValue(CommonUsages.devicePosition, out p))
                _camera.transform.localPosition = p;
            if (head.TryGetFeatureValue(CommonUsages.centerEyeRotation, out r) || head.TryGetFeatureValue(CommonUsages.deviceRotation, out r))
                _camera.transform.localRotation = r;
            for (int i = 0; i < 2; i++)
            {
                var dev = InputDevices.GetDeviceAtXRNode(_hands[i].node);
                bool okP = dev.TryGetFeatureValue(CommonUsages.devicePosition, out p);
                bool okR = dev.TryGetFeatureValue(CommonUsages.deviceRotation, out r);
                if (okP) _hands[i].controller.localPosition = p;
                if (okR) _hands[i].controller.localRotation = r;
                _hands[i].tracked = okP && dev.isValid;
            }
        }

        Vector2 Stick(int i)
        {
            Vector2 v;
            return InputDevices.GetDeviceAtXRNode(_hands[i].node).TryGetFeatureValue(CommonUsages.primary2DAxis, out v) ? v : Vector2.zero;
        }

        bool Button(int i, InputFeatureUsage<bool> usage)
        {
            bool v;
            return InputDevices.GetDeviceAtXRNode(_hands[i].node).TryGetFeatureValue(usage, out v) && v;
        }

        public override void Haptic(int i, float amplitude, float seconds)
        {
            var dev = InputDevices.GetDeviceAtXRNode(_hands[i].node);
            if (dev.isValid) dev.SendHapticImpulse(0, amplitude, seconds);
        }

        // --- Main loop -------------------------------------------------------------

        void Update()
        {
            float dt = Mathf.Max(Time.deltaTime, 0.0001f);
            UpdateTracking();
            if (!_calibrated) TryCalibrate();
            bool y = Button(0, CommonUsages.secondaryButton);
            if (y && !_lastY) Calibrate(); // Y: stand straight and press to reset your height
            _lastY = y;
            bool b = Button(1, CommonUsages.secondaryButton);
            if (b && !_lastB) ToggleRagdoll(); // B: go limp / get back up
            _lastB = b;
            UpdateBodyShape();
            SnapTurn();
            HeightStick();
            _noGrip = Mathf.Max(_noGrip - dt, 0f);

            if (_rag.active)
            {
                _rag.StepBody(_body, dt, gravity);
                for (int i = 0; i < 2; i++)
                {
                    _hands[i].pos = _rag.StepHand(i, _camera.transform.position, dt, gravity);
                    _hands[i].touching = false;
                    _hands[i].initialised = false;
                    _hands[i].visual.position = _hands[i].pos;
                }
                AfterMove(dt);
                return;
            }

            Vector3 push = Vector3.zero;
            int touchCount = 0;
            bool newContact = false;
            float maxStep = maxPushSpeed * dt;

            foreach (var hand in _hands)
            {
                Vector3 target = hand.controller.TransformPoint(handOffset);
                Vector3 localTarget = transform.InverseTransformPoint(target);

                if (hand.initialised && !hand.touching) hand.pos = transform.TransformPoint(hand.local);

                if (!hand.initialised)
                {
                    PlaceHand(hand, target);
                    hand.lastTarget = localTarget;
                    hand.initialised = true;
                    continue;
                }
                float jump = Vector3.Distance(localTarget, hand.lastTarget);
                hand.lastTarget = localTarget;
                if (jump > glitchDistance) { PlaceHand(hand, target); continue; }

                if (Vector3.Distance(hand.pos, _camera.transform.position) > maxArmLength || Overlaps(hand.pos))
                    PlaceHand(hand, target);
                if (hand.touching && Vector3.Distance(hand.pos, target) > unstickDistance)
                {
                    PlaceHand(hand, target);
                    continue;
                }

                Vector3 motion = target - hand.pos;
                Vector3 contact = hand.pos;
                bool hit;
                if (hand.touching && motion.magnitude < 0.0005f) hit = true;
                else
                {
                    hit = Sweep(hand.pos, motion, out contact);
                    if (!hit && Overlaps(target)) { hit = true; contact = hand.pos; }
                }
                if (!hit || _noGrip > 0f)
                {
                    if (!hit) hand.pos = target;
                    hand.touching = false;
                    continue;
                }
                if (!hand.touching) { OnHandHit(hand, motion.magnitude / dt); newContact = true; }
                hand.pos = contact;
                hand.touching = true;
                push += Vector3.ClampMagnitude(hand.pos - target, maxStep);
                touchCount++;
            }

            Matrix4x4 xfBefore = transform.localToWorldMatrix;
            if (touchCount > 0)
            {
                Vector3 before = transform.position;
                _body.Move(push / touchCount);
                if (newContact)
                {
                    // A hand just landed: this push only lifts it back out of the surface
                    // you fell onto. Counting it made landing on your hands bounce you up.
                    _history.Clear();
                }
                else
                {
                    Vector3 moved = Vector3.ClampMagnitude((transform.position - before) / dt, maxPushSpeed);
                    _history.Add(moved);
                    if (_history.Count > VelocityHistory) _history.RemoveAt(0);
                }
                _velocity = Vector3.zero;
            }
            else
            {
                if (_wasTouching) Launch();
                _velocity.y -= gravity * dt;
                if (_body.isGrounded)
                {
                    float k = Mathf.Clamp01(groundFriction * dt);
                    _velocity.x = Mathf.Lerp(_velocity.x, 0f, k);
                    _velocity.z = Mathf.Lerp(_velocity.z, 0f, k);
                }
                var flags = _body.Move(_velocity * dt);
                if ((flags & CollisionFlags.Below) != 0 && _velocity.y < 0f) _velocity.y = -1f;
                if ((flags & CollisionFlags.Above) != 0 && _velocity.y > 0f) _velocity.y = 0f;
            }
            _wasTouching = touchCount > 0;
            CarryFreeHands(xfBefore);

            foreach (var hand in _hands)
            {
                hand.visual.position = hand.pos;
                hand.visual.rotation = hand.controller.rotation;
            }
            AfterMove(dt);
        }

        /// <summary>
        /// After the body moves, free hands move with it. Their targets were worked out
        /// before the move, so otherwise they trail a frame behind at speed and grab
        /// things behind you. Swept, so they still stop at walls.
        /// </summary>
        void CarryFreeHands(Matrix4x4 before)
        {
            Matrix4x4 delta = transform.localToWorldMatrix * before.inverse;
            foreach (var hand in _hands)
            {
                if (hand.touching || !hand.initialised) continue;
                Vector3 want = delta.MultiplyPoint3x4(hand.pos);
                Vector3 contact;
                hand.pos = Sweep(hand.pos, want - hand.pos, out contact) ? contact : want;
            }
        }

        void AfterMove(float dt)
        {
            _bodyVelocity = (transform.position - _lastBodyPos) / dt;
            _lastBodyPos = transform.position;
            foreach (var hand in _hands)
                if (!hand.touching) hand.local = transform.InverseTransformPoint(hand.pos);
            if (!_rag.active) _puncher.Update(_hands[0].pos, _hands[1].pos, _bodyVelocity, dt);
            UpdateVignette(dt);
            if (transform.position.y < respawnHeight) Respawn();
        }

        void OnControllerColliderHit(ControllerColliderHit hit) { _rag.OnHit(hit.normal); }

        // --- Ragdoll (B) --------------------------------------------------------------

        public override void ToggleRagdoll()
        {
            if (_rag.active)
            {
                _rag.Stop();
                _velocity = Vector3.zero;
                foreach (var h in _hands) { h.initialised = false; h.touching = false; }
                _puncher.Reset();
            }
            else if (GameSettings.Ragdoll)
            {
                _rag.Start(transform, _bodyVelocity, _hands[0].pos, _hands[1].pos);
                foreach (var h in _hands) h.touching = false;
            }
        }

        // --- Punching -------------------------------------------------------------------

        void OnPunched(int target, int hand, float strength)
        {
            Haptic(hand, Mathf.Clamp(strength / 6f, 0.4f, 1f), 0.12f);
            _hands[hand].audio.PlayOneShot(_punchSound, 1f);
        }

        public override void ApplyHit(Vector3 v)
        {
            for (int i = 0; i < 2; i++) { _hands[i].touching = false; Haptic(i, 0.8f, 0.15f); }
            _noGrip = 0.25f;
            _history.Clear();
            _wasTouching = false;
            Vector3 kick = Vector3.ClampMagnitude(_bodyVelocity, 3f) + v * (_rag.active ? 1.3f : 1f);
            if (_rag.active) _rag.velocity = kick;
            else _velocity = kick;
            _hands[0].audio.PlayOneShot(_punchSound, 1f);
        }

        // --- Comfort vignette ---------------------------------------------------------------
        // Darkens the edges of your view while you move fast (swinging, flying, punched,
        // ragdoll). Less motion in side vision = much less motion sickness.

        void BuildVignette()
        {
            var shader = Shader.Find("MonkeyGame/Vignette");
            if (shader == null) return;
            _vignette = new Material(shader);
            _vignetteQuad = GameObject.CreatePrimitive(PrimitiveType.Quad);
            Destroy(_vignetteQuad.GetComponent<Collider>());
            _vignetteQuad.name = "ComfortVignette";
            _vignetteQuad.transform.SetParent(_camera.transform, false);
            _vignetteQuad.transform.localPosition = new Vector3(0f, 0f, 0.08f);
            _vignetteQuad.transform.localScale = Vector3.one;
            var r = _vignetteQuad.GetComponent<MeshRenderer>();
            r.sharedMaterial = _vignette;
            r.shadowCastingMode = UnityEngine.Rendering.ShadowCastingMode.Off;
            _vignetteQuad.SetActive(false);
        }

        void UpdateVignette(float dt)
        {
            if (_vignette == null) return;
            float want = 0f;
            if (GameSettings.Comfort)
            {
                want = Mathf.Clamp01((_bodyVelocity.magnitude - 1.5f) / 5f) * 0.85f;
                if (_rag.active) want = Mathf.Max(want, 0.55f);
            }
            _vignetteAmount = Mathf.Lerp(_vignetteAmount, want, Mathf.Clamp01(6f * dt));
            _vignette.SetFloat("_Amount", _vignetteAmount);
            _vignetteQuad.SetActive(_vignetteAmount > 0.01f);
        }

        void Launch()
        {
            if (_history.Count == 0) return;
            Vector3 avg = Vector3.zero;
            foreach (var v in _history) avg += v;
            avg /= _history.Count;
            _history.Clear();
            _velocity = avg.magnitude < minLaunchSpeed ? Vector3.zero : Vector3.ClampMagnitude(avg * jumpMultiplier, maxJumpSpeed);
        }

        void PlaceHand(Hand hand, Vector3 target)
        {
            Vector3 head = _camera.transform.position;
            Vector3 contact;
            bool hit = Sweep(head, target - head, out contact);
            if (!hit && Overlaps(target)) { hit = true; contact = head; }
            hand.pos = hit ? contact : target;
            hand.touching = false;
        }

        bool Sweep(Vector3 from, Vector3 motion, out Vector3 contact)
        {
            contact = from;
            float len = motion.magnitude;
            if (len < 0.00001f) return false;
            Vector3 dir = motion / len;
            RaycastHit hit;
            if (Physics.SphereCast(from, handRadius, dir, out hit, len, WorldMask, QueryTriggerInteraction.Ignore))
            {
                contact = from + dir * Mathf.Max(hit.distance - 0.003f, 0f);
                return true;
            }
            return false;
        }

        bool Overlaps(Vector3 p)
        {
            return Physics.CheckSphere(p, handRadius, WorldMask, QueryTriggerInteraction.Ignore);
        }

        void UpdateBodyShape()
        {
            Vector3 head = transform.InverseTransformPoint(_camera.transform.position);
            float height = Mathf.Clamp(head.y + 0.1f, 0.4f, 2.0f);
            _body.height = height;
            _body.radius = Mathf.Min(0.18f, height * 0.5f);
            _body.center = new Vector3(head.x, height * 0.5f, head.z);
        }

        void SnapTurn()
        {
            float x = Stick(1).x;
            if (Mathf.Abs(x) < 0.3f) { _turnReady = true; return; }
            if (!_turnReady || Mathf.Abs(x) < 0.75f) return;
            _turnReady = false;
            transform.RotateAround(_camera.transform.position, Vector3.up, snapTurnDegrees * Mathf.Sign(x));
            foreach (var h in _hands) { h.initialised = false; h.touching = false; }
        }

        // --- Height: your eyes sit HeadHeight above the ground, like a gorilla ---

        void TryCalibrate()
        {
            var head = InputDevices.GetDeviceAtXRNode(XRNode.CenterEye);
            bool tracked = head.isValid;
            _trackedFrames++;
            if ((tracked && _trackedFrames >= 40) || _trackedFrames >= 180) Calibrate();
        }

        void Calibrate()
        {
            var o = _origin.localPosition;
            o.y = GameSettings.HeadHeight - _camera.transform.localPosition.y;
            _origin.localPosition = o;
            _calibrated = true;
            foreach (var h in _hands) { h.initialised = false; h.touching = false; }
        }

        void HeightStick()
        {
            float y = Stick(0).y;
            if (Mathf.Abs(y) < 0.3f) { _heightStickReady = true; return; }
            if (!_heightStickReady || Mathf.Abs(y) < 0.75f) return;
            _heightStickReady = false;
            float now = GameSettings.HeadHeight;
            float next = Mathf.Clamp(now + 0.05f * Mathf.Sign(y), 0.35f, 1.0f);
            float change = next - now;
            if (Mathf.Approximately(change, 0f)) { Haptic(0, 0.8f, 0.12f); return; }
            GameSettings.HeadHeight = next;
            var o = _origin.localPosition;
            o.y += change;
            _origin.localPosition = o;
            Haptic(0, 0.25f, 0.03f);
        }

        void OnHandHit(Hand hand, float speed)
        {
            float strength = Mathf.Clamp(speed / 4f, 0.15f, 1f);
            Haptic(hand == _hands[0] ? 0 : 1, strength, 0.06f);
            if (speed > 0.5f)
            {
                hand.audio.volume = strength * 0.6f;
                hand.audio.pitch = Random.Range(0.9f, 1.15f);
                hand.audio.Play();
            }
        }

        void Respawn()
        {
            _rag.Stop();
            _body.enabled = false;
            transform.SetPositionAndRotation(_spawnPos, _spawnRot);
            _body.enabled = true;
            _velocity = Vector3.zero;
            _history.Clear();
            foreach (var h in _hands) { h.initialised = false; h.touching = false; }
        }

        // --- Visuals and sounds ------------------------------------------------------

        public static Transform MakeHandVisual(bool left, float handRadius = 0.07f)
        {
            var root = new GameObject(left ? "LeftHand" : "RightHand").transform;
            var mat = Art.Solid(new Color(0.25f, 0.2f, 0.18f));
            Art.Sphere(root, handRadius, mat, Vector3.zero, new Vector3(1f, 0.85f, 1.15f));
            var thumb = GameObject.CreatePrimitive(PrimitiveType.Capsule);
            Object.Destroy(thumb.GetComponent<Collider>());
            thumb.transform.SetParent(root, false);
            thumb.transform.localScale = new Vector3(0.036f, 0.035f, 0.036f);
            thumb.transform.localPosition = new Vector3(left ? 0.05f : -0.05f, 0.02f, 0.02f);
            thumb.transform.localRotation = Quaternion.Euler(-70f, 0f, 0f);
            thumb.GetComponent<MeshRenderer>().sharedMaterial = mat;
            return root;
        }

        public static AudioClip MakeTapSound(float freq)
        {
            int rate = 22050;
            int n = (int)(rate * 0.09f);
            var data = new float[n];
            for (int i = 0; i < n; i++)
            {
                float t = (float)i / rate;
                float env = Mathf.Exp(-t * 55f);
                data[i] = (Mathf.Sin(2f * Mathf.PI * freq * t) * 0.7f + Mathf.Sin(2f * Mathf.PI * freq * 2.2f * t) * 0.2f
                    + Random.Range(-0.25f, 0.25f) * Mathf.Exp(-t * 200f)) * env;
            }
            var clip = AudioClip.Create("tap", n, 1, rate, false);
            clip.SetData(data, 0);
            return clip;
        }
    }
}
