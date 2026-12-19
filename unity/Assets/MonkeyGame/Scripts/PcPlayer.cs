// PC (keyboard + mouse) gorilla, port of scripts/pc_player.gd. Same size as a VR
// gorilla, same server and rooms.
//
//   WASD / arrows   move          Space   jump        Shift   run
//   Mouse           look          Esc     free the mouse
//   Hold left / right mouse button: reach out with that hand where you aim.
//   Hands are solid: grab the ground or a wall and move the mouse to drag
//   yourself along, then let go to launch, just like VR arm movement.
//   Clicking the computer's keys types on it. F ragdoll, M mic, F1 help.
using System.Collections.Generic;
using UnityEngine;

namespace MonkeyGame
{
    [RequireComponent(typeof(CharacterController))]
    public class PcPlayer : PlayerBase
    {
        public float eyeHeight = 0.6f;
        public float walkSpeed = 4f;
        public float runSpeed = 7f;
        public float jumpSpeed = 5.5f;
        public float gravity = 9.8f;
        public float mouseSensitivity = 2.2f;   // degrees per mouse unit
        public float clickReach = 3f;
        public float armReach = 1f;
        public float handRadius = 0.07f;
        public float maxPushSpeed = 12f;
        public float jumpMultiplier = 1.3f;
        public float maxJumpSpeed = 8.5f;
        public float minLaunchSpeed = 0.5f;
        public float handSpeed = 4f;
        public float respawnHeight = -25f;

        const int VelocityHistory = 4;

        class Hand
        {
            public Transform visual;
            public AudioSource audio;
            public Vector3 pos, offset, local;
            public bool touching, held, initialised;
        }

        Camera _camera;
        CharacterController _body;
        readonly Hand[] _hands = new Hand[2];
        Vector3 _velocity;
        float _pitch, _roll, _walkPhase;
        Vector3 _spawnPos;
        Quaternion _spawnRot;
        readonly List<Vector3> _history = new List<Vector3>();
        bool _wasTouching;
        readonly RagdollSim _rag = new RagdollSim();
        readonly Puncher _puncher = new Puncher();
        float _noGrip;
        Vector3 _lastBodyPos, _bodyVelocity;
        bool _help = true;
        AudioClip _punchSound;
        GUIStyle _helpStyle, _crossStyle;

        public override Camera Camera { get { return _camera; } }
        public override bool IsVR { get { return false; } }
        public override Vector3 HeadPosition { get { return _camera.transform.position; } }
        public override Quaternion HeadRotation { get { return _rag.active ? _rag.tilt : _camera.transform.rotation; } }
        public override Vector3 HandPosition(int i) { return _hands[i].pos; }
        public override Quaternion HandRotation(int i) { return _camera.transform.rotation; }
        public override bool IsRagdolled { get { return _rag.active; } }

        bool Captured { get { return Cursor.lockState == CursorLockMode.Locked; } }

        public void Build()
        {
            I = this;
            gameObject.layer = 2; // our own body is skipped by hand and click queries
            _spawnPos = transform.position;
            _spawnRot = transform.rotation;
            _body = GetComponent<CharacterController>();
            _body.height = 0.7f;
            _body.radius = 0.2f;
            _body.center = new Vector3(0f, 0.35f, 0f);
            _body.skinWidth = 0.02f;
            _body.stepOffset = 0.15f;
            _body.slopeLimit = 50f;
            _body.minMoveDistance = 0f;

            var camGo = new GameObject("Camera");
            camGo.tag = "MainCamera";
            camGo.transform.SetParent(transform, false);
            camGo.transform.localPosition = new Vector3(0f, eyeHeight, 0f);
            _camera = camGo.AddComponent<Camera>();
            _camera.nearClipPlane = 0.03f;
            _camera.farClipPlane = 300f;
            _camera.fieldOfView = 75f;
            _camera.clearFlags = CameraClearFlags.SolidColor;
            _camera.backgroundColor = new Color(0.55f, 0.75f, 0.95f);
            var cull = new float[32];
            cull[8] = 85f;
            _camera.layerCullDistances = cull;
            _camera.layerCullSpherical = true;
            camGo.AddComponent<AudioListener>();

            _punchSound = GorillaPlayer.MakeTapSound(70f);
            for (int i = 0; i < 2; i++)
            {
                var h = new Hand();
                h.visual = GorillaPlayer.MakeHandVisual(i == 0, handRadius);
                h.audio = h.visual.gameObject.AddComponent<AudioSource>();
                h.audio.spatialBlend = 1f;
                h.audio.playOnAwake = false;
                _hands[i] = h;
            }
            _puncher.Punched = (id, hand, strength) => _hands[hand].audio.PlayOneShot(_punchSound, 1f);
            _lastBodyPos = transform.position;
            GameSettings.Changed += () => { if (_rag.active && !GameSettings.Ragdoll) ToggleRagdoll(); };
            Cursor.lockState = CursorLockMode.Locked;
            Cursor.visible = false;
        }

