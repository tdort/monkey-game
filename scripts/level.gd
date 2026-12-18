extends Node3D
## Builds the map out of simple shapes with generated textures (no model or
## image files to manage). Three areas joined by tunnels:
##
##   Forest  (spawn, computer)  centre (0, 0, 0)
##   Canyon  (mesas, arches)    centre (0, 0, -140)   tunnel to the north
##   Caves   (boulders, roof)   centre (140, 0, 0)    tunnel to the east
##
## Everything solid is on collision layer 1 ("world"), so it works with the
## arm movement automatically. Things far away are hidden (visibility range)
## to keep the Quest fast.

@export var map_seed := 1337

const ZONE_RADIUS := 40.0
const TUNNEL_WIDTH := 5.0
const TUNNEL_HEIGHT := 4.5
const FAR := 85.0  # props further than this aren't drawn

var _rng := RandomNumberGenerator.new()
var _mats := {}
var _zone_center := Vector3.ZERO


func _ready() -> void:
	_rng.seed = map_seed
	_make_materials()
	_build_forest(Vector3.ZERO)
	_build_canyon(Vector3(0, 0, -140))
	_build_caves(Vector3(140, 0, 0))
	_tunnel(Vector3(0, 0, -ZONE_RADIUS + 2), Vector3(0, 0, -140 + ZONE_RADIUS - 2), "CANYON", "FOREST")
	_tunnel(Vector3(ZONE_RADIUS - 2, 0, 0), Vector3(140 - ZONE_RADIUS + 2, 0, 0), "CAVES", "FOREST")


# --- Areas ------------------------------------------------------------------

func _build_forest(c: Vector3) -> void:
	_zone_center = c
	_box(c + Vector3(0, -0.5, 0), Vector3(96, 1.0, 96), "grass", true, false)
	_box(c + Vector3(0, 0.01, 0), Vector3(8, 0.02, 8), "dirt", false)
	_cylinder(c + Vector3(0, 0.45, -4.0), 1.1, 0.9, "wood")
	_ring_wall(c, "cliff", [Vector3.FORWARD, Vector3.RIGHT])
	for i in 14:
		_tree(_spot(c, 7.0, ZONE_RADIUS - 6.0), _rng.randf_range(7.0, 13.0))
	for i in 20:
		_tree(_spot(c, 5.0, ZONE_RADIUS - 4.0), _rng.randf_range(3.5, 6.0))
	for i in 16:
		var s := _rng.randf_range(0.8, 2.6)
		var rock := _box(_spot(c, 5.0, ZONE_RADIUS - 4.0) + Vector3(0, s * 0.35, 0), Vector3(s * 1.3, s, s * 1.1), "rock")
		rock.rotation = Vector3(_rng.randf_range(-0.3, 0.3), _rng.randf() * TAU, _rng.randf_range(-0.3, 0.3))
	_treehouse(c + Vector3(14, 0, -12))


func _build_canyon(c: Vector3) -> void:
	_zone_center = c
	_box(c + Vector3(0, -0.5, 0), Vector3(96, 1.0, 96), "sand", true, false)
	_ring_wall(c, "redrock", [Vector3.BACK])
	# Mesas: flat-topped towers to climb and jump between
	for i in 16:
		var h := _rng.randf_range(2.5, 12.0)
		var w := _rng.randf_range(3.0, 7.0)
		var m := _box(_spot(c, 8.0, ZONE_RADIUS - 6.0) + Vector3(0, h * 0.5, 0), Vector3(w, h, w * _rng.randf_range(0.7, 1.3)), "redrock")
		m.rotation.y = _rng.randf() * TAU
	# Ramps leaning on the ground
	for i in 8:
		var ramp_len := _rng.randf_range(5.0, 9.0)
		var r := _box(_spot(c, 6.0, ZONE_RADIUS - 6.0) + Vector3(0, 1.0, 0), Vector3(2.5, 0.4, ramp_len), "redrock")
		r.rotation = Vector3(deg_to_rad(_rng.randf_range(12, 25)), _rng.randf() * TAU, 0)
	# Arches
	for i in 4:
		var p := _spot(c, 10.0, ZONE_RADIUS - 8.0)
		var yaw := _rng.randf() * TAU
		var arch := Node3D.new()
		arch.position = p
		arch.rotation.y = yaw
		add_child(arch)
		var h := _rng.randf_range(4.0, 7.0)
		_box(Vector3(-2.5, h * 0.5, 0), Vector3(1.2, h, 1.5), "redrock", true, true, arch)
		_box(Vector3(2.5, h * 0.5, 0), Vector3(1.2, h, 1.5), "redrock", true, true, arch)
		_box(Vector3(0, h + 0.4, 0), Vector3(6.4, 0.8, 1.5), "redrock", true, true, arch)
	# Cacti
	for i in 14:
		var p := _spot(c, 5.0, ZONE_RADIUS - 4.0)
		var h := _rng.randf_range(1.2, 2.8)
		_cylinder(p + Vector3(0, h * 0.5, 0), 0.22, h, "cactus")
		_cylinder(p + Vector3(0.35, h * 0.6, 0), 0.14, 0.8, "cactus")


