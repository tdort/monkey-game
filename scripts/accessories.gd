extends Node
## Accessory drops. Downloads the drop list from the API, works out which
## accessories are out, counts down to the next ones and builds their meshes.
##
## The list lives at ServerConfig.ACCESSORIES_URL, for example
## https://api.monkeygame.cc.cd/v1/accessoriesdropdata.json:
##
##   {"version": 1, "accessories": [
##     {"id": "party_hat", "name": "Party Hat", "shape": "cone",
##      "color": "#ff4fa3", "drop_at": "2026-12-18T20:00:00Z",
##      "until": "2027-01-07T23:00:00Z",   <- "until" is optional
##      "price": 250}                      <- rubies in the shop, optional (default 250)
##   ]}
##
## Shapes: cone, top_hat, crown, sunglasses, cap, halo, bow. Times are UTC.

signal changed

const ServerConfig := preload("res://scripts/server_config.gd")
const REFRESH_SECONDS := 300.0
const SHAPES := ["cone", "top_hat", "crown", "sunglasses", "cap", "halo", "bow"]

const DEFAULT_PRICE := 250
var items: Array[Dictionary] = []   # {id, name, shape, color, drop, until, price}
var loaded := false                 # true once the list (and the server clock) came in
var status := "LOADING..."
var _clock_offset := 0.0            # server time - our clock, from the Date header
var _http: HTTPRequest
var _timer := 0.0
var url: String = ServerConfig.ACCESSORIES_URL  ## where the drop list is downloaded from


func _ready() -> void:
	_http = HTTPRequest.new()
	_http.timeout = 10.0
	add_child(_http)
	_http.request_completed.connect(_on_done)
	_fetch()


func _process(delta: float) -> void:
	_timer += delta
	if _timer >= REFRESH_SECONDS:
		_timer = 0.0
		_fetch()


func _fetch() -> void:
	if url.is_empty():
		status = "NO ACCESSORY LIST SET"
		changed.emit()
		return
	if _http.get_http_client_status() != HTTPClient.STATUS_DISCONNECTED:
		return
	_http.request(url)


func _on_done(result: int, code: int, headers: PackedStringArray, body: PackedByteArray) -> void:
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		if items.is_empty():
			status = "CAN'T LOAD ACCESSORIES"
		changed.emit()
		return
	for h in headers:
		if h.to_lower().begins_with("date:"):
			var server_now := _parse_http_date(h.substr(5).strip_edges())
			if server_now > 0:
				_clock_offset = server_now - Time.get_unix_time_from_system()
	var data = JSON.parse_string(body.get_string_from_utf8())
	if not (data is Dictionary) or not (data.get("accessories") is Array):
		status = "BAD ACCESSORY LIST"
		changed.emit()
		return
	var list: Array[Dictionary] = []
	for a in data["accessories"]:
		if not (a is Dictionary):
			continue
		var id := str(a.get("id", "")).to_lower()
		var shape := str(a.get("shape", ""))
		var drop := _parse_iso(str(a.get("drop_at", "")))
		if id.is_empty() or not SHAPES.has(shape) or drop < 0:
			continue
		var until := _parse_iso(str(a.get("until", ""))) if a.has("until") else -1.0
		list.append({
			"id": id, "name": str(a.get("name", id)).to_upper(), "shape": shape,
			"color": Color.from_string(str(a.get("color", "#ffffff")), Color.WHITE),
			"drop": drop, "until": until,
			"price": maxi(int(a.get("price", DEFAULT_PRICE)), 0),
		})
	list.sort_custom(func(x, y): return x.drop < y.drop)
	items = list
	loaded = true
	status = "OK"
	changed.emit()


# --- Queries --------------------------------------------------------------

func now() -> float:
	return Time.get_unix_time_from_system() + _clock_offset


func is_available(id: String) -> bool:
	var a := get_item(id)
	if a.is_empty():
		return false
	var t := now()
	return t >= a.drop and (a.until < 0 or t < a.until)


func available_ids() -> Array[String]:
	var out: Array[String] = []
	for a in items:
		if is_available(a.id):
			out.append(a.id)
	return out


## Today's date in UTC ("2026-12-19"), using the server's clock once it's known.
func utc_date() -> String:
	return Time.get_datetime_string_from_unix_time(int(now())).substr(0, 10)


func get_item(id: String) -> Dictionary:
	for a in items:
		if a.id == id:
			return a
	return {}


## One line per accessory for the drop board, e.g. "TOP HAT   DROPS IN 5D 20:49:12".
func board_lines() -> Array[String]:
	var out: Array[String] = []
	if items.is_empty():
		out.append(status)
		return out
	var t := now()
	for a in items:
		var when := ""
		if t < a.drop:
			when = "DROPS IN " + _countdown(a.drop - t)
		elif a.until >= 0 and t >= a.until:
			when = "GONE"
		elif a.until >= 0:
			when = "OUT NOW, LEAVES IN " + _countdown(a.until - t)
		else:
			when = "OUT NOW"
		out.append("%s  %s" % [a.name, when])
	return out


func _countdown(seconds: float) -> String:
	var s := int(ceil(seconds))
	var d := s / 86400
	var h := (s % 86400) / 3600
	var m := (s % 3600) / 60
	var sec := s % 60
	if d > 0:
		return "%dD %02d:%02d:%02d" % [d, h, m, sec]
	return "%02d:%02d:%02d" % [h, m, sec]