        // --- Input (every frame) -----------------------------------------------------

        void Update()
        {
            if (Captured)
            {
                transform.Rotate(0f, Input.GetAxisRaw("Mouse X") * mouseSensitivity, 0f, Space.World);
                _pitch = Mathf.Clamp(_pitch - Input.GetAxisRaw("Mouse Y") * mouseSensitivity, -89f, 89f);
            }
            for (int i = 0; i < 2; i++)
            {
                if (Input.GetMouseButtonDown(i))
                {
                    if (!Captured) { Capture(); continue; }
                    _hands[i].held = !_rag.active;
                    Click(i);
                }
                if (Input.GetMouseButtonUp(i)) _hands[i].held = false;
            }
            if (Input.GetKeyDown(KeyCode.Escape))
            {
                Cursor.lockState = CursorLockMode.None;
                Cursor.visible = true;
                foreach (var h in _hands) h.held = false;
            }
            if (Input.GetKeyDown(KeyCode.F1)) _help = !_help;
            if (Input.GetKeyDown(KeyCode.F)) ToggleRagdoll();
            if (Input.GetKeyDown(KeyCode.M)) GameSettings.Mic = !GameSettings.Mic;

            float dt = Time.deltaTime;
            _walkPhase += dt * (2f + new Vector2(_velocity.x, _velocity.z).magnitude * 2.2f);
            float wantRoll = 0f;
            if (_rag.active)
            {
                Vector3 up = _rag.tilt * Vector3.up;
                wantRoll = Mathf.Clamp(up.x * 1.2f, -0.9f, 0.9f) * Mathf.Rad2Deg;
            }
            _roll = Mathf.Lerp(_roll, wantRoll, Mathf.Clamp01(5f * dt));
            _camera.transform.localRotation = Quaternion.Euler(_pitch, 0f, _roll);
        }

        void Capture()
        {
            Cursor.lockState = CursorLockMode.Locked;
            Cursor.visible = false;
        }

        // --- Movement (fixed step) ---------------------------------------------------------

        void FixedUpdate()
        {
            float dt = Time.fixedDeltaTime;
            _noGrip = Mathf.Max(_noGrip - dt, 0f);
            if (_rag.active)
            {
                _rag.StepBody(_body, dt, gravity);
                for (int i = 0; i < 2; i++)
                {
                    _hands[i].pos = _rag.StepHand(i, _camera.transform.position, dt, gravity);
                    _hands[i].touching = false;
                    _hands[i].initialised = false;
                }
                AfterMove(dt);
                return;
            }

            Vector3 push = Vector3.zero;
            int touchCount = 0;
            float maxStep = maxPushSpeed * dt;
            for (int i = 0; i < 2; i++)
            {
                var h = _hands[i];
                Vector3 target = HandTarget(i, dt);
                if (h.initialised && !h.touching) h.pos = transform.TransformPoint(h.local);
                if (!h.initialised)
                {
                    PlaceHand(h, target);
                    h.initialised = true;
                    continue;
                }
                if (Vector3.Distance(h.pos, _camera.transform.position) > armReach + 0.6f || Overlaps(h.pos))
                    PlaceHand(h, target);
                Vector3 motion = target - h.pos;
                Vector3 contact = h.pos;
                bool hit;
                if (h.touching && motion.magnitude < 0.02f) hit = true; // gripping: small jitters don't let go
                else
                {
                    hit = Sweep(h.pos, motion, out contact);
                    if (!hit && Overlaps(target)) { hit = true; contact = h.pos; }
                }
                if (!hit || _noGrip > 0f)
                {
                    if (!hit) h.pos = target;
                    h.touching = false;
                    continue;
                }
                bool firstTouch = !h.touching;
                h.pos = contact;
                h.touching = h.held; // only a held-out hand grips
                if (h.held)
                {
                    touchCount++;
                    if (!firstTouch) push += Vector3.ClampMagnitude(h.pos - target, maxStep);
                }
            }

            Matrix4x4 xfBefore = transform.localToWorldMatrix;
            if (touchCount > 0)
            {
                Vector3 before = transform.position;
                _body.Move(push / touchCount);
                Vector3 moved = Vector3.ClampMagnitude((transform.position - before) / dt, maxPushSpeed);
                _history.Add(moved);
                if (_history.Count > VelocityHistory) _history.RemoveAt(0);
                _velocity = Vector3.zero;
            }
            else
            {
                if (_wasTouching) Launch();
                Walk(dt);
            }
            _wasTouching = touchCount > 0;
            CarryFreeHands(xfBefore);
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
            foreach (var h in _hands)
            {
                if (h.touching || !h.initialised) continue;
                Vector3 want = delta.MultiplyPoint3x4(h.pos);
                Vector3 contact;
                h.pos = Sweep(h.pos, want - h.pos, out contact) ? contact : want;
            }
        }

