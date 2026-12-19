extends CharacterBody3D
## Gorilla-style locomotion.
##
## There is no thumbstick walking. Each hand is a small sphere that cannot pass
## through the world. When a hand is pressed into a surface it sticks there, and
## the body is pushed the opposite way. Let go while swinging and you keep the
## speed you had, so you can run, jump and climb with your arms.

# --- Tuning ---------------------------------------------------------------
@export var hand_radius := 0.07          ## Size of each hand's collision sphere (m).
@export var hand_offset := Vector3(0.0, -0.01, 0.03) ## Hand position relative to the controller pose.
@export var max_arm_length := 1.1        ## Hands further than this from the head are re-placed.
@export var unstick_distance := 0.3      ## A stuck hand lets go if your real hand gets this far from it.
@export var glitch_distance := 0.3       ## A controller jumping this far in one frame is a tracking glitch and is ignored.
@export var max_push_speed := 12.0       ## Fastest your hands can move the body (m/s).
@export var gorilla_head_height := 0.6   ## Your in-game eye height (m). Lower = ground is closer to your hands.
@export var min_head_height := 0.35      ## Lowest the left thumbstick can put you.
@export var max_head_height := 1.0       ## Highest the left thumbstick can put you.
@export var jump_multiplier := 1.3       ## Extra boost when you let go.
@export var max_jump_speed := 8.5        ## Speed cap for a launch (m/s).
@export var min_launch_speed := 0.5      ## Slower than this on release and you just drop.
@export var gravity := 9.8
@export var ground_friction := 10.0
@export var snap_turn_degrees := 45.0
@export var respawn_height := -25.0

const VELOCITY_HISTORY := 4
const Ragdoll := preload("res://scripts/ragdoll.gd")
const Puncher := preload("res://scripts/puncher.gd")
const WORLD_MASK := 1

@onready var origin: XROrigin3D = $XROrigin3D
@onready var camera: XRCamera3D = $XROrigin3D/XRCamera3D
@onready var body_shape_node: CollisionShape3D = $BodyShape

var _hands: Array[Hand] = []
var _sphere := SphereShape3D.new()
var _query := PhysicsShapeQueryParameters3D.new()
var _velocity_history: Array[Vector3] = []
var _was_touching := false
var _turn_ready := true
var _height_calibrated := false
var _tracked_frames := 0
var _height_stick_ready := true
const SETTINGS_PATH := "user://settings.cfg"
var _spawn: Transform3D
var _tap_sound: AudioStreamWAV
var _rag := Ragdoll.new()
var _puncher := Puncher.new()
var _no_grip := 0.0                 # after being punched, hands can't grab for a moment
var _last_body_pos := Vector3.ZERO
var _body_velocity := Vector3.ZERO  # how fast the body actually moved last frame
var _vignette: ShaderMaterial
var _vignette_amount := 0.0
var _punch_sound: AudioStreamWAV
@onready var network: Node = get_node_or_null("../Network")
@onready var remote: Node = get_node_or_null("../RemotePlayers")


class Hand:
	var controller: XRController3D
	var visual: Node3D
	var audio: AudioStreamPlayer3D
	var pos := Vector3.ZERO          # where the hand really is (world space)
	var local := Vector3.ZERO        # a free hand's position relative to the body
	var last_target := Vector3.ZERO  # controller position last frame, in body space
	var touching := false
	var initialised := false
	var pose_resolved := false


func _ready() -> void:
	_spawn = global_transform
	_load_settings()
	_sphere.radius = hand_radius
	_query.shape = _sphere
	_query.collision_mask = WORLD_MASK
	_query.exclude = [get_rid()]
	_query.margin = 0.0

	floor_snap_length = 0.05
	floor_max_angle = deg_to_rad(50)
	_tap_sound = _make_tap_sound()

	_punch_sound = _make_tap_sound(70.0)
	_build_vignette()
	_last_body_pos = global_position
	_puncher.punched.connect(_on_punched)
	if network:
		network.hit_received.connect(_on_hit)
		network.settings_changed.connect(_on_settings_changed)

	for ctrl_name in ["LeftController", "RightController"]:
		var hand := Hand.new()
		hand.controller = origin.get_node(ctrl_name)
		hand.controller.button_pressed.connect(_on_button_pressed.bind(ctrl_name == "LeftController"))
		hand.visual = _make_hand_visual(ctrl_name == "LeftController")
		hand.audio = AudioStreamPlayer3D.new()
		hand.audio.stream = _tap_sound
		hand.audio.unit_size = 3.0
		hand.audio.max_polyphony = 3
		hand.visual.add_child(hand.audio)
		_hands.append(hand)


