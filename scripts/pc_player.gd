extends CharacterBody3D
## PC (keyboard + mouse) gorilla, so people without a headset can play with
## VR players. Same size as a VR gorilla, same server, same rooms.
##
##   WASD / arrows   move          Space   jump        Shift   run
##   Mouse           look          Esc     free the mouse
##   Hold left / right mouse button: reach out with that hand where you aim.
##   Hands are solid: grab the ground or a wall and move the mouse to drag
##   yourself along, then let go to launch, just like VR arm movement.
##   Clicking the computer's keys types on it.

@export var eye_height := 0.6        ## Same as a VR gorilla's default eye height.
@export var walk_speed := 4.0
@export var run_speed := 7.0
@export var jump_speed := 5.5
@export var gravity := 9.8
@export var mouse_sensitivity := 0.0025
@export var click_reach := 3.0       ## How far away you can click computer keys (m).
@export var arm_reach := 1.0         ## How far in front of your eyes a held-out hand goes (m).
@export var hand_radius := 0.07
@export var max_push_speed := 12.0   ## Fastest your hands can move the body (m/s).
@export var jump_multiplier := 1.3   ## Boost when you let go mid-swing, same as VR.
@export var max_jump_speed := 8.5
@export var min_launch_speed := 0.5
@export var hand_speed := 4.0        ## How fast a hand reaches out or pulls back (m/s), so it moves like a real arm.
@export var respawn_height := -25.0

const WORLD_MASK := 1
const VELOCITY_HISTORY := 4
const Ragdoll := preload("res://scripts/ragdoll.gd")
const Puncher := preload("res://scripts/puncher.gd")

@onready var camera: Camera3D = $Camera3D

var _hands: Array[Hand] = []
var _pitch := 0.0
var _spawn: Transform3D
var _walk_phase := 0.0
var _help: Label
var _sphere := SphereShape3D.new()
var _query := PhysicsShapeQueryParameters3D.new()
var _velocity_history: Array[Vector3] = []
var _was_touching := false
var _rag := Ragdoll.new()
var _puncher := Puncher.new()
var _no_grip := 0.0
var _last_body_pos := Vector3.ZERO
var _body_velocity := Vector3.ZERO
@onready var network: Node = get_node_or_null("../Network")
@onready var remote: Node = get_node_or_null("../RemotePlayers")


class Hand:
	var visual: Node3D
	var pos := Vector3.ZERO
	var controller = null  # no controller on PC; kept so shared code can check it
	var touching := false
	var held := false      # mouse button down
	var initialised := false
	var offset := Vector3.ZERO  # where the hand is heading, in camera space (eased)
	var local := Vector3.ZERO   # a free hand's position relative to the body


func _ready() -> void:
	_spawn = global_transform
	camera.position = Vector3(0, eye_height, 0)
	camera.current = true
	_sphere.radius = hand_radius
	_query.shape = _sphere
	_query.collision_mask = WORLD_MASK
	_query.exclude = [get_rid()]
	_query.margin = 0.0
	for left in [true, false]:
		var h := Hand.new()
		h.visual = _make_hand_visual(left)
		_hands.append(h)
	_build_hud()
	_last_body_pos = global_position
	if network:
		network.hit_received.connect(_on_hit)
		network.settings_changed.connect(_on_settings_changed)
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		rotate_y(-event.relative.x * mouse_sensitivity)
		_pitch = clampf(_pitch - event.relative.y * mouse_sensitivity, deg_to_rad(-89), deg_to_rad(89))
		camera.rotation.x = _pitch
	elif event is InputEventMouseButton and (event.button_index == MOUSE_BUTTON_LEFT or event.button_index == MOUSE_BUTTON_RIGHT):
		if event.pressed and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
			return
		var i := 0 if event.button_index == MOUSE_BUTTON_LEFT else 1
		_hands[i].held = event.pressed and not _rag.active
		if event.pressed:
			_click(i)
	elif event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		for h in _hands:
			h.held = false
	elif event is InputEventKey and event.pressed and event.keycode == KEY_F1:
		_help.visible = not _help.visible
	elif event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_F:
		toggle_ragdoll()
	elif event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_M and network:
		network.set_mic_enabled(not network.mic_enabled)


