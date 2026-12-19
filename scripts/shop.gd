extends Node3D
## The ruby shop: a stand next to spawn where the accessories that are out right
## now are on display. Press an item's button once to pick it, again to buy it
## with rubies. Owned items are yours forever: their button wears / takes them
## off (WEAR on the computer cycles through them too).
##
## VR: push the button down with a hand, like the computer keys.
## PC: click the button.
##
## Rubies: you start with 500 and get 100 every day you play (UTC days, by the
## server's clock). They're saved on this device.

const SLOTS := 4
const SLOT_GAP := 0.8
const PED_TOP := 0.45          # pedestal height
const BTN_SIZE := Vector2(0.36, 0.18)
const BTN_Z := 0.12            # button sits on the front half of the pedestal
const PRESS_HEIGHT := 0.11     # hand this close above the button presses it
const CONFIRM_TIME := 3.0      # seconds a "SURE?" stays up

@onready var network: Node = get_node_or_null("../Network")
@onready var accessories: Node = get_node_or_null("../Accessories")
@onready var player: Node = get_node_or_null("../Player")

var _slots: Array[Dictionary] = []  # {x, head, item_node, label, btn_mesh, btn_label, id, confirm}
var _armed := [true, true]
var _balance: Label3D
var _notice := ""
var _notice_time := 0.0
var _refresh_timer := 0.0
var _daily_done := false
var _start_time := 0.0
var _click: AudioStreamPlayer3D
var _cash: AudioStreamPlayer3D
var _btn_mat: StandardMaterial3D
var _btn_owned_mat: StandardMaterial3D
var _btn_hot_mat: StandardMaterial3D


func _ready() -> void:
	_build()
	_click = _sound(_make_click())
	_cash = _sound(_make_cash())
	if accessories:
		accessories.changed.connect(_on_list_changed)
	if network:
		network.settings_changed.connect(_refresh)
	_refresh()


func _process(delta: float) -> void:
	_start_time += delta
	# Daily reward, once the server's clock is known (or after 15 s without it).
	if not _daily_done and network and accessories and (accessories.loaded or _start_time > 15.0):
		_daily_done = true
		var got: int = network.claim_daily(accessories.utc_date())
		if got > 0:
			_notify("+%d RUBIES - DAILY REWARD" % got)
			_cash.play()
	_notice_time = maxf(_notice_time - delta, 0.0)
	for s in _slots:
		s.confirm = maxf(s.confirm - delta, 0.0)
		if s.flash > 0.0:
			s.flash -= delta
			if s.flash <= 0.0:
				_refresh()
		if s.item_node:
			s.item_node.rotation.y += delta * 0.8
	_refresh_timer += delta
	if _refresh_timer >= 0.25:
		_refresh_timer = 0.0
		_refresh()


func _physics_process(_delta: float) -> void:
	# VR hands press buttons by pushing down on them. PC hands have no controller.
	if player == null or not ("_hands" in player):
		return
	for i in player._hands.size():
		var hand = player._hands[i]
		if hand.controller == null:
			continue
		var local := to_local(hand.pos)
		var k := _button_at(local)
		if k >= 0 and _armed[i]:
			_armed[i] = false
			_press(k, hand)
		elif k < 0:
			_armed[i] = true


func _button_at(p: Vector3) -> int:
	if p.y > PED_TOP + PRESS_HEIGHT or p.y < PED_TOP - 0.05:
		return -1
	for k in _slots.size():
		var s: Dictionary = _slots[k]
		if absf(p.x - s.x) < BTN_SIZE.x * 0.5 and absf(p.z - BTN_Z) < BTN_SIZE.y * 0.5:
			return k
	return -1


## Which button a ray from a PC player's eye hits, or -1.
func ray_button(from: Vector3, dir: Vector3, max_dist: float) -> int:
	var lf := to_local(from)
	var ld := (global_basis.inverse() * dir).normalized()
	var top := PED_TOP + 0.03
	if ld.y >= -0.0001:
		return -1
	var t := (top - lf.y) / ld.y
	if t < 0.0 or t > max_dist:
		return -1
	var hit := lf + ld * t
	for k in _slots.size():
		var s: Dictionary = _slots[k]
		if absf(hit.x - s.x) < BTN_SIZE.x * 0.5 and absf(hit.z - BTN_Z) < BTN_SIZE.y * 0.5:
			return k
	return -1


func press_index(k: int, hand) -> void:
	if k >= 0 and k < _slots.size():
		_press(k, hand)


func _press(k: int, hand) -> void:
	var s: Dictionary = _slots[k]
	if s.id.is_empty() or network == null or accessories == null:
		return
	var item: Dictionary = accessories.get_item(s.id)
	if item.is_empty():
		return
	_flash(s)
	if network.owns(s.id):
		# Owned: wear it, or take it off.
		network.set_accessory("" if network.accessory == s.id else s.id)
		_click.play()
	elif s.confirm <= 0.0:
		if network.rubies < item.price:
			_notify("NOT ENOUGH RUBIES (NEED %d MORE)" % (item.price - network.rubies))
		else:
			s.confirm = CONFIRM_TIME
		_click.play()
	else:
		s.confirm = 0.0
		if network.buy(s.id, item.price):
			network.set_accessory(s.id)
			_notify("BOUGHT %s!" % item.name)
			_cash.play()
		else:
			_notify("NOT ENOUGH RUBIES")
			_click.play()
	if hand != null and hand.controller != null:
		hand.controller.trigger_haptic_pulse(&"haptic", 0.0, 0.4, 0.05, 0.0)
	_refresh()