func _physics_process(delta: float) -> void:
	if not _height_calibrated:
		_try_calibrate_height()
	_update_body_shape()
	_snap_turn()
	_height_stick()

	_no_grip = maxf(_no_grip - delta, 0.0)

	if _rag.active:
		for hand in _hands:
			_resolve_pose(hand)
		_rag.step_body(self, delta, gravity)
		var limp := _rag.step_hands(camera.global_position, delta, gravity)
		for i in 2:
			_hands[i].pos = limp[i]
			_hands[i].touching = false
			_hands[i].initialised = false
		_after_move(delta)
		return

	var push := Vector3.ZERO
	var touch_count := 0
	var max_step := max_push_speed * delta
	var new_contact := false

	for hand in _hands:
		_resolve_pose(hand)
		var target := _hand_target(hand)
		var local_target := global_transform.affine_inverse() * target

		# A free hand travels with the body. Only your arm's own movement is
		# swept through the world, so flying fast doesn't drag your hands into
		# the ground behind you (that used to grab and stop you).
		if hand.initialised and not hand.touching:
			hand.pos = global_transform * hand.local

		if not hand.initialised:
			_place_hand(hand, target)
			hand.last_target = local_target
			hand.initialised = true
			continue

		# Tracking glitch: the controller teleported. Ignore it for this frame
		# instead of letting it yank the body.
		var jump := local_target.distance_to(hand.last_target)
		hand.last_target = local_target
		if jump > glitch_distance:
			_place_hand(hand, target)
			continue

		# Hand got lost (stretched too far, or ended up inside something): put
		# it back on the line from your head to your controller.
		if hand.pos.distance_to(camera.global_position) > max_arm_length or _overlaps(hand.pos):
			_place_hand(hand, target)

		# Pulled well away from where it is stuck: let go.
		if hand.touching and hand.pos.distance_to(target) > unstick_distance:
			_place_hand(hand, target)
			continue

		var motion := target - hand.pos
		var contact = null
		if hand.touching and motion.length() < 0.0005:
			contact = hand.pos # resting on the surface
		else:
			contact = _sweep(hand.pos, motion)
			if contact == null and _overlaps(target):
				# The sweep started flush against a surface and missed it.
				# The hand stays put (it was checked to be outside above).
				contact = hand.pos

		if contact == null or _no_grip > 0.0:
			hand.pos = target if contact == null else hand.pos
			hand.touching = false
			continue

		if not hand.touching:
			_on_hand_hit(hand, motion.length() / delta)
			new_contact = true
		hand.pos = contact
		hand.touching = true
		push += (hand.pos - target).limit_length(max_step)
		touch_count += 1

	var xf_before := global_transform
	if touch_count > 0:
		# Arms are holding the body: move it so the hands stay where they are.
		var before := global_position
		floor_snap_length = 0.0
		velocity = (push / touch_count) / delta
		move_and_slide()
		if new_contact:
			# A hand just landed. This frame's push only lifts the hand back out of
			# the surface you fell onto. Counting it as arm movement made landing on
			# your hands bounce you back up, so it's left out and you just stop.
			_velocity_history.clear()
		else:
			var moved := ((global_position - before) / delta).limit_length(max_push_speed)
			_velocity_history.append(moved)
			if _velocity_history.size() > VELOCITY_HISTORY:
				_velocity_history.pop_front()
		velocity = Vector3.ZERO
	else:
		if _was_touching:
			_launch()
		velocity.y -= gravity * delta
		if is_on_floor():
			var drag := clampf(ground_friction * delta, 0.0, 1.0)
			velocity.x = lerpf(velocity.x, 0.0, drag)
			velocity.z = lerpf(velocity.z, 0.0, drag)
			floor_snap_length = 0.05
		move_and_slide()

	_was_touching = touch_count > 0
	_carry_free_hands(xf_before)
	_after_move(delta)


func _after_move(delta: float) -> void:
	_body_velocity = (global_position - _last_body_pos) / maxf(delta, 0.0001)
	_last_body_pos = global_position
	for hand in _hands:
		if not hand.touching:
			hand.local = global_transform.affine_inverse() * hand.pos
	if not _rag.active:
		_puncher.update([_hands[0].pos, _hands[1].pos], _body_velocity, delta, remote, network)
	if global_position.y < respawn_height:
		_respawn()


