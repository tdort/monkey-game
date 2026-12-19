extends Node3D
## The in-game computer. Tap the keys with your hands (like Gorilla Tag):
## type a room code, then JOIN. Anyone who types the same code joins you.
##
##   ROOM / NAME  choose what you're typing into
##   DEL          delete a letter
##   COLOR        change your fur colour
##   JOIN         join (or create) the room with that code
##   LEAVE        leave the room
##   WEAR         cycle through the accessories that are out
##   RAGDOLL      allow / block ragdoll (B on VR, F on PC)
##   COMFORT      VR comfort vignette on / off
##   MIC - / +    your own microphone volume, 50% - 400%
##   MIC          voice chat microphone on / off

const KEY := 0.1            # key pitch (m)
const DESK_TOP := 0.32      # keyboard height above the ground
const PRESS_DEPTH := 0.06   # how far below the key top a hand counts as pressing
const PRESS_HEIGHT := 0.09  # ...and how far above
const MAX_CODE := 10
const MAX_NAME := 12
const DESK_DEPTH := 0.8

enum Field { ROOM, NAME }

var _keys: Array[Dictionary] = []   # {label, pos (local), size, mesh}
var _hand_armed := [true, true]
var _field := Field.ROOM
var _room_text := ""
var _name_text := ""
var _screen: Label3D
var _blink := 0.0
var _click: AudioStreamPlayer3D
var _key_mat: StandardMaterial3D
var _key_hot_mat: StandardMaterial3D
var _wide_mat: StandardMaterial3D

@onready var player: Node = get_node("../Player")
@onready var network: Node = get_node("../Network")
@onready var accessories: Node = get_node_or_null("../Accessories")
var _board: Label3D
var _board_timer := 0.0


func _ready() -> void:
	_name_text = network.player_name
	_build_desk()
	_build_keyboard()
	_build_screen()
	_build_board()
	_click = AudioStreamPlayer3D.new()
	_click.stream = _make_click()
	_click.position = Vector3(0, DESK_TOP, 0)
	add_child(_click)
	network.status_changed.connect(func(_t): _refresh())
	network.room_changed.connect(func(_c): _refresh())
	network.settings_changed.connect(_refresh)
	if accessories:
		accessories.changed.connect(_refresh_board)
	_refresh()


func _physics_process(_delta: float) -> void:
	for i in player._hands.size():
		var hand = player._hands[i]
		if hand.controller == null:
			continue  # PC players press keys by clicking, not by touching
		var local: Vector3 = to_local(hand.pos)
		var key := _key_at(local)
		var in_zone := key >= 0
		if in_zone and _hand_armed[i]:
			_hand_armed[i] = false
			_press(_keys[key], hand)
		elif not in_zone and local.y > DESK_TOP + PRESS_HEIGHT:
			# Only re-arm once the hand has come back up, so one tap = one key.
			_hand_armed[i] = true
		elif not in_zone and not _over_keyboard(local):
			_hand_armed[i] = true


func _process(delta: float) -> void:
	_blink += delta
	if _blink > 0.5:
		_blink = 0.0
		_refresh()
	_board_timer += delta
	if _board_timer >= 1.0:
		_board_timer = 0.0
		_refresh_board()


# --- Input ----------------------------------------------------------------

func _key_at(p: Vector3) -> int:
	if p.y > DESK_TOP + PRESS_HEIGHT or p.y < DESK_TOP - PRESS_DEPTH:
		return -1
	for i in _keys.size():
		var k: Dictionary = _keys[i]
		var half: Vector2 = k.size * 0.5
		if absf(p.x - k.pos.x) < half.x and absf(p.z - k.pos.z) < half.y:
			return i
	return -1


func _over_keyboard(p: Vector3) -> bool:
	return absf(p.x) < 0.6 and absf(p.z) < DESK_DEPTH * 0.5


