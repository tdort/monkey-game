extends Node3D
## Builds a small forest map out of simple shapes, so there are no model files
## to manage yet. Everything here is solid (collision layer 1 = "world").
## Swap pieces for real models later; anything with collision on layer 1 works
## with the arm movement automatically.

@export var map_seed := 1337
@export var map_radius := 40.0

var _rng := RandomNumberGenerator.new()
var _mats := {}


func _ready() -> void:
	_rng.seed = map_seed
	_mats = {
		"ground": _mat(Color(0.28, 0.42, 0.2)),
		"dirt": _mat(Color(0.42, 0.32, 0.22)),
		"bark": _mat(Color(0.36, 0.24, 0.15)),
		"leaves": _mat(Color(0.2, 0.5, 0.22)),
		"leaves2": _mat(Color(0.26, 0.58, 0.2)),
		"rock": _mat(Color(0.5, 0.5, 0.52)),
		"wood": _mat(Color(0.6, 0.45, 0.28)),
		"wall": _mat(Color(0.22, 0.3, 0.18)),
	}
	_build()


func _build() -> void:
	# Ground
	_box(Vector3(0, -0.5, 0), Vector3(map_radius * 2.4, 1.0, map_radius * 2.4), "ground")

	# Spawn clearing with a stump in the middle and a dirt patch
	_box(Vector3(0, 0.01, 0), Vector3(8, 0.02, 8), "dirt", false)
	_cylinder(Vector3(0, 0.45, -4.0), 1.1, 0.9, "wood")

	# Boundary wall: tall cliffs around the map so you can't fall off
	var segments := 28
	for i in segments:
		var a := TAU * i / segments
		var p := Vector3(cos(a), 0, sin(a)) * map_radius
		var h := _rng.randf_range(10.0, 16.0)
		var wall := _box(p + Vector3(0, h * 0.5, 0), Vector3(10.0, h, 3.0), "wall")
		wall.look_at(Vector3(0, wall.position.y, 0), Vector3.UP)

	# Big climbing trees with branch platforms
	for i in 14:
		var pos := _random_spot(7.0, map_radius - 6.0)
		_tree(pos, _rng.randf_range(7.0, 13.0))

	# Small trees
	for i in 20:
		var pos := _random_spot(5.0, map_radius - 4.0)
		_tree(pos, _rng.randf_range(3.5, 6.0))

	# Rocks and ramps
	for i in 18:
		var pos := _random_spot(5.0, map_radius - 4.0)
		var s := _rng.randf_range(0.8, 2.6)
		var rock := _box(pos + Vector3(0, s * 0.35, 0), Vector3(s * 1.3, s, s * 1.1), "rock")
		rock.rotation = Vector3(_rng.randf_range(-0.3, 0.3), _rng.randf() * TAU, _rng.randf_range(-0.3, 0.3))

	# A treehouse to aim for
	_treehouse(Vector3(14, 0, -12))


func _tree(pos: Vector3, height: float) -> void:
	var trunk_r := height * 0.045 + 0.15
	_cylinder(pos + Vector3(0, height * 0.5, 0), trunk_r, height, "bark")
	# Canopy
	var canopy := _box(pos + Vector3(0, height + 0.8, 0), Vector3(height * 0.55, 2.0, height * 0.55), "leaves")
	canopy.rotation.y = _rng.randf() * TAU
	# Branches you can stand on
	var branches := int(height / 3.0)
	for b in branches:
		var y := _rng.randf_range(2.0, height - 1.0)
		var a := _rng.randf() * TAU
		var dir := Vector3(cos(a), 0, sin(a))
		var length := _rng.randf_range(1.2, 2.4)
		var branch := _box(pos + dir * (trunk_r + length * 0.5) + Vector3(0, y, 0), Vector3(length, 0.18, 0.3), "bark")
		branch.rotation.y = -a
		var leaf := _box(pos + dir * (trunk_r + length) + Vector3(0, y + 0.35, 0), Vector3(1.4, 0.7, 1.4), "leaves2")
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
	# Steps up one leg
	for i in 6:
		_box(base + Vector3(2.4, 0.8 + i * 0.75, 1.8 - i * 0.2), Vector3(0.6, 0.12, 0.5), "wood")


func _random_spot(min_r: float, max_r: float) -> Vector3:
	var a := _rng.randf() * TAU
	var r := sqrt(_rng.randf_range(min_r * min_r, max_r * max_r))
	return Vector3(cos(a) * r, 0, sin(a) * r)


func _box(pos: Vector3, size: Vector3, mat_name: String, solid := true) -> Node3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	var shape: Shape3D = null
	if solid:
		var box := BoxShape3D.new()
		box.size = size
		shape = box
	return _add(pos, mesh, shape, mat_name)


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
	return _add(pos, mesh, shape, mat_name)


func _add(pos: Vector3, mesh: Mesh, shape: Shape3D, mat_name: String) -> Node3D:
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
	root.add_child(mi)
	root.position = pos
	add_child(root)
	return root


func _mat(color: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 1.0
	m.metallic_specular = 0.2
	return m