## After the body moves, free hands move with it. Their targets were worked out
## before the move, so without this they'd trail a frame behind at speed (11+ cm
## at 10 m/s) and grab things behind you. Swept, so they still stop at walls.
func _carry_free_hands(before: Transform3D) -> void:
	for hand in _hands:
		if hand.touching or not hand.initialised:
			continue
		var want := global_transform * (before.affine_inverse() * hand.pos)
		var contact = _sweep(hand.pos, want - hand.pos)
		hand.pos = want if contact == null else contact


func _place_hand(hand: Hand, target: Vector3) -> void:
	## Puts the hand where the controller is, unless something solid is between
	## your head and the controller; then it goes on that surface.
	var head := camera.global_position
	var contact = _sweep(head, target - head)
	if contact == null and _overlaps(target):
		contact = head
	hand.pos = target if contact == null else contact
	hand.touching = false


func _process(delta: float) -> void:
	# Visual hands are drawn where the physics hand is, not where the controller is,
	# so they stay on the surface when you push.
	for hand in _hands:
		var t := hand.controller.global_transform
		hand.visual.global_transform = Transform3D(t.basis, hand.pos)
	# Comfort: darken the edges of your view while the world moves fast around
	# you (swinging, flying, being punched, ragdoll). Less motion in your side
	# vision means much less motion sickness.
	var want := 0.0
	if network == null or network.comfort_enabled:
		want = clampf((_body_velocity.length() - 1.5) / 5.0, 0.0, 1.0) * 0.85
		if _rag.active:
			want = maxf(want, 0.55)
	_vignette_amount = lerpf(_vignette_amount, want, clampf(6.0 * delta, 0.0, 1.0))
	_vignette.set_shader_parameter("amount", _vignette_amount)
	_vignette.get_meta("node").visible = _vignette_amount > 0.01


# --- Helpers --------------------------------------------------------------

func _hand_target(hand: Hand) -> Vector3:
	return hand.controller.global_transform * hand_offset


func _sweep(from: Vector3, motion: Vector3):
	## Sweeps the hand sphere. Returns the contact position, or null when free.
	if motion.length() < 0.00001:
		return null
	var space := get_world_3d().direct_space_state
	_query.transform = Transform3D(Basis.IDENTITY, from)
	_query.motion = motion
	var result := space.cast_motion(_query)
	if result.is_empty() or result[0] >= 1.0:
		return null
	# Stop a hair short of the surface so the next sweep starts outside it.
	var safe_len := maxf(motion.length() * result[0] - 0.003, 0.0)
	return from + motion.normalized() * safe_len


func _overlaps(point: Vector3) -> bool:
	var space := get_world_3d().direct_space_state
	_query.transform = Transform3D(Basis.IDENTITY, point)
	_query.motion = Vector3.ZERO
	return not space.intersect_shape(_query, 1).is_empty()


func _launch() -> void:
	if _velocity_history.is_empty():
		return
	var avg := Vector3.ZERO
	for v in _velocity_history:
		avg += v
	avg /= _velocity_history.size()
	_velocity_history.clear()
	if avg.length() < min_launch_speed:
		velocity = Vector3.ZERO
		return
	velocity = (avg * jump_multiplier).limit_length(max_jump_speed)


func _update_body_shape() -> void:
	# The body capsule follows your real head so you can lean and crouch.
	var local_head := origin.transform * camera.position # head in body space
	var capsule := body_shape_node.shape as CapsuleShape3D
	var height := clampf(local_head.y + 0.1, 0.4, 2.0)
	capsule.radius = minf(0.18, height * 0.5)
	capsule.height = height
	body_shape_node.position = Vector3(local_head.x, height * 0.5, local_head.z)


func _snap_turn() -> void:
	var right := _hands[1].controller
	var stick := right.get_vector2("primary")
	if absf(stick.x) < 0.3:
		_turn_ready = true
		return
	if not _turn_ready or absf(stick.x) < 0.75:
		return
	_turn_ready = false
	var angle := deg_to_rad(-snap_turn_degrees * signf(stick.x))
	var pivot := camera.global_position
	global_basis = Basis(Vector3.UP, angle) * global_basis
	global_position += pivot - camera.global_position
	for hand in _hands:
		hand.initialised = false
		hand.touching = false


