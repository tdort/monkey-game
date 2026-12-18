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
@export var max_arm_length := 1.5        ## Hands further than this from the head snap back.
@export var gorilla_head_height := 0.6   ## Your in-game eye height (m). Lower = ground is closer to your hands.
@export var jump_multiplier := 1.2       ## Extra boost when you let go.
@export var max_jump_speed := 7.5        ## Speed cap for a launch (m/s).
@export var min_launch_speed := 0.4      ## Slower than this on release and you just drop.
@export var gravity := 9.8
@export var ground_friction := 10.0
@export var snap_turn_degrees := 45.0
@export var respawn_height := -25.0

const VELOCITY_HISTORY := 5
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


class Hand:
	var controller: XRController3D
	var visual: Node3D
	var audio: AudioStreamPlayer3D
	var pos := Vector3.ZERO      # where the hand really is (world space)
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

	for ctrl_name in ["LeftController", "RightController"]:
		var hand := Hand.new()
		hand.controller = origin.get_node(ctrl_name)
		hand.controller.button_pressed.connect(_on_button_pressed)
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

	var push := Vector3.ZERO
	var touch_count := 0

	for hand in _hands:
		_resolve_pose(hand)
		var target := _hand_target(hand)
		if not hand.initialised:
			hand.pos = target
			hand.initialised = true

		# Overstretched (e.g. tracking glitch, or arm went through a thin wall): reset.
		if hand.pos.distance_to(camera.global_position) > max_arm_length:
			hand.pos = target
			hand.touching = false

		var motion := target - hand.pos
		if hand.touching and motion.length() < 0.0005:
			# Hand is resting on the surface: stay stuck.
			push += hand.pos - target
			touch_count += 1
			continue

		var contact = _sweep(hand.pos, motion)
		if contact == null and _overlaps(target):
			# Sweeps can miss when starting right against a surface; if the
			# target is inside something, the hand stays where it was.
			contact = hand.pos
		if contact == null:
			hand.pos = target
			hand.touching = false
		else:
			if not hand.touching:
				_on_hand_hit(hand, motion.length() / delta)
			hand.pos = contact
			hand.touching = true
			push += hand.pos - target
			touch_count += 1

	if touch_count > 0:
		# Arms are holding the body: move it so the hands stay where they are.
		var before := global_position
		floor_snap_length = 0.0
		velocity = (push / touch_count) / delta
		move_and_slide()
		var moved := (global_position - before) / delta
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

	if global_position.y < respawn_height:
		_respawn()


func _process(_delta: float) -> void:
	# Visual hands are drawn where the physics hand is, not where the controller is,
	# so they stay on the surface when you push.
	for hand in _hands:
		var t := hand.controller.global_transform
		hand.visual.global_transform = Transform3D(t.basis, hand.pos)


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


func _make_tap_sound() -> AudioStreamWAV:
	# A short, soft "thump" made in code so the project needs no audio files.
	var rate := 22050
	var length := int(rate * 0.09)
	var data := PackedByteArray()
	data.resize(length * 2)
	for i in length:
		var t := float(i) / rate
		var env := exp(-t * 55.0)
		var s := (sin(TAU * 140.0 * t) * 0.7 + sin(TAU * 310.0 * t) * 0.2 + randf_range(-0.25, 0.25) * exp(-t * 200.0)) * env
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


func _on_button_pressed(button: String) -> void:
	if button == "by_button":
		_calibrate_height()


# --- Height adjust (left thumbstick up/down) ------------------------------

func _height_stick() -> void:
	var stick := _hands[0].controller.get_vector2("primary")
	if absf(stick.y) < 0.3:
		_height_stick_ready = true
		return
	if not _height_stick_ready or absf(stick.y) < 0.75:
		return
	_height_stick_ready = false
	var step := 0.05 * signf(stick.y)
	gorilla_head_height = clampf(gorilla_head_height + step, 0.3, 1.8)
	origin.position.y += step
	_save_settings()
	print("Gorilla height now %.2f m" % gorilla_head_height)


func _load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) == OK:
		gorilla_head_height = cfg.get_value("player", "gorilla_head_height", gorilla_head_height)


func _save_settings() -> void:
	var cfg := ConfigFile.new()
	cfg.load(SETTINGS_PATH)
	cfg.set_value("player", "gorilla_head_height", gorilla_head_height)
	cfg.save(SETTINGS_PATH)
