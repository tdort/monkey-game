extends CharacterBody3D
## PC (keyboard + mouse) gorilla, so people without a headset can play with
## VR players. Same size as a VR gorilla, same server, same rooms.
##
##   WASD / arrows   move          Space   jump        Shift   run
##   Mouse           look          Click   press a computer key
##   Esc             free the mouse (click to grab it again)

@export var eye_height := 0.6        ## Same as a VR gorilla's default eye height.
@export var walk_speed := 4.0
@export var run_speed := 7.0
@export var jump_speed := 5.5
@export var gravity := 9.8
@export var mouse_sensitivity := 0.0025
@export var reach := 3.0             ## How far away you can click computer keys (m).
@export var respawn_height := -25.0

@onready var camera: Camera3D = $Camera3D

var _hands: Array[Hand] = []
var _pitch := 0.0
var _spawn: Transform3D
var _walk_phase := 0.0
var _reach_target := [Vector3.ZERO, Vector3.ZERO]
var _reach_time := [0.0, 0.0]
var _next_hand := 1
var _help: Label


class Hand:
	var visual: Node3D
	var pos := Vector3.ZERO
	var controller = null  # no controller on PC; kept so shared code can check it
	var touching := false


func _ready() -> void:
	_spawn = global_transform
	camera.position = Vector3(0, eye_height, 0)
	camera.current = true
	for left in [true, false]:
		var h := Hand.new()
		h.visual = _make_hand_visual(left)
		_hands.append(h)
	_build_hud()
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		rotate_y(-event.relative.x * mouse_sensitivity)
		_pitch = clampf(_pitch - event.relative.y * mouse_sensitivity, deg_to_rad(-85), deg_to_rad(85))
		camera.rotation.x = _pitch
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		else:
			_click()
	elif event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif event is InputEventKey and event.pressed and event.keycode == KEY_F1:
		_help.visible = not _help.visible


func _physics_process(delta: float) -> void:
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

	var accel := 12.0 if is_on_floor() else 3.0
	velocity.x = lerpf(velocity.x, wish.x, clampf(accel * delta, 0, 1))
	velocity.z = lerpf(velocity.z, wish.z, clampf(accel * delta, 0, 1))
	velocity.y -= gravity * delta
	if is_on_floor() and Input.is_physical_key_pressed(KEY_SPACE) and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		velocity.y = jump_speed
	move_and_slide()

	if global_position.y < respawn_height:
		global_transform = _spawn
		velocity = Vector3.ZERO


func _process(delta: float) -> void:
	# Arms swing like a gorilla knuckle-walking; a click reaches out.
	var flat_speed := Vector2(velocity.x, velocity.z).length()
	_walk_phase += delta * (2.0 + flat_speed * 2.2)
	var swing := clampf(flat_speed / run_speed, 0.0, 1.0)
	for i in 2:
		var side := -1.0 if i == 0 else 1.0
		var phase := _walk_phase + (PI if i == 1 else 0.0)
		var rest := Vector3(side * 0.24, -0.32 + sin(phase) * 0.05 * swing, -0.32 + cos(phase) * 0.14 * swing)
		var world_rest := camera.global_transform * rest
		var p := world_rest
		if _reach_time[i] > 0.0:
			_reach_time[i] -= delta
			var k := sin(clampf(_reach_time[i] / 0.25, 0.0, 1.0) * PI)
			p = world_rest.lerp(_reach_target[i], k)
		_hands[i].pos = p
		_hands[i].visual.global_transform = Transform3D(camera.global_basis, p)


func _click() -> void:
	var computer := get_node_or_null("../Computer")
	if computer == null:
		return
	var from := camera.global_position
	var dir := -camera.global_basis.z
	var hit: Dictionary = computer.ray_key(from, dir, reach)
	if hit.is_empty():
		return
	# Alternate hands, like tapping with left then right.
	var i := _next_hand
	_next_hand = 1 - _next_hand
	_reach_target[i] = hit.point
	_reach_time[i] = 0.25
	computer.press_index(hit.index, _hands[i])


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
	_help.text = "WASD move   Space jump   Shift run   Mouse look\nClick the computer's keys to type a room code, then JOIN\nEsc frees the mouse   F1 hides this"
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
