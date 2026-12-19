extends CharacterBody3D
## The survivor: DbD-style third-person movement over the right shoulder.

const Humanoid = preload("res://scripts/humanoid.gd")

const WALK := 2.26
const RUN := 4.0
const CROUCH := 1.13
const BURST := 6.0

var main
var model
var pivot: Node3D
var arm: SpringArm3D
var cam: Camera3D
var yaw := 0.0
var pitch := 0.35
var face := PI
var state := "free"        # free, vault, down, lifted, carried, hooked, dead, escaped
var hp := 2
var hook_stage := 0
var burst := 0.0
var sprinting := false
var crouching := false
var moving := false
var wiggle := 0.0
var last_ad := ""
var sens := 0.0025
var vault_t := 0.0
var vault_from := Vector3.ZERO
var vault_to := Vector3.ZERO
var vault_dur := 0.5
var vault_slide := false

func _ready() -> void:
	var cs := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.35
	cap.height = 1.7
	cs.shape = cap
	cs.position.y = 0.85
	add_child(cs)
	model = Humanoid.new()
	add_child(model)
	model.build({leg = 0.82, tor = 0.68, arm = 0.66, w = 0.5, hd = 0.3,
		top = Color(0.12, 0.48, 0.48), pants = Color(0.16, 0.2, 0.31),
		skin = Color(0.85, 0.66, 0.51), face = Color(0.85, 0.66, 0.51)})
	# camera rig: pivot at head height, spring arm over the right shoulder
	pivot = Node3D.new()
	pivot.top_level = true
	add_child(pivot)
	arm = SpringArm3D.new()
	arm.spring_length = 3.4
	arm.margin = 0.2
	arm.position = Vector3(0.6, 0, 0)
	pivot.add_child(arm)
	arm.add_excluded_object(get_rid())
	cam = Camera3D.new()
	cam.fov = 75
	cam.far = 300
	arm.add_child(cam)
	cam.current = true

func _unhandled_input(e: InputEvent) -> void:
	if e is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var r: Vector2 = e.relative
		if abs(r.x) > 150 or abs(r.y) > 150:
			return  # ignore bogus mouse jumps
		yaw -= r.x * sens
		pitch = clamp(pitch + r.y * sens, -0.25, 1.1)
	if e is InputEventKey and e.pressed and not e.echo:
		var k: int = e.physical_keycode
		if (k == KEY_A or k == KEY_D) and state == "carried":
			var name_ := "A" if k == KEY_A else "D"
			if name_ != last_ad:
				wiggle += 0.05
			last_ad = name_

func key(k: int) -> bool:
	return Input.is_physical_key_pressed(k)

func _physics_process(dt: float) -> void:
	burst = max(0.0, burst - dt)
	# only collide when actually walking/crawling (not carried, hooked or vaulting)
	var solid := state in ["free", "down"]
	collision_layer = 1 if solid else 0
	collision_mask = 1 if solid else 0
	var input := Vector2.ZERO
	if state in ["free", "down"]:
		if key(KEY_W): input.y += 1
		if key(KEY_S): input.y -= 1
		if key(KEY_A): input.x -= 1
		if key(KEY_D): input.x += 1
	var holding_e: bool = key(KEY_E) and main.has_interaction()
	sprinting = key(KEY_SHIFT) and input != Vector2.ZERO and state == "free" and not holding_e
	crouching = key(KEY_C) and not sprinting and state == "free"
	var spd := RUN if sprinting else (CROUCH if crouching else WALK)
	if burst > 0.0 and state == "free":
		spd = BURST
	if state == "down":
		spd = 0.7
	if holding_e or not state in ["free", "down"]:
		input = Vector2.ZERO
	# camera-relative direction (Godot: -Z is forward)
	var forward := Vector3(-sin(yaw), 0, -cos(yaw))
	var right := Vector3(cos(yaw), 0, -sin(yaw))
	var dir := forward * input.y + right * input.x
	moving = dir.length() > 0.01
	var target := Vector3.ZERO
	if moving:
		target = dir.normalized() * spd
	var acc: float = min(1.0, dt * (16.0 if moving else 20.0))
	velocity.x = lerp(velocity.x, target.x, acc)
	velocity.z = lerp(velocity.z, target.z, acc)
	if state == "vault":
		_do_vault(dt)
	elif state in ["free", "down"]:
		if not is_on_floor():
			velocity.y -= 20.0 * dt
		else:
			velocity.y = -0.5
		move_and_slide()
	else:
		velocity = Vector3.ZERO
	# body turns at a limited rate, so facing and moving can differ (moonwalk / swerve tech)
	if moving and state in ["free", "down"]:
		var ta := atan2(dir.x, dir.z)
		var d := wrapf(ta - face, -PI, PI)
		var rate := 16.0 * dt
		face += clamp(d, -rate, rate)
	model.rotation.y = face
	_animate(dt)
	_update_camera()