func _press(k: Dictionary, hand) -> void:
	var label: String = k.label
	match label:
		"DEL":
			if _field == Field.ROOM:
				_room_text = _room_text.left(-1)
			else:
				_name_text = _name_text.left(-1)
		"ROOM":
			_field = Field.ROOM
		"NAME":
			_field = Field.NAME
		"COLOR":
			network.next_color()
		"JOIN":
			if _field == Field.NAME:
				_commit_name()
				_field = Field.ROOM
			network.join(_room_text)
		"LEAVE":
			network.leave()
		"WEAR":
			_next_accessory()
		"RAGDOLL":
			network.set_ragdoll_enabled(not network.ragdoll_enabled)
		"COMFORT":
			network.set_comfort_enabled(not network.comfort_enabled)
		"MIC":
			network.set_mic_enabled(not network.mic_enabled)
		"MIC -":
			network.change_mic_gain(-1)
		"MIC +":
			network.change_mic_gain(1)
		_:
			if _field == Field.ROOM and _room_text.length() < MAX_CODE:
				_room_text += label
			elif _field == Field.NAME and _name_text.length() < MAX_NAME:
				_name_text += label
	if _field == Field.NAME and label != "NAME":
		_commit_name()

	# Feedback: key dips, click, buzz.
	var mesh: MeshInstance3D = k.mesh
	mesh.material_override = _key_hot_mat
	mesh.position.y = DESK_TOP - 0.01
	get_tree().create_timer(0.12).timeout.connect(func():
		mesh.material_override = _wide_mat if k.label.length() > 1 else _key_mat
		mesh.position.y = DESK_TOP)
	_click.pitch_scale = randf_range(0.95, 1.1)
	_click.play()
	if hand != null and hand.controller != null:
		hand.controller.trigger_haptic_pulse(&"haptic", 0.0, 0.35, 0.04, 0.0)
	_refresh()


# --- Mouse clicks (PC players) --------------------------------------------

func ray_key(from: Vector3, dir: Vector3, max_dist: float) -> Dictionary:
	## Which key a ray from a PC player's eye hits: {index, point} or {}.
	var lf := to_local(from)
	var ld := (global_basis.inverse() * dir).normalized()
	var top := DESK_TOP + 0.0125
	if ld.y >= -0.0001:
		return {}
	var t := (top - lf.y) / ld.y
	if t < 0.0 or t > max_dist:
		return {}
	var hit := lf + ld * t
	for i in _keys.size():
		var k: Dictionary = _keys[i]
		var half: Vector2 = k.size * 0.5
		if absf(hit.x - k.pos.x) < half.x and absf(hit.z - k.pos.z) < half.y:
			return {"index": i, "point": to_global(hit)}
	return {}


func press_index(i: int, hand) -> void:
	if i >= 0 and i < _keys.size():
		_press(_keys[i], hand)


func _next_accessory() -> void:
	if accessories == null:
		return
	# Only accessories you own (buy them at the ruby shop).
	var ids: Array = [""]
	for id in network.owned:
		if not accessories.get_item(id).is_empty():
			ids.append(id)
	var i := ids.find(network.accessory)
	network.set_accessory(ids[(i + 1) % ids.size()] if i >= 0 else ids[min(1, ids.size() - 1)])


func _commit_name() -> void:
	if not _name_text.is_empty():
		network.set_player_name(_name_text)


# --- Screen ---------------------------------------------------------------

func _refresh() -> void:
	if _screen == null:
		return
	var cursor := "_" if _blink < 0.25 else " "
	var room_line := "ROOM:  " + _room_text + (cursor if _field == Field.ROOM else "")
	var name_line := "NAME:  " + _name_text + (cursor if _field == Field.NAME else "")
	var lines := [
		"MONKEY GAME COMPUTER",
		"",
		("> " if _field == Field.ROOM else "  ") + room_line,
		("> " if _field == Field.NAME else "  ") + name_line,
		"",
		"STATUS: " + network.status,
	]
	if not network.room.is_empty():
		lines.append("ROOM %s  PLAYERS %d/%d" % [network.room, network.player_count, network.max_players])
	else:
		lines.append("TYPE A CODE, THEN PRESS JOIN")
	lines.append("")
	var wearing := "NOTHING"
	if accessories and network.accessory != "":
		var item: Dictionary = accessories.get_item(network.accessory)
		wearing = item.get("name", network.accessory.to_upper())
	lines.append("WEARING: %s    RUBIES: %d" % [wearing, network.rubies])
	lines.append("RAGDOLL: %s (B ON VR, F ON PC)" % ("ON" if network.ragdoll_enabled else "OFF"))
	lines.append("COMFORT VIGNETTE: " + ("ON" if network.comfort_enabled else "OFF"))
	var voice := get_node_or_null("../Voice")
	var mic := "OFF (MUTED)"
	if network.mic_enabled:
		mic = "ON" if voice and voice.mic_running else "ON (NO MICROPHONE)"
		if voice and voice.talking:
			mic += "  - TALKING"
	lines.append("MIC: " + mic)
	lines.append("MIC VOLUME: %d%%  (MIC - / MIC +)" % roundi(network.mic_gain * 100.0))
	_screen.text = "\n".join(lines)
	_screen.modulate = Color(0.55, 1.0, 0.55)