        void AfterMove(float dt)
        {
            _bodyVelocity = (transform.position - _lastBodyPos) / Mathf.Max(dt, 0.0001f);
            _lastBodyPos = transform.position;
            foreach (var h in _hands)
                if (!h.touching) h.local = transform.InverseTransformPoint(h.pos);
            if (!_rag.active) _puncher.Update(_hands[0].pos, _hands[1].pos, _bodyVelocity, dt);
            if (transform.position.y < respawnHeight)
            {
                _rag.Stop();
                _body.enabled = false;
                transform.SetPositionAndRotation(_spawnPos, _spawnRot);
                _body.enabled = true;
                _velocity = Vector3.zero;
                foreach (var h in _hands) h.initialised = false;
            }
        }

        void LateUpdate()
        {
            foreach (var h in _hands)
            {
                h.visual.position = h.pos;
                h.visual.rotation = _camera.transform.rotation;
            }
        }

        void Walk(float dt)
        {
            Vector2 input = Vector2.zero;
            if (Captured)
            {
                input.x = (Key(KeyCode.D) || Key(KeyCode.RightArrow) ? 1f : 0f) - (Key(KeyCode.A) || Key(KeyCode.LeftArrow) ? 1f : 0f);
                input.y = (Key(KeyCode.W) || Key(KeyCode.UpArrow) ? 1f : 0f) - (Key(KeyCode.S) || Key(KeyCode.DownArrow) ? 1f : 0f);
            }
            input = Vector2.ClampMagnitude(input, 1f);
            float speed = Key(KeyCode.LeftShift) || Key(KeyCode.RightShift) ? runSpeed : walkSpeed;
            Vector3 wish = transform.rotation * new Vector3(input.x, 0f, input.y) * speed;
            bool grounded = _body.isGrounded;
            if (grounded)
            {
                float k = Mathf.Clamp01(12f * dt);
                _velocity.x = Mathf.Lerp(_velocity.x, wish.x, k);
                _velocity.z = Mathf.Lerp(_velocity.z, wish.z, k);
            }
            else if (input != Vector2.zero)
            {
                float k = Mathf.Clamp01(3f * dt);
                var flat = new Vector2(_velocity.x, _velocity.z);
                var steered = Vector2.Lerp(flat, new Vector2(wish.x, wish.z), k);
                if (steered.magnitude < flat.magnitude) steered = steered.normalized * flat.magnitude;
                _velocity.x = steered.x;
                _velocity.z = steered.y;
            }
            _velocity.y -= gravity * dt;
            if (grounded && _velocity.y < -1f) _velocity.y = -1f;
            if (grounded && Captured && Key(KeyCode.Space)) _velocity.y = jumpSpeed;
            CollisionFlags flags = _body.Move(_velocity * dt);
            if ((flags & CollisionFlags.Above) != 0 && _velocity.y > 0f) _velocity.y = 0f;
        }

        static bool Key(KeyCode k) { return Input.GetKey(k); }

        void Launch()
        {
            if (_history.Count == 0) return;
            Vector3 avg = Vector3.zero;
            foreach (var v in _history) avg += v;
            avg /= _history.Count;
            _history.Clear();
            _velocity = avg.magnitude < minLaunchSpeed ? Vector3.zero : Vector3.ClampMagnitude(avg * jumpMultiplier, maxJumpSpeed);
        }

        Vector3 HandTarget(int i, float dt)
        {
            var h = _hands[i];
            float side = i == 0 ? -1f : 1f;
            Vector3 want;
            if (h.held) want = new Vector3(side * 0.12f, -0.04f, armReach);
            else
            {
                float swing = Mathf.Clamp01(new Vector2(_velocity.x, _velocity.z).magnitude / runSpeed);
                float phase = _walkPhase + (i == 1 ? Mathf.PI : 0f);
                want = new Vector3(side * 0.24f, -0.32f + Mathf.Sin(phase) * 0.05f * swing, 0.32f - Mathf.Cos(phase) * 0.14f * swing);
            }
            if (!h.initialised) h.offset = want;
            if (!(h.held && h.touching)) h.offset = Vector3.MoveTowards(h.offset, want, handSpeed * dt);
            return _camera.transform.TransformPoint(h.offset);
        }

