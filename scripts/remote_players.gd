extends Node3D
## Shows the other gorillas in your room. Listens to the Network node.

const SMOOTHING := 14.0  # higher = snappier, lower = smoother

var _avatars := {}  # id -> Avatar

@onready var network: Node = get_node("../Network")
@onready var accessories: Node = get_node_or_null("../Accessories")


class Avatar extends Node3D:
	var head: Node3D
	var body: MeshInstance3D
	var hands: Array[Node3D] = []
	var label: Label3D
	var targets: Array[Transform3D] = []  # head, left, right
	var has_target := false
	var fur: StandardMaterial3D
	var accessory_id := ""
	var voice: AudioStreamPlayer3D
	var voice_playback: AudioStreamGeneratorPlayback
	var talk_time := 0.0

	func setup(info: Dictionary) -> void:
		var c: Array = info.get("color", [0.35, 0.25, 0.2])
		fur = StandardMaterial3D.new()
		fur.albedo_color = Color(c[0], c[1], c[2])
		fur.roughness = 1.0
		var face := StandardMaterial3D.new()
		face.albedo_color = Color(0.85, 0.7, 0.55)
		var eye := StandardMaterial3D.new()
		eye.albedo_color = Color(0.05, 0.05, 0.05)

		head = Node3D.new()
		add_child(head)
		_add_sphere(head, 0.13, fur, Vector3.ZERO, Vector3(1.0, 0.95, 1.0))
		_add_sphere(head, 0.085, face, Vector3(0, -0.02, -0.08), Vector3(1.1, 0.8, 0.6))
		_add_sphere(head, 0.02, eye, Vector3(-0.045, 0.03, -0.115), Vector3.ONE)
		_add_sphere(head, 0.02, eye, Vector3(0.045, 0.03, -0.115), Vector3.ONE)

		body = MeshInstance3D.new()
		var capsule := CapsuleMesh.new()
		capsule.radius = 0.17
		capsule.height = 0.5
		capsule.material = fur
		body.mesh = capsule
		add_child(body)

		for i in 2:
			var h := Node3D.new()
			add_child(h)
			_add_sphere(h, 0.07, fur, Vector3.ZERO, Vector3(1.0, 0.85, 1.15))
			hands.append(h)

		label = Label3D.new()
		label.text = str(info.get("name", "MONKE"))
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.font_size = 48
		label.pixel_size = 0.003
		label.outline_size = 8
		label.no_depth_test = false
		add_child(label)
		# Their voice comes out of their head.
		voice = AudioStreamPlayer3D.new()
		var gen := AudioStreamGenerator.new()
		gen.mix_rate = 16000
		gen.buffer_length = 0.5
		voice.stream = gen
		voice.unit_size = 3.0
		voice.max_distance = 40.0
		voice.volume_db = 4.0
		head.add_child(voice)
		visible = false

	func push_voice(samples: PackedFloat32Array) -> void:
		if not voice.playing:
			voice.play()
			voice_playback = voice.get_stream_playback()
		if voice_playback == null:
			return
		if voice_playback.get_frames_available() < samples.size():
			return  # too far behind: drop this packet rather than lag
		var frames := PackedVector2Array()
		frames.resize(samples.size())
		for i in samples.size():
			frames[i] = Vector2(samples[i], samples[i])
		voice_playback.push_buffer(frames)
		talk_time = 0.3

	func apply_info(info: Dictionary, acc_lib: Node) -> void:
		if info.has("name"):
			label.text = str(info["name"])
		var c = info.get("color")
		if c is Array and c.size() == 3:
			fur.albedo_color = Color(c[0], c[1], c[2])
		var acc := str(info.get("acc", ""))
		if acc != accessory_id:
			accessory_id = acc
			var old := head.get_node_or_null("Accessory")
			if old:
				old.queue_free()
			if acc != "" and acc_lib and acc_lib.is_available(acc):
				var node: Node3D = acc_lib.make_node(acc)
				if node:
					head.add_child(node)

	func _add_sphere(parent: Node3D, r: float, mat: Material, pos: Vector3, scl: Vector3) -> void:
		var mi := MeshInstance3D.new()
		var m := SphereMesh.new()
		m.radius = r
		m.height = r * 2.0
		m.radial_segments = 12
		m.rings = 6
		m.material = mat
		mi.mesh = m
		mi.position = pos
		mi.scale = scl
		parent.add_child(mi)

	func set_targets(t: Array[Transform3D]) -> void:
		targets = t
		if not has_target:
			has_target = true
			visible = true
			_apply(1.0)

	func update(delta: float) -> void:
		if has_target:
			_apply(1.0 - exp(-SMOOTHING * delta))
		# Name turns green while they talk.
		talk_time = maxf(talk_time - delta, 0.0)
		label.modulate = Color(0.5, 1.0, 0.5) if talk_time > 0.0 else Color.WHITE

	func _apply(w: float) -> void:
		var parts: Array[Node3D] = [head, hands[0], hands[1]]
		for i in 3:
			var cur := parts[i].transform
			var tgt := targets[i]
			var q := cur.basis.get_rotation_quaternion().slerp(tgt.basis.get_rotation_quaternion(), w)
			parts[i].transform = Transform3D(Basis(q), cur.origin.lerp(tgt.origin, w))
		# Body hangs under the head and turns with it (yaw only).
		var yaw := head.transform.basis.get_euler().y
		body.transform = Transform3D(Basis(Vector3.UP, yaw), head.position + Vector3(0, -0.38, 0))
		label.position = head.position + Vector3(0, 0.3, 0)