# --- Building -------------------------------------------------------------

func _build_desk() -> void:
	var wood := StandardMaterial3D.new()
	wood.albedo_color = Color(0.45, 0.32, 0.2)
	wood.roughness = 1.0
	# Frame around the keyboard (solid, so you can lean on it) and four legs.
	# The key area itself is not solid, so tapping keys doesn't push you around.
	var w := 1.2
	var d := DESK_DEPTH
	_solid_box(Vector3(0, DESK_TOP - 0.03, -d * 0.5 + 0.02), Vector3(w, 0.06, 0.04), wood)
	_solid_box(Vector3(0, DESK_TOP - 0.03, d * 0.5 - 0.02), Vector3(w, 0.06, 0.04), wood)
	_solid_box(Vector3(-w * 0.5 + 0.02, DESK_TOP - 0.03, 0), Vector3(0.04, 0.06, d), wood)
	_solid_box(Vector3(w * 0.5 - 0.02, DESK_TOP - 0.03, 0), Vector3(0.04, 0.06, d), wood)
	var base := StandardMaterial3D.new()
	base.albedo_color = Color(0.15, 0.15, 0.17)
	var plate := MeshInstance3D.new()
	var pm := BoxMesh.new()
	pm.size = Vector3(w - 0.08, 0.02, d - 0.08)
	plate.mesh = pm
	plate.material_override = base
	plate.position = Vector3(0, DESK_TOP - 0.05, 0)
	add_child(plate)
	for x in [-1, 1]:
		for z in [-1, 1]:
			_solid_box(Vector3(x * (w * 0.5 - 0.06), (DESK_TOP - 0.06) * 0.5, z * (d * 0.5 - 0.06)),
				Vector3(0.06, DESK_TOP - 0.06, 0.06), wood)
	# Monitor stand + screen housing behind the keyboard
	_solid_box(Vector3(0, DESK_TOP + 0.2, -d * 0.5 - 0.05), Vector3(0.1, 0.4, 0.06), wood)
	_solid_box(Vector3(0, DESK_TOP + 0.72, -d * 0.5 - 0.08), Vector3(1.1, 0.72, 0.06), base)


func _build_keyboard() -> void:
	_key_mat = StandardMaterial3D.new()
	_key_mat.albedo_color = Color(0.85, 0.85, 0.8)
	_wide_mat = StandardMaterial3D.new()
	_wide_mat.albedo_color = Color(0.4, 0.65, 0.95)
	_key_hot_mat = StandardMaterial3D.new()
	_key_hot_mat.albedo_color = Color(0.4, 1.0, 0.45)
	_key_hot_mat.emission_enabled = true
	_key_hot_mat.emission = Color(0.2, 0.6, 0.2)

	var rows := ["1234567890", "QWERTYUIOP", "ASDFGHJKL", "ZXCVBNM"]
	var z := -0.29
	for r in rows.size():
		var row: String = rows[r]
		var x0 := -(row.length() - 1) * KEY * 0.5
		if r == 3:
			x0 -= KEY  # leave room for DEL on the right
		for c in row.length():
			_add_key(row[c], Vector3(x0 + c * KEY, DESK_TOP, z), Vector2(KEY, KEY))
		if r == 3:
			_add_key("DEL", Vector3(x0 + row.length() * KEY + KEY * 0.5, DESK_TOP, z), Vector2(KEY * 2, KEY))
		z += KEY
	var wide := ["ROOM", "NAME", "COLOR", "JOIN", "LEAVE"]
	var ww := 0.21
	var wx0 := -(wide.size() - 1) * ww * 0.5
	for i in wide.size():
		_add_key(wide[i], Vector3(wx0 + i * ww, DESK_TOP, z + 0.01), Vector2(ww - 0.01, KEY))
	var extra := ["WEAR", "RAGDOLL", "COMFORT", "MIC", "MIC -", "MIC +"]
	var ew := 0.185
	var ex0 := -(extra.size() - 1) * ew * 0.5
	for i in extra.size():
		_add_key(extra[i], Vector3(ex0 + i * ew, DESK_TOP, z + 0.12), Vector2(ew - 0.01, KEY))


