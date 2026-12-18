extends SceneTree
## Exports the map that scripts/level.gd builds to unity/Assets/Resources/MonkeyGame/map.json,
## so the Unity version has exactly the same world (same trees, rocks, tunnels).
## Coordinates are Godot's (Y up, -Z forward); Unity flips Z when loading.
##
##   godot --headless -s res://tools/export_map.gd

const OUT := "res://unity/Assets/Resources/MonkeyGame/map.json"


var level: Node3D
var _frames := 0


func _initialize() -> void:
	level = load("res://scripts/level.gd").new()
	root.add_child(level)  # its _ready() builds everything


func _process(_delta: float) -> bool:
	_frames += 1
	if _frames == 2:
		_export()
	return _frames >= 2


func _export() -> void:
	var names := {}
	for n in level._mats:
		names[level._mats[n]] = n

	var materials := {}
	for n in level._mats:
		var m: StandardMaterial3D = level._mats[n]
		var entry := {"emission": _col(m.emission) if m.emission_enabled else null}
		if m.albedo_texture is NoiseTexture2D:
			var tex: NoiseTexture2D = m.albedo_texture
			entry["light"] = _col(tex.color_ramp.get_color(1))
			entry["dark"] = _col(tex.color_ramp.get_color(0))
			entry["noise"] = "cellular" if tex.noise.noise_type == FastNoiseLite.TYPE_CELLULAR else "simplex"
			entry["freq"] = tex.noise.frequency
			entry["scale"] = [m.uv1_scale.x, m.uv1_scale.y, m.uv1_scale.z]
		else:
			entry["color"] = _col(m.albedo_color)
		materials[n] = entry

	var shapes := []
	var lights := []
	var signs := []
	_walk(level, names, shapes, lights, signs)
	var data := {"version": 1, "materials": materials, "shapes": shapes, "lights": lights, "signs": signs}
	DirAccess.make_dir_recursive_absolute(OUT.get_base_dir())
	var f := FileAccess.open(OUT, FileAccess.WRITE)
	f.store_string(JSON.stringify(data))
	f.close()
	print("Exported %d shapes, %d lights, %d signs to %s" % [shapes.size(), lights.size(), signs.size(), OUT])


func _walk(node: Node, names: Dictionary, shapes: Array, lights: Array, signs: Array) -> void:
	for c in node.get_children():
		if c is MeshInstance3D and c.mesh != null:
			var t: Transform3D = c.global_transform
			var q := t.basis.get_rotation_quaternion()
			var e := {
				"p": [_r(t.origin.x), _r(t.origin.y), _r(t.origin.z)],
				"q": [_r(q.x), _r(q.y), _r(q.z), _r(q.w)],
				"m": names.get(c.material_override, "rock"),
				"solid": c.get_parent() is StaticBody3D,
				"far": c.visibility_range_end > 0.0,
			}
			if c.mesh is BoxMesh:
				var s: Vector3 = c.mesh.size
				e["t"] = "box"
				e["s"] = [_r(s.x), _r(s.y), _r(s.z)]
			elif c.mesh is CylinderMesh:
				e["t"] = "cyl"
				e["top"] = _r(c.mesh.top_radius)
				e["bottom"] = _r(c.mesh.bottom_radius)
				e["h"] = _r(c.mesh.height)
				# collision radius (the shape is a plain cylinder)
				var col := c.get_parent().get_node_or_null("CollisionShape3D") if c.get_parent() is StaticBody3D else null
				e["r"] = _r(col.shape.radius) if col and col.shape is CylinderShape3D else _r(c.mesh.bottom_radius)
			elif c.mesh is SphereMesh:
				e["t"] = "sphere"
				e["r"] = _r(c.mesh.radius)
			else:
				continue
			shapes.append(e)
		elif c is OmniLight3D:
			var p: Vector3 = c.global_position
			lights.append({"p": [_r(p.x), _r(p.y), _r(p.z)], "c": _col(c.light_color), "e": c.light_energy, "range": c.omni_range})
		elif c is Label3D:
			var t: Transform3D = c.global_transform
			var q := t.basis.get_rotation_quaternion()
			signs.append({"text": c.text, "p": [_r(t.origin.x), _r(t.origin.y), _r(t.origin.z)],
				"q": [_r(q.x), _r(q.y), _r(q.z), _r(q.w)], "size": c.font_size * c.pixel_size})
		_walk(c, names, shapes, lights, signs)


func _r(v: float) -> float:
	return snappedf(v, 0.0001)


func _col(c: Color) -> Array:
	return [snappedf(c.r, 0.001), snappedf(c.g, 0.001), snappedf(c.b, 0.001)]