func _resolve_pose(hand: Hand) -> void:
	# Different Godot/OpenXR versions name controller poses differently.
	# Pick the first one that actually has tracking data.
	if hand.pose_resolved:
		return
	var tracker := XRServer.get_tracker(hand.controller.tracker) as XRPositionalTracker
	if tracker == null:
		return
	for pose_name in [&"grip", &"grip_pose", &"aim", &"aim_pose", &"default"]:
		if tracker.has_pose(pose_name):
			var pose := tracker.get_pose(pose_name)
			if pose and pose.has_tracking_data:
				hand.controller.pose = pose_name
				hand.pose_resolved = true
				print(hand.controller.tracker, " uses pose ", pose_name)
				return


func _on_hand_hit(hand: Hand, speed: float) -> void:
	var strength := clampf(speed / 4.0, 0.15, 1.0)
	hand.controller.trigger_haptic_pulse(&"haptic", 0.0, strength, 0.06, 0.0)
	if speed > 0.5:
		hand.audio.volume_db = linear_to_db(strength) - 4.0
		hand.audio.pitch_scale = randf_range(0.9, 1.15)
		hand.audio.play()


func _respawn() -> void:
	_rag.stop()
	global_transform = _spawn
	velocity = Vector3.ZERO
	_velocity_history.clear()
	for hand in _hands:
		hand.initialised = false
		hand.touching = false


func _make_hand_visual(left: bool) -> Node3D:
	var root := Node3D.new()
	root.top_level = true
	add_child(root)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.25, 0.2, 0.18)
	mat.roughness = 0.9
	# Fist
	var fist := MeshInstance3D.new()
	var fist_mesh := SphereMesh.new()
	fist_mesh.radius = hand_radius
	fist_mesh.height = hand_radius * 2.0
	fist_mesh.radial_segments = 16
	fist_mesh.rings = 8
	fist_mesh.material = mat
	fist.mesh = fist_mesh
	fist.scale = Vector3(1.0, 0.85, 1.15)
	root.add_child(fist)
	# Thumb, so you can tell left from right
	var thumb := MeshInstance3D.new()
	var thumb_mesh := CapsuleMesh.new()
	thumb_mesh.radius = 0.018
	thumb_mesh.height = 0.07
	thumb_mesh.material = mat
	thumb.mesh = thumb_mesh
	thumb.position = Vector3(0.05 if left else -0.05, 0.02, -0.02)
	thumb.rotation_degrees = Vector3(70, 0, 0)
	root.add_child(thumb)
	return root


func _make_tap_sound(freq := 140.0) -> AudioStreamWAV:
	# A short, soft "thump" made in code so the project needs no audio files.
	var rate := 22050
	var length := int(rate * 0.09)
	var data := PackedByteArray()
	data.resize(length * 2)
	for i in length:
		var t := float(i) / rate
		var env := exp(-t * 55.0)
		var s := (sin(TAU * freq * t) * 0.7 + sin(TAU * freq * 2.2 * t) * 0.2 + randf_range(-0.25, 0.25) * exp(-t * 200.0)) * env
		data.encode_s16(i * 2, int(clampf(s, -1.0, 1.0) * 30000))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = rate
	wav.stereo = false
	wav.data = data
	return wav


# --- Height calibration ---------------------------------------------------
# Your real head height (and the headset's floor setting) varies, so instead of
# a fixed offset we measure where your head is and shift the world so your eyes
# sit at gorilla_head_height. Stand up straight and press B or Y to redo it.

func _try_calibrate_height() -> void:
	_tracked_frames += 1
	var head := XRServer.get_tracker(&"head") as XRPositionalTracker
	var tracked := false
	if head:
		var pose := head.get_pose(&"default")
		tracked = pose != null and pose.has_tracking_data
	# Wait about half a second for the headset to settle. If the head tracker
	# can't be read for some reason, calibrate from the camera after 2 seconds.
	if (tracked and _tracked_frames >= 40) or _tracked_frames >= 180:
		_calibrate_height()


func _calibrate_height() -> void:
	origin.position.y = gorilla_head_height - camera.position.y
	_height_calibrated = true
	for hand in _hands:
		hand.initialised = false
		hand.touching = false
	print("Height calibrated: real eye height %.2f m -> origin offset %.2f m" % [camera.position.y, origin.position.y])


func _on_button_pressed(button: String, left: bool) -> void:
	if button != "by_button":
		return
	if left:
		_calibrate_height()  # Y: stand up straight and press to reset your height
	else:
		toggle_ragdoll()     # B: go limp / get back up


# --- Ragdoll ----------------------------------------------------------------

