extends Node
## Talks to the Monkey Game server over WebSocket.
## The computer calls join("F8V6S") / leave(); everything else is automatic.

signal status_changed(text: String)
signal room_changed(code: String)          ## "" when you leave
signal player_joined(info: Dictionary)     ## {id, name, color}
signal player_left(id: int)
signal states_received(list: Array)        ## [[id, 21 floats], ...]
signal player_updated(info: Dictionary)    ## someone changed name, colour or accessory
signal hit_received(from_id: int, v: Vector3)  ## someone punched you
signal settings_changed
signal voice_received(from_id: int, payload: PackedByteArray)  ## mu-law samples from someone talking

const PROTOCOL_VERSION := 1
const SEND_RATE := 20.0
const CONNECT_TIMEOUT := 8.0
const HEARTBEAT_INTERVAL := 5.0   # ping the server this often, so Cloudflare never sees an idle connection
const DEAD_AFTER := 15.0          # nothing heard from the server for this long = connection is dead
const MAX_REJOIN_TRIES := 10      # reconnect attempts after a drop (1, 2, 4, 8, 15, 15... s apart)
const SETTINGS_PATH := "user://settings.cfg"

enum State { OFFLINE, CONNECTING, CONNECTED, IN_ROOM }

const ServerConfig := preload("res://scripts/server_config.gd")
var server_url: String = ServerConfig.URL
var player_name := ""
var player_color := Color(0.35, 0.25, 0.2)
var accessory := ""             # worn accessory id, "" = none
var ragdoll_enabled := true     # B (VR) / F (PC) toggles ragdoll when this is on
var comfort_enabled := true     # VR: darken the edges of your view when moving fast
var mic_enabled := true         # open mic voice chat; MIC on the computer mutes
# Rubies (shop currency) and the accessories you own. Saved on this device.
const START_RUBIES := 500
const DAILY_RUBIES := 100
var rubies := START_RUBIES
var owned: Array[String] = []
var last_daily := ""            # UTC date ("2026-12-19") of the last daily reward
var mic_gain := 1.0             # your own mic volume, 0.5 - 4.0 (50% - 400%)
var state := State.OFFLINE
var my_id := -1
var room := ""
var player_count := 0
var max_players := 10
var status := "NOT CONNECTED"

var _ws := WebSocketPeer.new()
var _wanted_room := ""
var _connect_time := 0.0
var _send_timer := 0.0
var _rejoin_tries := 0
var _rejoin_timer := -1.0
var _heartbeat_timer := 0.0
var _since_rx := 0.0
var _had_room := false  # only auto-reconnect to a room we were actually in
var _player: Node  # the local Player, for sending our pose

const COLORS := [
	Color(0.35, 0.25, 0.2), Color(0.55, 0.35, 0.2), Color(0.2, 0.2, 0.2),
	Color(0.8, 0.2, 0.2), Color(0.95, 0.55, 0.1), Color(0.95, 0.85, 0.2),
	Color(0.3, 0.7, 0.25), Color(0.2, 0.55, 0.9), Color(0.55, 0.3, 0.8),
	Color(0.95, 0.5, 0.7), Color(0.9, 0.9, 0.9),
]


func _ready() -> void:
	_player = get_node_or_null("../Player")
	_load_profile()
	_ws.inbound_buffer_size = 1 << 20
	_ws.outbound_buffer_size = 1 << 18


# --- Public ---------------------------------------------------------------

func join(code: String) -> void:
	code = code.strip_edges().to_upper()
	if code.is_empty():
		_set_status("TYPE A CODE FIRST")
		return
	if server_url.is_empty():
		_set_status("NO SERVER SET")
		return
	_wanted_room = code
	_rejoin_tries = 0
	_had_room = false
	if state == State.OFFLINE:
		_open()
	elif state != State.CONNECTING:
		_send_join()


func leave() -> void:
	_wanted_room = ""
	_rejoin_timer = -1.0
	if state == State.IN_ROOM or state == State.CONNECTED:
		_send({"t": "leave"})
	_ws.close()
	_reset("NOT CONNECTED")


func set_player_name(n: String) -> void:
	player_name = n
	_save_profile()
	_send_profile()


func next_color() -> void:
	var i := 0
	for c in COLORS.size():
		if COLORS[c].is_equal_approx(player_color):
			i = c
	player_color = COLORS[(i + 1) % COLORS.size()]
	_save_profile()
	_send_profile()


# --- Rubies and the shop ---------------------------------------------------------

func owns(id: String) -> bool:
	return owned.has(id)


## Buys an accessory. Returns false if you already own it or can't afford it.
func buy(id: String, price: int) -> bool:
	if id.is_empty() or owns(id) or price < 0 or rubies < price:
		return false
	rubies -= price
	owned.append(id)
	_save_profile()
	settings_changed.emit()
	return true


## Gives the daily rubies once per UTC day. today = "YYYY-MM-DD". Returns rubies given.
func claim_daily(today: String) -> int:
	if today.is_empty() or today == last_daily:
		return 0
	last_daily = today
	rubies += DAILY_RUBIES
	_save_profile()
	settings_changed.emit()
	return DAILY_RUBIES


