extends RefCounted
## Punching, shared by the VR and PC players.
##
## A hand moving faster than MIN_SPEED that reaches another gorilla's head or
## body sends a hit to the server. The other player's game then knocks itself
## back. Each target can only be hit once every COOLDOWN seconds per hand.

const MIN_SPEED := 2.5      # m/s a hand must move to count as a punch
const HEAD_RADIUS := 0.22
const BODY_RADIUS := 0.26
const COOLDOWN := 0.4
const MAX_PUNCH := 8.0      # the server also caps punches at 8 m/s

signal punched(target_id: int, hand_index: int, strength: float)

var _prev: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
var _ready := [false, false]
var _cooldown := {}  # "id:hand" -> time left


func reset() -> void:
	_ready = [false, false]


## hands: world positions of the two hands this frame.
## body_velocity: how fast your whole body moves, so flying past someone
## with still arms doesn't count as a punch.
func update(hands: Array, body_velocity: Vector3, delta: float, remote: Node, network: Node) -> void:
	for key in _cooldown.keys():
		_cooldown[key] -= delta
		if _cooldown[key] <= 0.0:
			_cooldown.erase(key)
	if delta <= 0.0:
		return
	for i in 2:
		var p: Vector3 = hands[i]
		if not _ready[i]:
			_prev[i] = p
			_ready[i] = true
			continue
		var hand_vel := (p - _prev[i]) / delta
		_prev[i] = p
		var arm_vel := hand_vel - body_velocity
		var speed := arm_vel.length()
		if speed < MIN_SPEED or remote == null or network == null or network.room.is_empty():
			continue
		for id in remote.targets():
			var key := "%d:%d" % [id, i]
			if _cooldown.has(key):
				continue
			var head: Vector3 = remote.head_position(id)
			var body_center := head + Vector3(0, -0.38, 0)
			if p.distance_to(head) > HEAD_RADIUS + 0.07 and p.distance_to(body_center) > BODY_RADIUS + 0.07:
				continue
			var strength := clampf(speed * 1.3, 2.0, MAX_PUNCH)
			var dir := arm_vel.normalized()
			var v := (dir + Vector3.UP * 0.25).normalized() * strength
			network.send_hit(id, v)
			_cooldown[key] = COOLDOWN
			punched.emit(id, i, strength)
