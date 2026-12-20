extends CharacterBody3D
## The survivor: DbD-style third-person movement over the right shoulder.

const CharModel = preload("res://scripts/charmodel.gd")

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
var drop_t := 0.0          # pulling a pallet down
# perks
var perks: Array = []
var exh := 0.0             # exhaustion seconds left
var dance_cd := 0.0
var no_scratch := 0.0
var dash_t := 0.0
var dash_dir := Vector3.ZERO
var heal := 0.0            # Healing Instinct progress (kept)
var was_run := false
var invuln := false        # read by the host when hits land
var resil := false

func has_perk(k: String) -> bool:
	return perks.has(k)
var repairing := false
var opening := false
var peer_id := 1
var hook_idx := -1

func _ready() -> void:
	var cs := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.35
	cap.height = 1.7
	cs.shape = cap
	cs.position.y = 0.85
	add_child(cs)
	model = CharModel.new()
	add_child(model)
	model.setup("res://models/survivor.glb")
	# camera rig: pivot at head height, spring arm over the right shoulder
	pivot = Node3D.new()
	pivot.top_level = true
	add_child(pivot)
	arm = SpringArm3D.new()
	arm.spring_length = 3.4
	arm.margin = 0.3
	arm.position = Vector3(0.6, 0, 0)
	pivot.add_child(arm)
	arm.add_excluded_object(get_rid())
	cam = Camera3D.new()
	cam.fov = 75
	cam.far = 300
	cam.near = 0.05
	arm.add_child(cam)
	cam.current = true

func _unhandled_input(e: InputEvent) -> void:
	if main.pause_open:
		return
	if e is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var r: Vector2 = e.relative
		if abs(r.x) > 150 or abs(r.y) > 150:
			return  # ignore bogus mouse jumps
		yaw -= r.x * sens
		pitch = clamp(pitch + r.y * sens, -0.25, 1.1)
	if e is InputEventKey and e.pressed and not e.echo:
		var k: int = e.physical_keycode
		if k == KEY_E and has_perk("hell") and hp == 1 and state == "free" and exh <= 0.0 and not main.has_interaction():
			dash_t = 0.5
			exh = 40.0
			dash_dir = Vector3(sin(face), 0, cos(face))
			main.flash("Killers' Hell: DASH!")
		if (k == KEY_A or k == KEY_D) and state == "carried":
			var name_ := "A" if k == KEY_A else "D"
			if name_ != last_ad:
				wiggle += 0.05
			last_ad = name_

func key(k: int) -> bool:
	return not main.pause_open and Input.is_physical_key_pressed(k)

func _physics_process(dt: float) -> void:
	burst = max(0.0, burst - dt)
	drop_t = max(0.0, drop_t - dt)
	exh = max(0.0, exh - dt)
	dance_cd = max(0.0, dance_cd - dt)
	no_scratch = max(0.0, no_scratch - dt)
	dash_t = max(0.0, dash_t - dt)
	invuln = dash_t > 0.0
	resil = has_perk("resilience") and hp == 1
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
	if has_perk("sburst") and sprinting and not was_run and exh <= 0.0:
		burst = 3.0
		exh = 40.0
		main.flash("Full Sprint!")
	was_run = sprinting
	var spd := RUN if sprinting else (CROUCH if crouching else WALK)
	if burst > 0.0 and state == "free":
		spd = BURST
	if state == "down":
		spd = 0.7
	if drop_t > 0.0:
		spd = 0.6   # you commit to the drop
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
	if dash_t > 0.0 and state == "free":
		velocity.x = dash_dir.x * 8.5
		velocity.z = dash_dir.z * 8.5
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
	if moving and state in ["free", "down"] and drop_t <= 0.0:
		var ta := atan2(dir.x, dir.z)
		var d := wrapf(ta - face, -PI, PI)
		var rate := 16.0 * dt
		face += clamp(d, -rate, rate)
	model.rotation.y = face
	_animate(dt)
	_update_camera()

## Pull a pallet down: face it and play the drop animation (0.5 s).
func start_drop(at: Vector3) -> void:
	drop_t = 0.5
	face = atan2(at.x - global_position.x, at.z - global_position.z)

func start_vault(to: Vector3, dur: float, slide: bool) -> void:
	if resil:
		dur /= 1.09
	if dur < 0.5:
		if has_perk("nimble") and exh <= 0.0:
			burst = 3.36
			exh = 60.0
			main.flash("Nimble! Speed burst!")
		if has_perk("dance") and dance_cd <= 0.0:
			no_scratch = 3.36
			dance_cd = 60.0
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

func _animate(_dt: float) -> void:
	var hv := Vector2(velocity.x, velocity.z).length()
	var facing := Vector2(sin(face), cos(face))
	var back := facing.dot(Vector2(velocity.x, velocity.z)) < -0.3
	model.position = Vector3.ZERO
	model.rotation = Vector3(0, face, 0)
	match state:
		"vault":
			if vault_slide:
				model.play("slide", 1.4)
			else:
				model.play("vault", 1.0 / vault_dur, 0.05)
		"down":
			model.play("crawl", 1.0 if hv > 0.1 else 0.15)
		"lifted", "carried":
			# lying across the killer's shoulder
			model.rotation = Vector3(0, face, PI / 2)
			model.position = Vector3(0.9, 0, 0).rotated(Vector3.UP, face)
			model.play("carried", 1.0)
		"hooked":
			model.position.y = 1.2   # hanging: left shoulder on the hook
			model.play("hooked", 1.0)
		_:
			if drop_t > 0.0:
				model.play("pallet_drop", 1.0, 0.06)
			elif repairing:
				model.play("repair", 1.0)
			elif crouching:
				model.play("crouch", max(0.2, hv / 1.0) * (-1.0 if back else 1.0))
			elif hv > 3.0:
				model.play("run_hurt" if hp == 1 else "run", hv / (3.4 if hp == 1 else 3.6) * (-1.0 if back else 1.0))
			elif hv > 0.25:
				model.play("walk_hurt" if hp == 1 else "walk", hv / (1.7 if hp == 1 else 2.05) * (-1.0 if back else 1.0))
			else:
				model.play("idle", 1.0)

func _update_camera() -> void:
	var eye := 1.05 if crouching else 1.45
	pivot.global_position = global_position + Vector3(0, eye, 0)
	if state == "hooked":
		pivot.global_position.y += 1.1
	elif state in ["lifted", "carried"]:
		pivot.global_position.y += 0.4
	pivot.rotation = Vector3(-pitch, yaw, 0)