func _build_caves(c: Vector3) -> void:
	_zone_center = c
	_box(c + Vector3(0, -0.5, 0), Vector3(96, 1.0, 96), "darkrock", true, false)
	_ring_wall(c, "darkrock", [Vector3.LEFT])
	# A big low roof over half the area makes it a cave
	for i in 6:
		var a := TAU * i / 6.0
		_cylinder(c + Vector3(cos(a) * 14.0, 4.0, sin(a) * 14.0), 1.4, 8.0, "darkrock")
	var roof := _box(c + Vector3(0, 8.5, 0), Vector3(36, 1.2, 36), "darkrock")
	roof.rotation.y = 0.3
	# Boulders and ledges
	for i in 22:
		var s := _rng.randf_range(1.5, 5.0)
		var b := _box(_spot(c, 4.0, ZONE_RADIUS - 5.0) + Vector3(0, s * 0.4, 0), Vector3(s * 1.4, s, s * 1.2), "rock")
		b.rotation = Vector3(_rng.randf_range(-0.4, 0.4), _rng.randf() * TAU, _rng.randf_range(-0.4, 0.4))
	for i in 10:
		var p := _spot(c, 20.0, ZONE_RADIUS - 6.0)
		_box(p + Vector3(0, _rng.randf_range(2.0, 7.0), 0), Vector3(3.0, 0.4, 2.0), "rock")
	# Stalagmites and glowing crystals
	for i in 18:
		var p := _spot(c, 3.0, ZONE_RADIUS - 4.0)
		var h := _rng.randf_range(1.0, 3.5)
		var mi := _cylinder(p + Vector3(0, h * 0.5, 0), _rng.randf_range(0.3, 0.6), h, "darkrock")
		(mi.get_child(1) as MeshInstance3D).mesh.top_radius = 0.02
	for i in 10:
		var p := _spot(c, 6.0, ZONE_RADIUS - 6.0)
		var cr := _box(p + Vector3(0, 0.9, 0), Vector3(0.5, 1.8, 0.5), "crystal")
		cr.rotation = Vector3(_rng.randf_range(-0.4, 0.4), _rng.randf() * TAU, _rng.randf_range(-0.4, 0.4))
	var glow := OmniLight3D.new()
	glow.position = c + Vector3(0, 6, 0)
	glow.light_color = Color(0.5, 0.8, 1.0)
	glow.light_energy = 1.2
	glow.omni_range = 22.0
	add_child(glow)


# --- Pieces -------------------------------------------------------------------

