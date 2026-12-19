extends Node
## Voice chat (open mic).
##
## Your microphone is recorded, turned into 16 kHz mono, compressed with
## mu-law (8 bits a sample, about 16 kB/s while you talk) and sent to the server
## in 40 ms packets. Nothing is sent while you are quiet. Other players' voices
## play from their gorilla's head, quieter with distance. MIC on the computer
## (or M on PC) mutes you.

const RATE := 16000
const PACKET := 640          # samples per packet (40 ms)
const TALK_LEVEL := 0.012    # RMS above this counts as talking
const HANGOVER := 0.5        # keep sending this long after you stop talking (s)
const MIC_PERMISSION := "android.permission.RECORD_AUDIO"

var talking := false
var mic_running := false

@onready var network: Node = get_node("../Network")
var _capture: AudioEffectCapture
var _mic_player: AudioStreamPlayer
var _resample_pos := 0.0
var _pending := PackedFloat32Array()
var _quiet_time := 99.0
var _seq := 0
var _decode_table := PackedFloat32Array()


func _ready() -> void:
	_decode_table.resize(256)
	for i in 256:
		_decode_table[i] = _mulaw_decode(i)
	network.voice_received.connect(_on_voice)
	if OS.get_name() == "Android" and not OS.get_granted_permissions().has(MIC_PERMISSION):
		get_tree().on_request_permissions_result.connect(_on_permission)
		OS.request_permission(MIC_PERMISSION)
	else:
		_start_mic()


func _on_permission(permission: String, granted: bool) -> void:
	if permission == MIC_PERMISSION and granted:
		_start_mic()


func _start_mic() -> void:
	if mic_running:
		return
	# A muted bus that only records, so you don't hear yourself.
	var bus := AudioServer.bus_count
	AudioServer.add_bus(bus)
	AudioServer.set_bus_name(bus, "Mic")
	AudioServer.set_bus_mute(bus, true)
	_capture = AudioEffectCapture.new()
	_capture.buffer_length = 0.5
	AudioServer.add_bus_effect(bus, _capture)
	_mic_player = AudioStreamPlayer.new()
	_mic_player.stream = AudioStreamMicrophone.new()
	_mic_player.bus = "Mic"
	add_child(_mic_player)
	_mic_player.play()
	mic_running = true


func _process(delta: float) -> void:
	if _capture == null:
		return
	var frames := _capture.get_frames_available()
	if frames == 0:
		return
	var buf := _capture.get_buffer(frames)
	var sending: bool = network.mic_enabled and not network.room.is_empty()
	if not sending:
		_pending.clear()
		talking = false
		return
	# Downmix to mono and resample to 16 kHz.
	var step := AudioServer.get_mix_rate() / RATE
	var gain: float = network.mic_gain
	for f in buf:
		_resample_pos += 1.0
		if _resample_pos >= step:
			_resample_pos -= step
			_pending.append(clampf((f.x + f.y) * 0.5 * gain, -1.0, 1.0))
	while _pending.size() >= PACKET:
		var chunk := _pending.slice(0, PACKET)
		_pending = _pending.slice(PACKET)
		_send_chunk(chunk, delta)


func _send_chunk(chunk: PackedFloat32Array, _delta: float) -> void:
	var sum := 0.0
	for s in chunk:
		sum += s * s
	var rms := sqrt(sum / chunk.size())
	if rms > TALK_LEVEL:
		_quiet_time = 0.0
	else:
		_quiet_time += float(PACKET) / RATE
	talking = _quiet_time < HANGOVER
	if not talking:
		return
	var out := PackedByteArray()
	out.resize(2 + chunk.size())
	out[0] = 1
	out[1] = _seq & 0xff
	_seq += 1
	for i in chunk.size():
		out[2 + i] = _mulaw_encode(chunk[i])
	network.send_voice(out)


func _on_voice(from_id: int, payload: PackedByteArray) -> void:
	var remote := get_node_or_null("../RemotePlayers")
	if remote == null:
		return
	var samples := PackedFloat32Array()
	samples.resize(payload.size())
	for i in payload.size():
		samples[i] = _decode_table[payload[i]]
	remote.play_voice(from_id, samples)


# --- G.711 mu-law -------------------------------------------------------------

static func _mulaw_encode(x: float) -> int:
	var s := int(clampf(x, -1.0, 1.0) * 32635.0)
	var sign := 0
	if s < 0:
		s = -s
		sign = 0x80
	s += 0x84
	var exponent := 7
	var mask := 0x4000
	while exponent > 0 and (s & mask) == 0:
		exponent -= 1
		mask >>= 1
	var mantissa := (s >> (exponent + 3)) & 0x0f
	return ~(sign | (exponent << 4) | mantissa) & 0xff


static func _mulaw_decode(u: int) -> float:
	u = ~u & 0xff
	var sign := u & 0x80
	var exponent := (u >> 4) & 0x07
	var mantissa := u & 0x0f
	var s := (((mantissa << 3) + 0x84) << exponent) - 0x84
	return (-s if sign else s) / 32768.0