func toggle_ragdoll() -> void:
	if _rag.active:
		_rag.stop()
		velocity = Vector3.ZERO
		for hand in _hands:
			hand.initialised = false
			hand.touching = false
		_puncher.reset()
	elif network == null or network.ragdoll_enabled:
		velocity = _body_velocity
		_rag.start(self, camera.global_position, [_hands[0].pos, _hands[1].pos])
		for hand in _hands:
			hand.touching = false


func is_ragdolled() -> bool:
	return _rag.active


func _on_settings_changed() -> void:
	if _rag.active and network and not network.ragdoll_enabled:
		toggle_ragdoll()


## What other players see as your head: tumbling while ragdolled.
func get_head_pose() -> Transform3D:
	if _rag.active:
		return _rag.head_pose(camera.global_position)
	return camera.global_transform


# --- Punching -----------------------------------------------------------------

func _on_punched(_target: int, hand_index: int, strength: float) -> void:
	var hand := _hands[hand_index]
	hand.controller.trigger_haptic_pulse(&"haptic", 0.0, clampf(strength / 6.0, 0.4, 1.0), 0.12, 0.0)
	hand.audio.stream = _punch_sound
	hand.audio.volume_db = 0.0
	hand.audio.play()
	hand.audio.finished.connect(func(): hand.audio.stream = _tap_sound, CONNECT_ONE_SHOT)


func _on_hit(_from: int, v: Vector3) -> void:
	# Someone punched you: let go of everything and fly.
	for hand in _hands:
		hand.touching = false
		hand.controller.trigger_haptic_pulse(&"haptic", 0.0, 0.8, 0.15, 0.0)
	_no_grip = 0.25
	_velocity_history.clear()
	_was_touching = false
	velocity = _body_velocity.limit_length(3.0) + v * (1.3 if _rag.active else 1.0)
	_hands[0].audio.stream = _punch_sound
	_hands[0].audio.play()
	_hands[0].audio.finished.connect(func(): _hands[0].audio.stream = _tap_sound, CONNECT_ONE_SHOT)


# --- Comfort vignette -----------------------------------------------------------

func _build_vignette() -> void:
	var shader := Shader.new()
	shader.code = """
shader_type spatial;
render_mode unshaded, blend_mix, depth_test_disabled, cull_disabled, shadows_disabled, fog_disabled;
uniform float amount = 0.0;
void fragment() {
	float r = distance(SCREEN_UV, vec2(0.5)) * 2.0;
	float edge = mix(1.4, 0.35, amount);
	ALBEDO = vec3(0.0);
	ALPHA = smoothstep(edge - 0.35, edge, r) * clamp(amount * 1.4, 0.0, 1.0);
}
"""
	_vignette = ShaderMaterial.new()
	_vignette.shader = shader
	_vignette.render_priority = 100
	var quad := MeshInstance3D.new()
	var qm := QuadMesh.new()
	qm.size = Vector2(1.0, 1.0)
	quad.mesh = qm
	quad.material_override = _vignette
	quad.position = Vector3(0, 0, -0.08)
	quad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	quad.extra_cull_margin = 10.0
	quad.visible = false
	camera.add_child(quad)
	_vignette.set_meta("node", quad)


# --- Height adjust (left thumbstick up/down) ------------------------------

func _height_stick() -> void:
	var stick := _hands[0].controller.get_vector2("primary")
	if absf(stick.y) < 0.3:
		_height_stick_ready = true
		return
	if not _height_stick_ready or absf(stick.y) < 0.75:
		return
	_height_stick_ready = false
	var new_height := clampf(gorilla_head_height + 0.05 * signf(stick.y), min_head_height, max_head_height)
	var change := new_height - gorilla_head_height
	var ctrl := _hands[0].controller
	if is_zero_approx(change):
		ctrl.trigger_haptic_pulse(&"haptic", 0.0, 0.8, 0.12, 0.0) # at the limit
		return
	gorilla_head_height = new_height
	origin.position.y += change
	ctrl.trigger_haptic_pulse(&"haptic", 0.0, 0.25, 0.03, 0.0)
	_save_settings()
	print("Gorilla height now %.2f m" % gorilla_head_height)


func _load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) == OK:
		gorilla_head_height = cfg.get_value("player", "gorilla_head_height", gorilla_head_height)
	gorilla_head_height = clampf(gorilla_head_height, min_head_height, max_head_height)


func _save_settings() -> void:
	var cfg := ConfigFile.new()
	cfg.load(SETTINGS_PATH)
	cfg.set_value("player", "gorilla_head_height", gorilla_head_height)
	cfg.save(SETTINGS_PATH)
