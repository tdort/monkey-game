extends RefCounted
## Limp-body simulation shared by the VR and PC players.
##
## While ragdolled, the gorilla stops obeying its hands or keys: the body falls,
## bounces and tumbles, and the arms dangle. Other players see the tumbling head
## and floppy hands because those poses are what we send to the server.
## In VR the player's own view never rolls or tilts (that would cause motion
## sickness); only what others see tumbles.

const ARM_LENGTH := 0.42
const BOUNCE := 0.35
const FLOOR_FRICTION := 2.5

var active := false
var tilt := Basis.IDENTITY        # how the limp body is rotated
var spin := Vector3.ZERO          # angular velocity (rad/s)
var _hand_pos: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
var _hand_prev: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]


func start(body: CharacterBody3D, head: Vector3, hands: Array) -> void:
	active = true
	tilt = Basis(Vector3.UP, body.global_rotation.y)
	spin = Vector3(randf_range(-2, 2), randf_range(-1, 1), randf_range(-2, 2))
	for i in 2:
		_hand_pos[i] = hands[i]
		_hand_prev[i] = hands[i]


func stop() -> void:
	active = false


## Moves the limp body one physics step. Call instead of normal movement.
func step_body(body: CharacterBody3D, delta: float, gravity: float) -> void:
	body.velocity.y -= gravity * delta
	var before := body.velocity
	body.floor_snap_length = 0.0
	body.move_and_slide()
	# Bounce off whatever we hit, and roll along the ground.
	for i in body.get_slide_collision_count():
		var n := body.get_slide_collision(i).get_normal()
		var into := before.dot(n)
		if into < -1.0:
			body.velocity += -n * into * BOUNCE
			spin += n.cross(before) * 0.6
	if body.is_on_floor():
		var k := clampf(FLOOR_FRICTION * delta, 0.0, 1.0)
		body.velocity.x = lerpf(body.velocity.x, 0.0, k)
		body.velocity.z = lerpf(body.velocity.z, 0.0, k)
		# Rolling: spin follows ground speed.
		var flat := Vector3(body.velocity.x, 0, body.velocity.z)
		spin = spin.lerp(Vector3.UP.cross(flat) * -3.0, clampf(4.0 * delta, 0, 1))
	spin *= exp(-0.8 * delta)
	if spin.length() > 0.001:
		tilt = (Basis(spin.normalized(), spin.length() * delta) * tilt).orthonormalized()


## Dangling arms: each hand hangs from a shoulder and swings with gravity.
func step_hands(head: Vector3, delta: float, gravity: float) -> Array[Vector3]:
	for i in 2:
		var side := -1.0 if i == 0 else 1.0
		var shoulder := head + tilt * Vector3(side * 0.2, -0.22, 0.0)
		var p := _hand_pos[i]
		var v := (p - _hand_prev[i]) * 0.97
		_hand_prev[i] = p
		p += v + Vector3.DOWN * gravity * delta * delta
		var d := p - shoulder
		if d.length() > ARM_LENGTH:
			p = shoulder + d.normalized() * ARM_LENGTH
		if p.distance_to(shoulder) > 1.5:  # after a teleport
			p = shoulder + Vector3.DOWN * ARM_LENGTH
			_hand_prev[i] = p
		_hand_pos[i] = p
	return _hand_pos


## The head pose other players see.
func head_pose(head: Vector3) -> Transform3D:
	return Transform3D(tilt, head)