func _ready() -> void:
	network.player_joined.connect(_on_player_joined)
	network.player_left.connect(_on_player_left)
	network.states_received.connect(_on_states)
	network.room_changed.connect(_on_room_changed)
	network.player_updated.connect(_on_player_updated)
	if accessories:
		accessories.changed.connect(_refresh_accessories)


func _process(delta: float) -> void:
	for a in _avatars.values():
		a.update(delta)


func _on_player_joined(info: Dictionary) -> void:
	var id := int(info.get("id", -1))
	if id < 0 or id == network.my_id or _avatars.has(id):
		return
	var a := Avatar.new()
	a.name = "Player_%d" % id
	add_child(a)
	a.setup(info)
	a.apply_info(info, accessories)
	_avatars[id] = a


func _on_player_updated(info: Dictionary) -> void:
	var id := int(info.get("id", -1))
	if _avatars.has(id):
		_avatars[id].apply_info(info, accessories)


func _refresh_accessories() -> void:
	# The drop list loaded or changed: put on hats that couldn't be shown before.
	for a in _avatars.values():
		var acc: String = a.accessory_id
		a.accessory_id = "?"
		a.apply_info({"acc": acc}, accessories)


func play_voice(id: int, samples: PackedFloat32Array) -> void:
	if _avatars.has(id):
		_avatars[id].push_voice(samples)


## Ids of the gorillas you can see (for punching).
func targets() -> Array:
	var out := []
	for id in _avatars:
		if _avatars[id].visible:
			out.append(id)
	return out


## Where a gorilla's head is right now (as drawn).
func head_position(id: int) -> Vector3:
	return _avatars[id].head.global_position if _avatars.has(id) else Vector3.INF


func _on_player_left(id: int) -> void:
	if _avatars.has(id):
		_avatars[id].queue_free()
		_avatars.erase(id)


func _on_room_changed(_code: String) -> void:
	for a in _avatars.values():
		a.queue_free()
	_avatars.clear()


func _on_states(list: Array) -> void:
	for entry in list:
		if not (entry is Array) or entry.size() != 22:
			continue
		var id := int(entry[0])
		if id == network.my_id or not _avatars.has(id):
			continue
		var t: Array[Transform3D] = []
		for part in 3:
			var o := 1 + part * 7
			var pos := Vector3(entry[o], entry[o + 1], entry[o + 2])
			var q := Quaternion(entry[o + 3], entry[o + 4], entry[o + 5], entry[o + 6])
			if q.length_squared() < 0.0001:
				q = Quaternion.IDENTITY
			t.append(Transform3D(Basis(q.normalized()), pos))
		_avatars[id].set_targets(t)