func set_accessory(id: String) -> void:
	accessory = id
	_save_profile()
	_send_profile()


func set_ragdoll_enabled(on: bool) -> void:
	ragdoll_enabled = on
	_save_profile()
	settings_changed.emit()


func set_comfort_enabled(on: bool) -> void:
	comfort_enabled = on
	_save_profile()
	settings_changed.emit()


func set_mic_enabled(on: bool) -> void:
	mic_enabled = on
	_save_profile()
	settings_changed.emit()


const MIC_GAIN_MIN := 0.5
const MIC_GAIN_MAX := 4.0
const MIC_GAIN_STEP := 0.5


## Turns your own microphone up or down (MIC - / MIC + on the computer).
func change_mic_gain(steps: int) -> void:
	mic_gain = clampf(snappedf(mic_gain + steps * MIC_GAIN_STEP, MIC_GAIN_STEP), MIC_GAIN_MIN, MIC_GAIN_MAX)
	_save_profile()
	settings_changed.emit()


func send_voice(packet: PackedByteArray) -> void:
	if state == State.IN_ROOM and _ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
		_ws.send(packet, WebSocketPeer.WRITE_MODE_BINARY)


func send_hit(target_id: int, v: Vector3) -> void:
	if state == State.IN_ROOM:
		_send({"t": "hit", "target": target_id, "v": [snappedf(v.x, 0.01), snappedf(v.y, 0.01), snappedf(v.z, 0.01)]})


func _send_profile() -> void:
	if state == State.IN_ROOM:
		_send({"t": "profile", "name": player_name,
			"color": [player_color.r, player_color.g, player_color.b], "acc": accessory})


# --- Connection -----------------------------------------------------------

func _open() -> void:
	_ws = WebSocketPeer.new()
	_ws.inbound_buffer_size = 1 << 20
	_ws.outbound_buffer_size = 1 << 18
	var err := _ws.connect_to_url(server_url)
	if err != OK:
		_reset("CAN'T REACH SERVER")
		return
	state = State.CONNECTING
	_connect_time = 0.0
	_set_status("CONNECTING...")


func _process(delta: float) -> void:
	if _rejoin_timer >= 0.0:
		_rejoin_timer -= delta
		if _rejoin_timer < 0.0 and not _wanted_room.is_empty():
			_open()

	if state == State.OFFLINE:
		return
	_ws.poll()
	var ws_state := _ws.get_ready_state()

	if state == State.CONNECTING:
		_connect_time += delta
		if ws_state == WebSocketPeer.STATE_OPEN:
			state = State.CONNECTED
			_since_rx = 0.0
			_heartbeat_timer = HEARTBEAT_INTERVAL
			_set_status("CONNECTED")
			_send_join()
		elif ws_state == WebSocketPeer.STATE_CLOSED or _connect_time > CONNECT_TIMEOUT:
			_ws.close()
			_connection_lost("CAN'T REACH SERVER")
			return

	if state == State.CONNECTED or state == State.IN_ROOM:
		_since_rx += delta
		if ws_state == WebSocketPeer.STATE_CLOSED:
			_connection_lost("DISCONNECTED")
			return
		if _since_rx > DEAD_AFTER:
			# The socket looks open but nothing arrives (Wi-Fi drop, Cloudflare restart).
			_ws.close()
			_connection_lost("CONNECTION LOST")
			return

	while _ws.get_available_packet_count() > 0:
		_since_rx = 0.0
		var pkt := _ws.get_packet()
		if not _ws.was_string_packet():
			# Voice: [1][sender id, 4 bytes LE][seq][mu-law samples]
			if pkt.size() > 6 and pkt[0] == 1 and state == State.IN_ROOM:
				voice_received.emit(pkt.decode_u32(1), pkt.slice(6))
			continue
		var msg = JSON.parse_string(pkt.get_string_from_utf8())
		if msg is Dictionary:
			_handle(msg)

	if state == State.CONNECTED or state == State.IN_ROOM:
		_heartbeat_timer -= delta
		if _heartbeat_timer <= 0.0:
			_heartbeat_timer = HEARTBEAT_INTERVAL
			_send({"t": "ping"})

	if state == State.IN_ROOM:
		_send_timer -= delta
		if _send_timer <= 0.0:
			_send_timer = 1.0 / SEND_RATE
			_send_pose()


func _connection_lost(text: String) -> void:
	## Drop to offline, then keep trying to get back into the room we wanted.
	_reset(text)
	if _wanted_room.is_empty() or not _had_room:
		_wanted_room = ""
		return
	if _rejoin_tries >= MAX_REJOIN_TRIES:
		_wanted_room = ""
		_set_status(text + " - TAP JOIN TO RETRY")
		return
	var delay := minf(pow(2.0, _rejoin_tries), 15.0)
	_rejoin_tries += 1
	_rejoin_timer = delay
	_set_status("RECONNECTING... (%d)" % _rejoin_tries)