func _flash(s: Dictionary) -> void:
	s.flash = 0.12


func _notify(text: String) -> void:
	_notice = text
	_notice_time = 4.0
	_refresh()


func _on_list_changed() -> void:
	for s in _slots:
		s.id = "?"  # rebuild the displays
	_refresh()


# --- Display -------------------------------------------------------------------

func _for_sale() -> Array[String]:
	## The accessories that are out right now, newest drops last; at most SLOTS.
	var ids: Array[String] = []
	if accessories:
		ids = accessories.available_ids()
	if ids.size() > SLOTS:
		ids = ids.slice(ids.size() - SLOTS)
	return ids


func _refresh() -> void:
	if _balance == null or network == null:
		return
	var lines := ["YOU HAVE %d RUBIES" % network.rubies]
	if _notice_time > 0.0:
		lines.append(_notice)
	elif accessories and not accessories.loaded:
		lines.append(accessories.status)
	_balance.text = "\n".join(lines)

	var ids := _for_sale()
	for k in _slots.size():
		var s: Dictionary = _slots[k]
		var id: String = ids[k] if k < ids.size() else ""
		if id != s.id:
			s.id = id
			s.confirm = 0.0
			if s.item_node:
				s.item_node.queue_free()
				s.item_node = null
			if not id.is_empty() and accessories:
				s.item_node = accessories.make_node(id)
				if s.item_node:
					s.head.add_child(s.item_node)
		s.head.visible = not id.is_empty()
		s.neck.visible = not id.is_empty()
		var btn: MeshInstance3D = s.btn_mesh
		btn.visible = not id.is_empty()
		s.btn_label.visible = not id.is_empty()
		if id.is_empty():
			s.label.text = "SOLD OUT" if k == 0 and ids.is_empty() else ""
			continue
		var item: Dictionary = accessories.get_item(id)
		var owns: bool = network.owns(id)
		var leaves := ""
		if item.until >= 0:
			leaves = "\nLEAVES IN " + accessories._countdown(item.until - accessories.now())
		s.label.text = "%s\n%s%s" % [item.name, "OWNED" if owns else "%d RUBIES" % item.price, leaves]
		var pressed: bool = s.flash > 0.0
		btn.position.y = PED_TOP + (0.005 if pressed else 0.015)
		if owns:
			s.btn_label.text = "TAKE OFF" if network.accessory == id else "WEAR"
			btn.material_override = _btn_hot_mat if pressed else _btn_owned_mat
		else:
			s.btn_label.text = "SURE?" if s.confirm > 0.0 else "BUY"
			btn.material_override = _btn_hot_mat if pressed or s.confirm > 0.0 else _btn_mat


# --- Building ------------------------------------------------------------------