func _physics_process(delta: float) -> void:
	_no_grip = maxf(_no_grip - delta, 0.0)
	if _rag.active:
		_rag.step_body(self, delta, gravity)
		var limp := _rag.step_hands(camera.global_position, delta, gravity)
		for i in 2:
			_hands[i].pos = limp[i]
			_hands[i].touching = false
			_hands[i].initialised = false
		_after_move(delta)
		return

	# --- Hands: solid spheres, held-out hands can grab and drag the body ---
	var push := Vector3.ZERO
	var touch_count := 0
	var max_step := max_push_speed * delta
	for i in 2:
		var h := _hands[i]
		var target := _hand_target(i, delta)
		# A free hand travels with the body, so flying doesn't drag it through the world.
		if h.initialised and not h.touching:
			h.pos = global_transform * h.local
		if not h.initialised:
			_place_hand(h, target)
			h.initialised = true
			continue
		# Lost hand (inside something, or far away after a respawn): put it back.
		if h.pos.distance_to(camera.global_position) > arm_reach + 0.6 or _overlaps(h.pos):
			_place_hand(h, target)
		var motion := target - h.pos
		var contact = null
		if h.touching and motion.length() < 0.02:
			contact = h.pos  # gripping: small jitters don't let go
		else:
			contact = _sweep(h.pos, motion)
			if contact == null and _overlaps(target):
				contact = h.pos
		if contact == null or _no_grip > 0.0:
			h.pos = target if contact == null else h.pos
			h.touching = false
			continue
		var first_touch := not h.touching
		h.pos = contact
		# Only a held-out hand grips; a resting hand just can't pass through things.
		h.touching = h.held
		if h.held:
			touch_count += 1
			if not first_touch:  # the first frame only grips, so reaching out never shoves you
				push += (h.pos - target).limit_length(max_step)

	var xf_before := global_transform
	if touch_count > 0:
		# Holding on: the hands move the body, gravity is off, like VR.
		var before := global_position
		velocity = (push / touch_count) / delta
		move_and_slide()
		var moved := ((global_position - before) / delta).limit_length(max_push_speed)
		_velocity_history.append(moved)
		if _velocity_history.size() > VELOCITY_HISTORY:
			_velocity_history.pop_front()
		velocity = Vector3.ZERO
	else:
		if _was_touching:
			_launch()
		_walk(delta)
	_was_touching = touch_count > 0
	_carry_free_hands(xf_before)
	_after_move(delta)


func _after_move(delta: float) -> void:
	_body_velocity = (global_position - _last_body_pos) / maxf(delta, 0.0001)
	_last_body_pos = global_position
	for h in _hands:
		if not h.touching:
			h.local = global_transform.affine_inverse() * h.pos
	if not _rag.active:
		_puncher.update([_hands[0].pos, _hands[1].pos], _body_velocity, delta, remote, network)
	if global_position.y < respawn_height:
		_rag.stop()
		global_transform = _spawn
		velocity = Vector3.ZERO
		for h in _hands:
			h.initialised = false


# --- Ragdoll (F) ----------------------------------------------------------------

func toggle_ragdoll() -> void:
	if _rag.active:
		_rag.stop()
		velocity = Vector3.ZERO
		camera.rotation.z = 0.0
		for h in _hands:
			h.initialised = false
			h.touching = false
		_puncher.reset()
	elif network == null or network.ragdoll_enabled:
		velocity = _body_velocity
		_rag.start(self, camera.global_position, [_hands[0].pos, _hands[1].pos])
		for h in _hands:
			h.touching = false
			h.held = false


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


func _on_hit(_from: int, v: Vector3) -> void:
	for h in _hands:
		h.touching = false
	_no_grip = 0.25
	_velocity_history.clear()
	_was_touching = false
	velocity = _body_velocity.limit_length(3.0) + v * (1.3 if _rag.active else 1.0)


func _walk(delta: float) -> void:
	var input := Vector2.ZERO
	if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		input = Vector2(
			float(Input.is_physical_key_pressed(KEY_D) or Input.is_physical_key_pressed(KEY_RIGHT))
				- float(Input.is_physical_key_pressed(KEY_A) or Input.is_physical_key_pressed(KEY_LEFT)),
			float(Input.is_physical_key_pressed(KEY_S) or Input.is_physical_key_pressed(KEY_DOWN))
				- float(Input.is_physical_key_pressed(KEY_W) or Input.is_physical_key_pressed(KEY_UP)))
	input = input.limit_length(1.0)
	var speed := run_speed if Input.is_physical_key_pressed(KEY_SHIFT) else walk_speed
	var wish := global_basis * Vector3(input.x, 0, input.y) * speed

	if is_on_floor():
		var k := clampf(12.0 * delta, 0, 1)
		velocity.x = lerpf(velocity.x, wish.x, k)
		velocity.z = lerpf(velocity.z, wish.z, k)
	elif input != Vector2.ZERO:
		# A little air control, without eating the speed of a swing.
		var k := clampf(3.0 * delta, 0, 1)
		var flat := Vector2(velocity.x, velocity.z)
		var steered := flat.lerp(Vector2(wish.x, wish.z), k)
		if steered.length() < flat.length():
			steered = steered.normalized() * flat.length()
		velocity.x = steered.x
		velocity.z = steered.y
	velocity.y -= gravity * delta
	if is_on_floor() and Input.is_physical_key_pressed(KEY_SPACE) and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		velocity.y = jump_speed
	move_and_slide()


func _launch() -> void:
	if _velocity_history.is_empty():
		return
	var avg := Vector3.ZERO
	for v in _velocity_history:
		avg += v
	avg /= _velocity_history.size()
	_velocity_history.clear()
	velocity = Vector3.ZERO if avg.length() < min_launch_speed else (avg * jump_multiplier).limit_length(max_jump_speed)