func _ring_wall(c: Vector3, mat: String, openings: Array) -> void:
	## Cliffs around an area, with a doorway in each listed direction.
	var segments := 28
	for i in segments:
		var a := TAU * i / segments
		var dir := Vector3(cos(a), 0, sin(a))
		var skip := false
		for o in openings:
			if dir.dot(o) > cos(TAU / segments * 0.75):
				skip = true
		var h := _rng.randf_range(10.0, 16.0)
		if skip:
			continue
		var wall := _box(c + dir * ZONE_RADIUS + Vector3(0, h * 0.5, 0), Vector3(10.0, h, 3.0), mat)
		wall.look_at(Vector3(c.x, wall.position.y, c.z), Vector3.UP)
	# Doorway frames: fill the gap around each tunnel mouth.
	for o in openings:
		var mouth := Node3D.new()
		mouth.position = c + o * (ZONE_RADIUS - 0.5)
		add_child(mouth)
		mouth.look_at(c + o * 100.0, Vector3.UP)
		var side := (10.0 - TUNNEL_WIDTH) * 0.5 + 1.0
		var hw := TUNNEL_WIDTH * 0.5 + side * 0.5
		_box(Vector3(-hw, 7.0, 0), Vector3(side, 14.0, 3.0), mat, true, true, mouth)
		_box(Vector3(hw, 7.0, 0), Vector3(side, 14.0, 3.0), mat, true, true, mouth)
		_box(Vector3(0, TUNNEL_HEIGHT + 4.75, 0), Vector3(TUNNEL_WIDTH, 9.5, 3.0), mat, true, true, mouth)


func _tunnel(a: Vector3, b: Vector3, label_a: String, label_b: String) -> void:
	## A straight rock tunnel from a to b (both on the ground), lit with lanterns.
	var t := Node3D.new()
	var mid := (a + b) * 0.5
	t.position = mid
	add_child(t)
	t.look_at(b, Vector3.UP)
	var length := a.distance_to(b)
	var w := TUNNEL_WIDTH
	var h := TUNNEL_HEIGHT
	_zone_center = mid
	_box(Vector3(0, -0.5, 0), Vector3(w + 2.0, 1.0, length), "dirt", true, false, t)
	_box(Vector3(-w * 0.5 - 0.5, h * 0.5, 0), Vector3(1.0, h, length), "rock", true, false, t)
	_box(Vector3(w * 0.5 + 0.5, h * 0.5, 0), Vector3(1.0, h, length), "rock", true, false, t)
	_box(Vector3(0, h + 0.5, 0), Vector3(w + 2.0, 1.0, length), "rock", true, false, t)
	# Wooden beams to grab and swing from
	var beams := int(length / 6.0)
	for i in beams:
		var z := -length * 0.5 + (i + 0.5) * length / beams
		_box(Vector3(0, h - 0.25, z), Vector3(w, 0.3, 0.3), "wood", true, false, t)
		_box(Vector3(-w * 0.5 + 0.15, h * 0.5, z), Vector3(0.3, h, 0.3), "wood", true, false, t)
		_box(Vector3(w * 0.5 - 0.15, h * 0.5, z), Vector3(0.3, h, 0.3), "wood", true, false, t)
	for z in [-length * 0.3, length * 0.3]:
		var lamp := OmniLight3D.new()
		lamp.position = Vector3(0, h - 0.8, z)
		lamp.light_color = Color(1.0, 0.75, 0.45)
		lamp.light_energy = 1.6
		lamp.omni_range = length * 0.45
		t.add_child(lamp)
		var bulb := MeshInstance3D.new()
		var bm := SphereMesh.new()
		bm.radius = 0.12
		bm.height = 0.24
		bulb.mesh = bm
		bulb.material_override = _mats["lamp"]
		bulb.position = lamp.position
		t.add_child(bulb)
	# Signs over each end, facing out of the tunnel: the end at b points back to
	# where you came from, the end at a points to where the tunnel goes.
	_sign(t, Vector3(0, h + 1.6, -length * 0.5 - 1.6), "TO " + label_b, PI)
	_sign(t, Vector3(0, h + 1.6, length * 0.5 + 1.6), "TO " + label_a, 0.0)


func _sign(parent: Node3D, pos: Vector3, text: String, yaw: float) -> void:
	var l := Label3D.new()
	l.text = text
	l.font_size = 96
	l.pixel_size = 0.01
	l.outline_size = 16
	l.modulate = Color(1.0, 0.92, 0.6)
	l.position = pos
	l.rotation.y = yaw
	parent.add_child(l)