func _build() -> void:
	var wood := StandardMaterial3D.new()
	wood.albedo_color = Color(0.42, 0.28, 0.18)
	var dark := StandardMaterial3D.new()
	dark.albedo_color = Color(0.16, 0.1, 0.1)
	var cloth := StandardMaterial3D.new()
	cloth.albedo_color = Color(0.6, 0.08, 0.12)
	var head_mat := StandardMaterial3D.new()
	head_mat.albedo_color = Color(0.55, 0.55, 0.58)
	_btn_mat = StandardMaterial3D.new()
	_btn_mat.albedo_color = Color(0.9, 0.15, 0.22)
	_btn_owned_mat = StandardMaterial3D.new()
	_btn_owned_mat.albedo_color = Color(0.35, 0.75, 0.4)
	_btn_hot_mat = StandardMaterial3D.new()
	_btn_hot_mat.albedo_color = Color(1.0, 0.85, 0.3)
	_btn_hot_mat.emission_enabled = true
	_btn_hot_mat.emission = Color(0.6, 0.45, 0.1)

	var width := SLOTS * SLOT_GAP + 0.2
	# Back wall with a red cloth, posts and a roof
	_solid_box(Vector3(0, 1.1, -0.45), Vector3(width, 2.2, 0.1), wood)
	_box(Vector3(0, 1.1, -0.39), Vector3(width - 0.2, 1.9, 0.02), cloth)
	_solid_box(Vector3(-width * 0.5, 1.2, 0.3), Vector3(0.12, 2.4, 0.12), wood)
	_solid_box(Vector3(width * 0.5, 1.2, 0.3), Vector3(0.12, 2.4, 0.12), wood)
	_solid_box(Vector3(0, 2.45, -0.05), Vector3(width + 0.3, 0.1, 1.0), dark)

	var title := Label3D.new()
	title.text = "RUBY SHOP"
	title.font_size = 96
	title.pixel_size = 0.004
	title.outline_size = 12
	title.modulate = Color(1.0, 0.35, 0.4)
	title.position = Vector3(0, 2.1, -0.37)
	add_child(title)
	_gem(Vector3(-1.05, 2.1, -0.32))
	_gem(Vector3(1.05, 2.1, -0.32))

	_balance = Label3D.new()
	_balance.font_size = 48
	_balance.pixel_size = 0.0035
	_balance.outline_size = 8
	_balance.modulate = Color(1.0, 0.9, 0.75)
	_balance.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	_balance.position = Vector3(0, 1.82, -0.37)
	add_child(_balance)

	for k in SLOTS:
		var x := (k - (SLOTS - 1) * 0.5) * SLOT_GAP
		_solid_box(Vector3(x, PED_TOP * 0.5, 0.0), Vector3(0.6, PED_TOP, 0.5), wood)
		# Display head (same size as a gorilla's)
		var head := Node3D.new()
		head.position = Vector3(x, PED_TOP + 0.37, -0.08)
		add_child(head)
		var hm := MeshInstance3D.new()
		var sm := SphereMesh.new()
		sm.radius = 0.13
		sm.height = 0.26
		sm.material = head_mat
		hm.mesh = sm
		head.add_child(hm)
		var neck := MeshInstance3D.new()
		var nm := CylinderMesh.new()
		nm.top_radius = 0.04
		nm.bottom_radius = 0.06
		nm.height = 0.25
		nm.material = dark
		neck.mesh = nm
		neck.position = Vector3(x, PED_TOP + 0.125, -0.08)
		add_child(neck)
		# Name and price
		var label := Label3D.new()
		label.font_size = 40
		label.pixel_size = 0.0028
		label.outline_size = 8
		label.position = Vector3(x, PED_TOP + 0.78, -0.08)
		label.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
		add_child(label)
		# Button
		var btn := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(BTN_SIZE.x, 0.03, BTN_SIZE.y)
		btn.mesh = bm
		btn.material_override = _btn_mat
		btn.position = Vector3(x, PED_TOP + 0.015, BTN_Z)
		add_child(btn)
		var bl := Label3D.new()
		bl.font_size = 64
		bl.pixel_size = 0.0011
		bl.modulate = Color(1, 1, 1)
		bl.outline_size = 10
		bl.outline_modulate = Color(0, 0, 0, 0.6)
		bl.rotation_degrees = Vector3(-90, 0, 0)
		bl.position = Vector3(0, 0.017, 0)
		btn.add_child(bl)
		_slots.append({"x": x, "head": head, "item_node": null, "label": label,
			"btn_mesh": btn, "btn_label": bl, "neck": neck, "id": "?", "confirm": 0.0, "flash": 0.0})


func _gem(pos: Vector3) -> void:
	var mi := MeshInstance3D.new()
	var m := SphereMesh.new()
	m.radius = 0.09
	m.height = 0.24
	m.radial_segments = 6
	m.rings = 2
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.9, 0.05, 0.15)
	mat.emission_enabled = true
	mat.emission = Color(0.5, 0.0, 0.05)
	mat.roughness = 0.2
	mat.metallic = 0.3
	m.material = mat
	mi.mesh = m
	mi.position = pos
	add_child(mi)


func _box(pos: Vector3, size: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var m := BoxMesh.new()
	m.size = size
	mi.mesh = m
	mi.material_override = mat
	mi.position = pos
	add_child(mi)
	return mi


func _solid_box(pos: Vector3, size: Vector3, mat: Material) -> void:
	var body := StaticBody3D.new()
	body.position = pos
	add_child(body)
	var shape := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = size
	shape.shape = bs
	body.add_child(shape)
	var mi := MeshInstance3D.new()
	var m := BoxMesh.new()
	m.size = size
	mi.mesh = m
	mi.material_override = mat
	body.add_child(mi)


func _sound(stream: AudioStream) -> AudioStreamPlayer3D:
	var p := AudioStreamPlayer3D.new()
	p.stream = stream
	p.position = Vector3(0, 1.0, 0.3)
	add_child(p)
	return p


func _make_click() -> AudioStreamWAV:
	return _wav(func(t): return (sin(TAU * 1500.0 * t) * 0.5 + randf_range(-0.4, 0.4)) * exp(-t * 150.0) * 0.8, 0.04)


func _make_cash() -> AudioStreamWAV:
	# Two bright "ding"s.
	return _wav(func(t):
		var a := sin(TAU * 1318.5 * t) * exp(-t * 9.0)
		var b := 0.0
		if t > 0.09:
			b = sin(TAU * 1760.0 * (t - 0.09)) * exp(-(t - 0.09) * 7.0)
		return (a + b) * 0.35, 0.6)


func _wav(f: Callable, seconds: float) -> AudioStreamWAV:
	var rate := 22050
	var n := int(rate * seconds)
	var data := PackedByteArray()
	data.resize(n * 2)
	for i in n:
		var v := clampf(f.call(float(i) / rate), -1.0, 1.0)
		data.encode_s16(i * 2, int(v * 32000.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = rate
	w.data = data
	return w