func _add_key(label: String, pos: Vector3, size: Vector2) -> void:
	var mi := MeshInstance3D.new()
	var m := BoxMesh.new()
	m.size = Vector3(size.x - 0.012, 0.025, size.y - 0.012)
	mi.mesh = m
	mi.material_override = _wide_mat if label.length() > 1 else _key_mat
	mi.position = pos
	add_child(mi)
	var l := Label3D.new()
	l.text = label
	l.font_size = 64 if label.length() == 1 else 36
	l.pixel_size = 0.0008
	l.modulate = Color(0.1, 0.1, 0.1)
	l.outline_size = 0
	l.rotation_degrees = Vector3(-90, 0, 0)
	l.position = Vector3(0, 0.014, 0)
	mi.add_child(l)
	_keys.append({"label": label, "pos": pos, "size": size, "mesh": mi})


func _build_screen() -> void:
	var glass := MeshInstance3D.new()
	var gm := BoxMesh.new()
	gm.size = Vector3(1.0, 0.64, 0.01)
	glass.mesh = gm
	var gmat := StandardMaterial3D.new()
	gmat.albedo_color = Color(0.02, 0.06, 0.03)
	gmat.emission_enabled = true
	gmat.emission = Color(0.0, 0.08, 0.02)
	glass.material_override = gmat
	glass.position = Vector3(0, DESK_TOP + 0.72, -DESK_DEPTH * 0.5 - 0.045)
	add_child(glass)

	_screen = Label3D.new()
	_screen.font_size = 40
	_screen.pixel_size = 0.0011
	_screen.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	_screen.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	_screen.width = 860
	_screen.autowrap_mode = TextServer.AUTOWRAP_OFF
	_screen.outline_size = 0
	_screen.shaded = false
	_screen.position = Vector3(-0.46, DESK_TOP + 1.01, -DESK_DEPTH * 0.5 - 0.035)
	add_child(_screen)


func _build_board() -> void:
	# A sign next to the computer with the accessory drop countdowns.
	var wood := StandardMaterial3D.new()
	wood.albedo_color = Color(0.4, 0.28, 0.18)
	var face := StandardMaterial3D.new()
	face.albedo_color = Color(0.12, 0.09, 0.07)
	var x := 1.35
	_solid_box(Vector3(x - 0.5, 0.55, -0.2), Vector3(0.06, 1.1, 0.06), wood)
	_solid_box(Vector3(x + 0.5, 0.55, -0.2), Vector3(0.06, 1.1, 0.06), wood)
	_solid_box(Vector3(x, 0.85, -0.2), Vector3(1.06, 0.62, 0.04), face)
	_board = Label3D.new()
	_board.font_size = 36
	_board.pixel_size = 0.0011
	_board.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	_board.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	_board.outline_size = 0
	_board.shaded = false
	_board.modulate = Color(1.0, 0.85, 0.45)
	_board.position = Vector3(x - 0.45, 1.13, -0.175)
	add_child(_board)
	_refresh_board()


func _refresh_board() -> void:
	if _board == null:
		return
	var lines: Array[String] = ["ACCESSORY DROPS", ""]
	if accessories:
		lines.append_array(accessories.board_lines())
	else:
		lines.append("NOT AVAILABLE")
	lines.append("")
	lines.append("BUY THEM AT THE RUBY SHOP, TAP WEAR TO PUT ONE ON")
	_board.text = "\n".join(lines)


func _solid_box(pos: Vector3, size: Vector3, mat: Material) -> void:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	col.shape = shape
	body.add_child(col)
	var mi := MeshInstance3D.new()
	var m := BoxMesh.new()
	m.size = size
	mi.mesh = m
	mi.material_override = mat
	body.add_child(mi)
	body.position = pos
	add_child(body)


func _make_click() -> AudioStreamWAV:
	var rate := 22050
	var n := int(rate * 0.035)
	var data := PackedByteArray()
	data.resize(n * 2)
	for i in n:
		var t := float(i) / rate
		var s := (sin(TAU * 1800.0 * t) * 0.5 + randf_range(-0.5, 0.5)) * exp(-t * 160.0)
		data.encode_s16(i * 2, int(clampf(s, -1.0, 1.0) * 26000))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = rate
	wav.data = data
	return wav