func _handle(msg: Dictionary) -> void:
	match str(msg.get("t", "")):
		"hello":
			my_id = int(msg.get("id", -1))
		"joined_room":
			state = State.IN_ROOM
			room = str(msg.get("room", ""))
			my_id = int(msg.get("you", my_id))
			max_players = int(msg.get("max", 10))
			_rejoin_tries = 0
			_had_room = true
			room_changed.emit(room)
			var players: Array = msg.get("players", [])
			player_count = players.size()
			for info in players:
				if info is Dictionary and int(info.get("id", -1)) != my_id:
					player_joined.emit(info)
			_set_status(("CREATED " if msg.get("created", false) else "JOINED ") + room)
		"player_joined":
			player_count += 1
			player_joined.emit(msg.get("player", {}))
			_set_status("IN ROOM " + room)
		"player_left":
			player_count = maxi(player_count - 1, 1)
			player_left.emit(int(msg.get("id", -1)))
			_set_status("IN ROOM " + room)
		"states":
			states_received.emit(msg.get("p", []))
		"player_updated":
			player_updated.emit(msg.get("player", {}))
		"hit":
			var v: Array = msg.get("v", [0, 0, 0])
			if v.size() == 3:
				hit_received.emit(int(msg.get("from", -1)), Vector3(float(v[0]), float(v[1]), float(v[2])).limit_length(8.0))
		"left_room":
			pass
		"error":
			# Room full, bad code, etc. Nothing to stay connected for.
			_wanted_room = ""
			_ws.close()
			_reset(str(msg.get("msg", "ERROR")))


func _send_join() -> void:
	_send({
		"t": "join", "v": PROTOCOL_VERSION, "room": _wanted_room, "name": player_name,
		"color": [player_color.r, player_color.g, player_color.b], "acc": accessory,
	})
	_set_status("JOINING " + _wanted_room + "...")


func _send_pose() -> void:
	if _player == null:
		return
	var s: Array = []
	_append_pose(s, _player.get_head_pose() if _player.has_method("get_head_pose") else _player.camera.global_transform)
	for hand in _player._hands:
		_append_pose(s, hand.visual.global_transform)
	_send({"t": "state", "s": s})


func _append_pose(s: Array, t: Transform3D) -> void:
	var q := t.basis.get_rotation_quaternion()
	s.append_array([snappedf(t.origin.x, 0.001), snappedf(t.origin.y, 0.001), snappedf(t.origin.z, 0.001),
		snappedf(q.x, 0.001), snappedf(q.y, 0.001), snappedf(q.z, 0.001), snappedf(q.w, 0.001)])


func _send(msg: Dictionary) -> void:
	if _ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
		_ws.send_text(JSON.stringify(msg))


func _reset(text: String) -> void:
	var had_room := not room.is_empty()
	state = State.OFFLINE
	room = ""
	player_count = 0
	if had_room:
		room_changed.emit("")
	_set_status(text)


func _set_status(text: String) -> void:
	status = text
	status_changed.emit(text)


# --- Saved name and colour ------------------------------------------------

func _load_profile() -> void:
	var cfg := ConfigFile.new()
	cfg.load(SETTINGS_PATH)
	player_name = cfg.get_value("profile", "name", "")
	player_color = cfg.get_value("profile", "color", COLORS[randi() % COLORS.size()])
	accessory = cfg.get_value("profile", "accessory", "")
	ragdoll_enabled = cfg.get_value("settings", "ragdoll", true)
	comfort_enabled = cfg.get_value("settings", "comfort", true)
	mic_enabled = cfg.get_value("settings", "mic", true)
	mic_gain = clampf(float(cfg.get_value("settings", "mic_gain", 1.0)), MIC_GAIN_MIN, MIC_GAIN_MAX)
	if cfg.has_section_key("wallet", "rubies"):
		rubies = int(cfg.get_value("wallet", "rubies", START_RUBIES))
		owned.assign(cfg.get_value("wallet", "owned", []))
		last_daily = str(cfg.get_value("wallet", "last_daily", ""))
	else:
		# First time with the shop: keep whatever you were already wearing.
		rubies = START_RUBIES
		owned.clear()
		if not accessory.is_empty():
			owned.append(accessory)
		_save_profile()
	if player_name.is_empty():
		player_name = "MONKE%04d" % (randi() % 10000)
		_save_profile()


func _save_profile() -> void:
	var cfg := ConfigFile.new()
	cfg.load(SETTINGS_PATH)
	cfg.set_value("profile", "name", player_name)
	cfg.set_value("profile", "color", player_color)
	cfg.set_value("profile", "accessory", accessory)
	cfg.set_value("settings", "ragdoll", ragdoll_enabled)
	cfg.set_value("settings", "comfort", comfort_enabled)
	cfg.set_value("settings", "mic", mic_enabled)
	cfg.set_value("settings", "mic_gain", mic_gain)
	cfg.set_value("wallet", "rubies", rubies)
	cfg.set_value("wallet", "owned", owned)
	cfg.set_value("wallet", "last_daily", last_daily)
	cfg.save(SETTINGS_PATH)