func _hand_target(i: int, delta: float) -> Vector3:
	var h := _hands[i]
	var side := -1.0 if i == 0 else 1.0
	var want: Vector3
	if h.held:
		# Out where you aim, a little to that hand's side of the crosshair.
		want = Vector3(side * 0.12, -0.04, -arm_reach)
	else:
		# Resting: arms swing like a gorilla knuckle-walking.
		var swing := clampf(Vector2(velocity.x, velocity.z).length() / run_speed, 0.0, 1.0)
		var phase := _walk_phase + (PI if i == 1 else 0.0)
		want = Vector3(side * 0.24, -0.32 + sin(phase) * 0.05 * swing, -0.32 + cos(phase) * 0.14 * swing)
	if not h.initialised:
		h.offset = want
	# Ease the hand towards where it wants to be instead of teleporting it.
	# A hand that is gripping stays at its length: only your aim moves it.
	if not (h.held and h.touching):
		h.offset = h.offset.move_toward(want, hand_speed * delta)
	return camera.global_transform * h.offset


func _process(delta: float) -> void:
	_walk_phase += delta * (2.0 + Vector2(velocity.x, velocity.z).length() * 2.2)
	if _rag.active:
		var up := _rag.tilt.y
		camera.rotation.z = lerpf(camera.rotation.z, clampf(-up.x * 1.2, -0.9, 0.9), clampf(5.0 * delta, 0, 1))
	for h in _hands:
		h.visual.global_transform = Transform3D(camera.global_basis, h.pos)


func _click(i: int) -> void:
	var shop := get_node_or_null("../Shop")
	if shop:
		var b: int = shop.ray_button(camera.global_position, -camera.global_basis.z, click_reach)
		if b >= 0:
			shop.press_index(b, _hands[i])
			return
	var computer := get_node_or_null("../Computer")
	if computer == null:
		return
	var hit: Dictionary = computer.ray_key(camera.global_position, -camera.global_basis.z, click_reach)
	if not hit.is_empty():
		computer.press_index(hit.index, _hands[i])


# --- Collision helpers (same as the VR hands) -------------------------------

func _sweep(from: Vector3, motion: Vector3):
	if motion.length() < 0.00001:
		return null
	_query.transform = Transform3D(Basis.IDENTITY, from)
	_query.motion = motion
	var result := get_world_3d().direct_space_state.cast_motion(_query)
	if result.is_empty() or result[0] >= 1.0:
		return null
	var safe_len := maxf(motion.length() * result[0] - 0.003, 0.0)
	return from + motion.normalized() * safe_len


func _overlaps(point: Vector3) -> bool:
	_query.transform = Transform3D(Basis.IDENTITY, point)
	_query.motion = Vector3.ZERO
	return not get_world_3d().direct_space_state.intersect_shape(_query, 1).is_empty()


## After the body moves, free hands move with it (their targets were worked out
## before the move, so otherwise they trail behind at speed). Swept, so they
## still stop at walls.
func _carry_free_hands(before: Transform3D) -> void:
	for h in _hands:
		if h.touching or not h.initialised:
			continue
		var want := global_transform * (before.affine_inverse() * h.pos)
		var contact = _sweep(h.pos, want - h.pos)
		h.pos = want if contact == null else contact


func _place_hand(h: Hand, target: Vector3) -> void:
	var eye := camera.global_position
	var contact = _sweep(eye, target - eye)
	if contact == null and _overlaps(target):
		contact = eye
	h.pos = target if contact == null else contact
	h.touching = false


func _build_hud() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	var cross := Label.new()
	cross.text = "+"
	cross.add_theme_font_size_override("font_size", 28)
	cross.add_theme_color_override("font_color", Color(1, 1, 1, 0.85))
	cross.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
	cross.add_theme_constant_override("outline_size", 4)
	cross.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	cross.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	cross.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	layer.add_child(cross)
	_help = Label.new()
	_help.text = "WASD move   Space jump   Shift run   Mouse look\nHold left / right mouse: reach out with that hand. Grab the ground or a wall\nand move the mouse to swing yourself, let go to fly (like VR). Swing a hand into someone to punch\nF ragdoll on/off   M mute / unmute mic\nClick the computer's keys to type a room code, then JOIN. Click BUY at the ruby shop\nEsc frees the mouse   F1 hides this"
	_help.add_theme_font_size_override("font_size", 16)
	_help.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
	_help.add_theme_constant_override("outline_size", 5)
	_help.position = Vector2(16, 16)
	layer.add_child(_help)


func _make_hand_visual(left: bool) -> Node3D:
	var root := Node3D.new()
	root.top_level = true
	add_child(root)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.25, 0.2, 0.18)
	mat.roughness = 0.9
	var fist := MeshInstance3D.new()
	var fist_mesh := SphereMesh.new()
	fist_mesh.radius = 0.07
	fist_mesh.height = 0.14
	fist_mesh.radial_segments = 16
	fist_mesh.rings = 8
	fist_mesh.material = mat
	fist.mesh = fist_mesh
	fist.scale = Vector3(1.0, 0.85, 1.15)
	root.add_child(fist)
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