func start_vault(to: Vector3, dur: float, slide: bool) -> void:
	state = "vault"
	vault_t = 0.0
	vault_from = global_position
	vault_to = to
	vault_dur = dur
	vault_slide = slide
	face = atan2(to.x - vault_from.x, to.z - vault_from.z)

func _do_vault(dt: float) -> void:
	vault_t = min(1.0, vault_t + dt / vault_dur)
	var e := vault_t * vault_t * (3.0 - 2.0 * vault_t)
	var p := vault_from.lerp(vault_to, e)
	p.y = vault_from.y + sin(vault_t * PI) * (0.95 if vault_slide else 0.75)
	global_position = p
	if vault_t >= 1.0:
		global_position.y = vault_from.y
		state = "free"

func _animate(dt: float) -> void:
	var hv := Vector2(velocity.x, velocity.z).length()
	var facing := Vector2(sin(face), cos(face))
	var along := facing.dot(Vector2(velocity.x, velocity.z))
	model.animate(min(hv, 6.0), -dt if along < -0.3 else dt)
	model.position.y = 0.0
	match state:
		"vault":
			var u := sin(vault_t * PI)
			model.body.rotation.x = (-0.75 if vault_slide else 0.6) * u
			model.ll.rotation.x = -1.5 * u
			model.rl.rotation.x = -1.3 * u
			model.la.rotation.x = (0.9 if vault_slide else -1.4) * u
		"down":
			model.hip.position.y = 0.35
			model.hip.rotation.x = 1.35
			var t := Time.get_ticks_msec() / 200.0
			model.la.rotation.x = -2.6 + sin(t) * 0.5
			model.ra.rotation.x = -2.6 - sin(t) * 0.5
		"lifted", "carried":
			model.hip.rotation.x = 1.57
			var t2 := Time.get_ticks_msec() / 90.0
			model.la.rotation.x = sin(t2) * 0.6
			model.ra.rotation.x = -sin(t2) * 0.6
		"hooked":
			model.position.y = 0.9
			var t3 := Time.get_ticks_msec() / 200.0
			model.la.rotation.x = -2.9 + sin(t3) * 0.2
			model.ra.rotation.x = -2.9 - sin(t3) * 0.2
		_:
			if crouching:
				model.hip.position.y = model.leg_len - 0.4
				model.body.rotation.x += 0.5
				model.ll.rotation.x -= 0.8
				model.rl.rotation.x -= 0.8
			if hp == 1:
				model.body.rotation.x += 0.15
			if main and main.repairing:
				model.la.rotation.x = -1.2 + sin(Time.get_ticks_msec() / 80.0) * 0.15
				model.ra.rotation.x = model.la.rotation.x
				model.body.rotation.x = 0.35

func _update_camera() -> void:
	var eye := 1.05 if crouching else 1.45
	pivot.global_position = global_position + Vector3(0, eye, 0)
	if state == "hooked":
		pivot.global_position.y += 0.9
	pivot.rotation = Vector3(-pitch, yaw, 0)