# --- Meshes ---------------------------------------------------------------

## Builds the accessory as a node to put on a gorilla's head (head-local space:
## the head is a sphere of radius 0.13 at the origin, face towards -Z).
func make_node(id: String) -> Node3D:
	var a := get_item(id)
	if a.is_empty():
		return null
	var root := Node3D.new()
	root.name = "Accessory"
	var mat := StandardMaterial3D.new()
	mat.albedo_color = a.color
	mat.roughness = 0.6
	var dark := StandardMaterial3D.new()
	dark.albedo_color = a.color.darkened(0.45)
	match a.shape:
		"cone":
			_cyl(root, 0.0, 0.075, 0.2, Vector3(0, 0.2, 0), mat)
			_sphere(root, 0.025, Vector3(0, 0.31, 0), dark)
		"top_hat":
			_cyl(root, 0.15, 0.15, 0.015, Vector3(0, 0.115, 0), mat)
			_cyl(root, 0.085, 0.085, 0.16, Vector3(0, 0.2, 0), mat)
			_cyl(root, 0.087, 0.087, 0.03, Vector3(0, 0.14, 0), dark)
		"crown":
			_cyl(root, 0.1, 0.1, 0.05, Vector3(0, 0.14, 0), mat)
			for k in 5:
				var ang := TAU * k / 5.0
				_cyl(root, 0.0, 0.025, 0.06, Vector3(cos(ang) * 0.085, 0.19, sin(ang) * 0.085), mat)
		"sunglasses":
			_box(root, Vector3(0.07, 0.04, 0.01), Vector3(-0.045, 0.03, -0.125), mat)
			_box(root, Vector3(0.07, 0.04, 0.01), Vector3(0.045, 0.03, -0.125), mat)
			_box(root, Vector3(0.03, 0.01, 0.01), Vector3(0, 0.04, -0.125), mat)
		"cap":
			var dome := _sphere(root, 0.135, Vector3(0, 0.04, 0), mat)
			dome.scale = Vector3(1, 0.6, 1)
			_box(root, Vector3(0.16, 0.012, 0.12), Vector3(0, 0.07, -0.15), dark)
		"halo":
			var ring := MeshInstance3D.new()
			var torus := TorusMesh.new()
			torus.inner_radius = 0.08
			torus.outer_radius = 0.1
			torus.material = mat
			ring.mesh = torus
			ring.position = Vector3(0, 0.24, 0)
			root.add_child(ring)
			mat.emission_enabled = true
			mat.emission = a.color
		"bow":
			_sphere(root, 0.025, Vector3(0, 0.13, -0.02), dark)
			var l := _sphere(root, 0.05, Vector3(-0.055, 0.13, -0.02), mat)
			l.scale = Vector3(1, 0.7, 0.5)
			var r := _sphere(root, 0.05, Vector3(0.055, 0.13, -0.02), mat)
			r.scale = Vector3(1, 0.7, 0.5)
	return root


func _cyl(parent: Node3D, top: float, bottom: float, h: float, pos: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var m := CylinderMesh.new()
	m.top_radius = top
	m.bottom_radius = bottom
	m.height = h
	m.radial_segments = 14
	m.rings = 1
	m.material = mat
	mi.mesh = m
	mi.position = pos
	parent.add_child(mi)
	return mi


func _sphere(parent: Node3D, r: float, pos: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var m := SphereMesh.new()
	m.radius = r
	m.height = r * 2.0
	m.radial_segments = 12
	m.rings = 6
	m.material = mat
	mi.mesh = m
	mi.position = pos
	parent.add_child(mi)
	return mi


func _box(parent: Node3D, size: Vector3, pos: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var m := BoxMesh.new()
	m.size = size
	m.material = mat
	mi.mesh = m
	mi.position = pos
	parent.add_child(mi)
	return mi


# --- Time parsing ---------------------------------------------------------

func _parse_iso(s: String) -> float:
	## "2026-12-31T23:00:00Z" (UTC) -> unix seconds, or -1.
	s = s.strip_edges()
	if s.length() < 19:
		return -1.0
	var d := Time.get_datetime_dict_from_datetime_string(s.substr(0, 19), false)
	if d.is_empty() or d.get("year", 0) < 2000:
		return -1.0
	var t := float(Time.get_unix_time_from_datetime_dict(d))
	# Optional offset like +01:00 (Z or nothing means UTC).
	var rest := s.substr(19)
	if rest.length() >= 6 and (rest[0] == "+" or rest[0] == "-"):
		var sign := 1.0 if rest[0] == "+" else -1.0
		t -= sign * (rest.substr(1, 2).to_int() * 3600 + rest.substr(4, 2).to_int() * 60)
	return t


func _parse_http_date(s: String) -> float:
	## "Fri, 18 Dec 2026 20:11:02 GMT" -> unix seconds, or -1.
	var parts := s.split(" ", false)
	if parts.size() < 5:
		return -1.0
	var months := ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
	var mon := months.find(parts[2]) + 1
	if mon <= 0:
		return -1.0
	var iso := "%s-%02d-%02dT%s" % [parts[3], mon, parts[1].to_int(), parts[4]]
	return _parse_iso(iso + "Z")
