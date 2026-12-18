extends Node3D
## Starts OpenXR, matches the physics rate to the headset's refresh rate
## and sets up lighting. The map itself is built by level.gd.

var xr_interface: OpenXRInterface


func _ready() -> void:
	_setup_environment()

	xr_interface = XRServer.find_interface("OpenXR") as OpenXRInterface
	if xr_interface and xr_interface.is_initialized():
		print("OpenXR initialised")
		# The headset handles vsync itself; Godot must not wait on the window.
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		get_viewport().use_xr = true
		xr_interface.session_begun.connect(_on_session_begun)
	elif has_node("Player/XROrigin3D"):
		push_warning("OpenXR not available. Running without a headset (desktop preview only).")
		_add_desktop_camera()
	else:
		# PC client: the PC player has its own camera.
		Engine.physics_ticks_per_second = 60


func _on_session_begun() -> void:
	# Run physics once per displayed frame so hands feel tight and don't jitter.
	var rate := xr_interface.get_display_refresh_rate()
	if rate <= 0.0:
		rate = 72.0
	# Ask for 90 Hz if the headset offers it (Quest 3S does).
	var rates := xr_interface.get_available_display_refresh_rates()
	if rates.has(90.0):
		xr_interface.set_display_refresh_rate(90.0)
		rate = 90.0
	Engine.physics_ticks_per_second = int(round(rate))
	Engine.max_physics_steps_per_frame = 2
	print("Display/physics rate: ", rate)


func _setup_environment() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.55, 0.75, 0.95)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.75, 0.8, 0.9)
	env.ambient_light_energy = 0.6
	env.fog_enabled = true
	env.fog_light_color = Color(0.6, 0.75, 0.9)
	env.fog_density = 0.008
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	var world_env := WorldEnvironment.new()
	world_env.environment = env
	add_child(world_env)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-55, 35, 0)
	sun.light_energy = 1.1
	sun.light_color = Color(1.0, 0.96, 0.88)
	sun.shadow_enabled = false # keep the Quest 3S fast
	add_child(sun)


func _add_desktop_camera() -> void:
	# Lets you open the project on a PC without a headset and still see the map.
	var cam := Camera3D.new()
	cam.position = Vector3(0, 6, 14)
	cam.rotation_degrees = Vector3(-20, 0, 0)
	add_child(cam)
	cam.make_current()