func _tree(pos: Vector3, height: float) -> void:
	var trunk_r := height * 0.045 + 0.15
	_cylinder(pos + Vector3(0, height * 0.5, 0), trunk_r, height, "bark")
	var canopy := _box(pos + Vector3(0, height + 0.8, 0), Vector3(height * 0.55, 2.0, height * 0.55), "leaves")
	canopy.rotation.y = _rng.randf() * TAU
	var branches := int(height / 3.0)
	for b in branches:
		var y := _rng.randf_range(2.0, height - 1.0)
		var a := _rng.randf() * TAU
		var dir := Vector3(cos(a), 0, sin(a))
		var length := _rng.randf_range(1.2, 2.4)
		var branch := _box(pos + dir * (trunk_r + length * 0.5) + Vector3(0, y, 0), Vector3(length, 0.18, 0.3), "bark")
		branch.rotation.y = -a
		var leaf := _box(pos + dir * (trunk_r + length) + Vector3(0, y + 0.35, 0), Vector3(1.4, 0.7, 1.4), "leaves")
		leaf.rotation.y = _rng.randf() * TAU


func _treehouse(base: Vector3) -> void:
	var floor_y := 5.0
	for x in [-1.8, 1.8]:
		for z in [-1.8, 1.8]:
			_cylinder(base + Vector3(x, floor_y * 0.5, z), 0.22, floor_y, "bark")
	_box(base + Vector3(0, floor_y, 0), Vector3(4.6, 0.2, 4.6), "wood")
	_box(base + Vector3(0, floor_y + 0.6, -2.2), Vector3(4.6, 1.2, 0.15), "wood")
	_box(base + Vector3(-2.2, floor_y + 0.6, 0), Vector3(0.15, 1.2, 4.6), "wood")
	_box(base + Vector3(0, floor_y + 3.0, 0), Vector3(5.2, 0.2, 5.2), "leaves")
	for i in 6:
		_box(base + Vector3(2.4, 0.8 + i * 0.75, 1.8 - i * 0.2), Vector3(0.6, 0.12, 0.5), "wood")


func _spot(c: Vector3, min_r: float, max_r: float) -> Vector3:
	## A random spot in an area, kept clear of the tunnel doorways.
	for attempt in 20:
		var a := _rng.randf() * TAU
		var r := sqrt(_rng.randf_range(min_r * min_r, max_r * max_r))
		var p := Vector3(cos(a) * r, 0, sin(a) * r)
		var clear := true
		for o in [Vector3.FORWARD, Vector3.BACK, Vector3.LEFT, Vector3.RIGHT]:
			# corridor from the doorway 14 m into the area
			var along: float = p.dot(o)
			var across: float = (p - o * along).length()
			if along > ZONE_RADIUS - 14.0 and across < TUNNEL_WIDTH:
				clear = false
		if clear:
			return c + p
	return c + Vector3(0, 0, min_r)


# --- Building blocks ------------------------------------------------------------

func _box(pos: Vector3, size: Vector3, mat_name: String, solid := true, cull := true, parent: Node3D = null) -> Node3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	var shape: Shape3D = null
	if solid:
		var box := BoxShape3D.new()
		box.size = size
		shape = box
	return _add(pos, mesh, shape, mat_name, cull, parent)


func _cylinder(pos: Vector3, radius: float, height: float, mat_name: String) -> Node3D:
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius * 0.85
	mesh.bottom_radius = radius
	mesh.height = height
	mesh.radial_segments = 10
	mesh.rings = 1
	var shape := CylinderShape3D.new()
	shape.radius = radius
	shape.height = height
	return _add(pos, mesh, shape, mat_name, true, null)


func _add(pos: Vector3, mesh: Mesh, shape: Shape3D, mat_name: String, cull: bool, parent: Node3D) -> Node3D:
	var root: Node3D
	if shape:
		var body := StaticBody3D.new()
		body.collision_layer = 1
		body.collision_mask = 0
		var col := CollisionShape3D.new()
		col.shape = shape
		body.add_child(col)
		root = body
	else:
		root = Node3D.new()
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = _mats[mat_name]
	if cull:
		mi.visibility_range_end = FAR
		mi.visibility_range_end_margin = 5.0
	root.add_child(mi)
	root.position = pos
	(parent if parent else self).add_child(root)
	return root