        void Click(int i)
        {
            if (Shop.I != null)
            {
                int b = Shop.I.RayButton(_camera.transform.position, _camera.transform.forward, clickReach);
                if (b >= 0) { Shop.I.PressIndex(b, i); return; }
            }
            var computer = Computer.I;
            if (computer == null) return;
            int key = computer.RayKey(_camera.transform.position, _camera.transform.forward, clickReach);
            if (key >= 0) computer.PressIndex(key, i);
        }

        // --- Ragdoll (F) and getting punched ----------------------------------------------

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
                foreach (var h in _hands) { h.touching = false; h.held = false; }
            }
        }

        public override void ApplyHit(Vector3 v)
        {
            foreach (var h in _hands) h.touching = false;
            _noGrip = 0.25f;
            _history.Clear();
            _wasTouching = false;
            Vector3 kick = Vector3.ClampMagnitude(_bodyVelocity, 3f) + v * (_rag.active ? 1.3f : 1f);
            if (_rag.active) _rag.velocity = kick;
            else _velocity = kick;
            _hands[0].audio.PlayOneShot(_punchSound, 1f);
        }

        void OnControllerColliderHit(ControllerColliderHit hit) { _rag.OnHit(hit.normal); }

        // --- Hand collision helpers (same as VR) ------------------------------------------

        bool Sweep(Vector3 from, Vector3 motion, out Vector3 contact)
        {
            contact = from;
            float len = motion.magnitude;
            if (len < 0.00001f) return false;
            Vector3 dir = motion / len;
            RaycastHit hit;
            if (Physics.SphereCast(from, handRadius, dir, out hit, len, GorillaPlayer.WorldMask, QueryTriggerInteraction.Ignore))
            {
                contact = from + dir * Mathf.Max(hit.distance - 0.003f, 0f);
                return true;
            }
            return false;
        }

        bool Overlaps(Vector3 p)
        {
            return Physics.CheckSphere(p, handRadius, GorillaPlayer.WorldMask, QueryTriggerInteraction.Ignore);
        }

        void PlaceHand(Hand h, Vector3 target)
        {
            Vector3 eye = _camera.transform.position;
            Vector3 contact;
            bool hit = Sweep(eye, target - eye, out contact);
            if (!hit && Overlaps(target)) { hit = true; contact = eye; }
            h.pos = hit ? contact : target;
            h.touching = false;
        }

        // --- HUD -------------------------------------------------------------------------

        void OnGUI()
        {
            if (_helpStyle == null)
            {
                _helpStyle = new GUIStyle { font = Art.Font, fontSize = 16, richText = false };
                _helpStyle.normal.textColor = Color.white;
                _crossStyle = new GUIStyle { font = Art.Font, fontSize = 28, alignment = TextAnchor.MiddleCenter };
                _crossStyle.normal.textColor = new Color(1f, 1f, 1f, 0.85f);
            }
            float scale = Mathf.Max(Screen.height / 1080f, 0.75f);
            _helpStyle.fontSize = Mathf.RoundToInt(16 * scale);
            _crossStyle.fontSize = Mathf.RoundToInt(28 * scale);
            var c = new Rect(Screen.width * 0.5f - 30, Screen.height * 0.5f - 30, 60, 60);
            Shadowed(c, "+", _crossStyle);
            if (_help)
            {
                string text = "WASD move   Space jump   Shift run   Mouse look\n" +
                    "Hold left / right mouse: reach out with that hand. Grab the ground or a wall\n" +
                    "and move the mouse to swing yourself, let go to fly (like VR). Swing a hand into someone to punch\n" +
                    "F ragdoll on/off   M mute / unmute mic\n" +
                    "Click the computer's keys to type a room code, then JOIN. Click BUY at the ruby shop\n" +
                    "Esc frees the mouse   F1 hides this";
                Shadowed(new Rect(16 * scale, 16 * scale, Screen.width, Screen.height), text, _helpStyle);
            }
        }

        static void Shadowed(Rect r, string text, GUIStyle style)
        {
            Color keep = style.normal.textColor;
            style.normal.textColor = new Color(0f, 0f, 0f, 0.85f);
            for (int dx = -2; dx <= 2; dx += 2)
                for (int dy = -2; dy <= 2; dy += 2)
                    if (dx != 0 || dy != 0) GUI.Label(new Rect(r.x + dx, r.y + dy, r.width, r.height), text, style);
            style.normal.textColor = keep;
            GUI.Label(r, text, style);
        }
    }
}