# --- Textures -------------------------------------------------------------------

func _make_materials() -> void:
	_mats = {
		"grass": _tex(Color(0.30, 0.46, 0.20), Color(0.20, 0.33, 0.13), 0.35, FastNoiseLite.TYPE_SIMPLEX, 0.08),
		"dirt": _tex(Color(0.45, 0.34, 0.23), Color(0.32, 0.23, 0.15), 0.5, FastNoiseLite.TYPE_SIMPLEX, 0.12),
		"bark": _tex(Color(0.40, 0.27, 0.17), Color(0.23, 0.15, 0.09), 1.0, FastNoiseLite.TYPE_CELLULAR, 0.05, Vector3(1, 0.15, 1)),
		"leaves": _tex(Color(0.27, 0.58, 0.24), Color(0.13, 0.38, 0.14), 0.8, FastNoiseLite.TYPE_CELLULAR, 0.09),
		"rock": _tex(Color(0.58, 0.58, 0.60), Color(0.36, 0.36, 0.39), 0.45, FastNoiseLite.TYPE_CELLULAR, 0.07),
		"cliff": _tex(Color(0.30, 0.38, 0.24), Color(0.20, 0.25, 0.16), 0.25, FastNoiseLite.TYPE_CELLULAR, 0.06),
		"wood": _tex(Color(0.64, 0.47, 0.29), Color(0.45, 0.31, 0.18), 1.0, FastNoiseLite.TYPE_SIMPLEX, 0.05, Vector3(0.12, 1, 1)),
		"sand": _tex(Color(0.88, 0.76, 0.52), Color(0.74, 0.60, 0.38), 0.4, FastNoiseLite.TYPE_SIMPLEX, 0.15),
		"redrock": _tex(Color(0.78, 0.42, 0.26), Color(0.55, 0.26, 0.15), 0.3, FastNoiseLite.TYPE_SIMPLEX, 0.05, Vector3(1, 0.25, 1)),
		"cactus": _tex(Color(0.30, 0.55, 0.28), Color(0.18, 0.38, 0.18), 1.5, FastNoiseLite.TYPE_SIMPLEX, 0.2, Vector3(0.3, 1, 0.3)),
		"darkrock": _tex(Color(0.32, 0.31, 0.36), Color(0.18, 0.17, 0.21), 0.4, FastNoiseLite.TYPE_CELLULAR, 0.08),
	}
	var crystal := StandardMaterial3D.new()
	crystal.albedo_color = Color(0.45, 0.85, 1.0)
	crystal.emission_enabled = true
	crystal.emission = Color(0.25, 0.7, 1.0)
	crystal.emission_energy_multiplier = 1.5
	_mats["crystal"] = crystal
	var lamp := StandardMaterial3D.new()
	lamp.albedo_color = Color(1.0, 0.85, 0.6)
	lamp.emission_enabled = true
	lamp.emission = Color(1.0, 0.7, 0.4)
	lamp.emission_energy_multiplier = 3.0
	lamp.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_mats["lamp"] = lamp


func _tex(light: Color, dark: Color, scale: float, noise_type: int, freq: float, stretch := Vector3.ONE) -> StandardMaterial3D:
	## A seamless noise texture mapped by world position (triplanar), so any
	## box or cylinder gets texture at the same scale without UV work.
	var noise := FastNoiseLite.new()
	noise.noise_type = noise_type
	noise.frequency = freq
	noise.seed = _rng.randi()
	noise.fractal_octaves = 3
	var grad := Gradient.new()
	grad.set_color(0, dark)
	grad.set_color(1, light)
	var tex := NoiseTexture2D.new()
	tex.width = 256
	tex.height = 256
	tex.seamless = true
	tex.noise = noise
	tex.color_ramp = grad
	tex.generate_mipmaps = true
	var m := StandardMaterial3D.new()
	m.albedo_texture = tex
	m.uv1_triplanar = true
	m.uv1_world_triplanar = true
	m.uv1_scale = stretch * scale
	m.roughness = 1.0
	m.metallic_specular = 0.2
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	return m
