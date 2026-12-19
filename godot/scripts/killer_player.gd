extends CharacterBody3D
## The killer played by a human: first-person, DbD-style.
## Mouse: look · WASD: move · Left click: lunge · Space: pick up / break pallet / vault window · E: hook (while carrying)

const CharModel = preload("res://scripts/charmodel.gd")

var main
var model
var cam: Camera3D
var stain: SpotLight3D
var yaw := 0.0
var pitch := 0.0
var face := 0.0
var state := "free"        # free, lunge, recover, stun, break, pickup, carry, hooking, vault
var t := 0.0
var cd := 0.0
var lunge_dir := Vector3.ZERO
var carrying := 0          # peer id of the survivor on the shoulder
var target_hook := -1
var break_idx := -1
var vault_from := Vector3.ZERO
var vault_to := Vector3.ZERO
var speed := 4.6
var sens := 0.0025

func _ready() -> void:
	var cs := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.45
	cap.height = 2.2
	cs.shape = cap
	cs.position.y = 1.1
	add_child(cs)
	model = CharModel.new()
	add_child(model)
	model.setup("res://models/killer.glb")
	# your own body only casts a shadow, so it doesn't block your view
	for m in model.find_children("*", "MeshInstance3D", true, false):
		(m as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	cam = Camera3D.new()
	cam.position = Vector3(0, 2.05, 0)
	cam.fov = 80
	cam.far = 300
	add_child(cam)
	cam.current = true
	stain = SpotLight3D.new()
	stain.light_color = Color(1, 0.05, 0.05)
	stain.light_energy = 3.0
	stain.spot_range = 14.0
	stain.spot_angle = 22.0
	stain.position = Vector3(0, 2.0, 0)
	add_child(stain)

func _key(k: int) -> bool:
	return not main.pause_open and Input.is_physical_key_pressed(k)

func _unhandled_input(e: InputEvent) -> void:
	if main.pause_open:
		return
	if not main.running:
		return
	if e is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var r: Vector2 = e.relative
		if abs(r.x) > 150 or abs(r.y) > 150:
			return
		if state in ["vault", "hooking", "pickup"]:
			return
		yaw -= r.x * sens
		pitch = clamp(pitch - r.y * sens, -1.2, 1.1)
	if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
		if state == "free" and cd <= 0.0:
			state = "lunge"
			t = 0.0
			lunge_dir = Vector3(-sin(yaw), 0, -cos(yaw))
	if e is InputEventKey and e.pressed and not e.echo:
		if e.physical_keycode == KEY_SPACE:
			_action()
		elif e.physical_keycode == KEY_E and state == "carry":
			var h: int = main.nearest_hook_idx(global_position, 2.4)
			if h >= 0:
				state = "hooking"
				t = 1.0
				target_hook = h

## Space: pick up a downed survivor, break a dropped pallet, or vault a window.
func _action() -> void:
	if state != "free":
		return
	var sid: int = main.downed_near(global_position, 1.8)
	if sid != 0:
		state = "pickup"
		t = 1.1
		carrying = sid
		main.req_lift.rpc_id(1, sid)
		return
	var pi: int = main.pallet_down_near(global_position, 2.4)
	if pi >= 0:
		state = "break"
		t = 1.6
		break_idx = pi
		return
	var w = main.window_near(global_position)
	if w != null:
		var axis_z: bool = w.rot == 0
		vault_from = global_position
		vault_to = global_position
		if axis_z:
			vault_to.z = w.z - sign(global_position.z - w.z if global_position.z != w.z else 1.0) * 1.3
		else:
			vault_to.x = w.x - sign(global_position.x - w.x if global_position.x != w.x else 1.0) * 1.3
		state = "vault"
		t = 0.0

func stunned(secs: float) -> void:
	carrying = 0
	state = "stun"
	t = secs

func dropped_survivor() -> void:
	carrying = 0
	if state in ["carry", "hooking", "pickup"]:
		state = "free"

func _physics_process(dt: float) -> void:
	cd = max(0.0, cd - dt)
	var input := Vector2.ZERO
	if main.running:
		if _key(KEY_W): input.y += 1
		if _key(KEY_S): input.y -= 1
		if _key(KEY_A): input.x -= 1
		if _key(KEY_D): input.x += 1
	var forward := Vector3(-sin(yaw), 0, -cos(yaw))
	var right := Vector3(cos(yaw), 0, -sin(yaw))
	var dir := forward * input.y + right * input.x
	if dir.length() > 0:
		dir = dir.normalized()
	var spd := speed
	match state:
		"lunge":
			t += dt
			var v := lunge_dir * (3.0 if t < 0.12 else 8.6)
			velocity.x = v.x
			velocity.z = v.z
			if t >= 0.12:
				var sid: int = main.survivor_in_lunge(global_position, lunge_dir)
				if sid != 0:
					main.req_hit.rpc_id(1, sid)
					state = "recover"
					cd = 2.6
					t = 0.0
			if t > 0.55 and state == "lunge":
				state = "recover"
				cd = 1.6
				t = 0.0
			dir = Vector3.ZERO
		"recover":
			spd = 0.8 if cd > 0.8 else speed
			if cd <= 0.0:
				state = "free"
		"stun", "break", "pickup", "hooking":
			spd = 0.0
			t -= dt
			if t <= 0.0:
				if state == "break":
					main.req_break.rpc_id(1, break_idx)
					state = "free"
				elif state == "pickup":
					state = "carry" if carrying != 0 else "free"
				elif state == "hooking":
					main.req_hook.rpc_id(1, carrying, target_hook)
					carrying = 0
					state = "free"
				else:
					state = "free"
		"carry":
			spd = 3.8
		"vault":
			t = min(1.0, t + dt / 1.7)
			var e := 0.0 if t < 0.35 else (t - 0.35) / 0.65
			var p := vault_from.lerp(vault_to, e)
			p.y = vault_from.y + sin(min(1.0, t / 0.9) * PI) * 0.7
			global_position = p
			if t >= 1.0:
				global_position.y = vault_from.y
				state = "free"
	if state != "lunge" and state != "vault":
		velocity.x = dir.x * spd
		velocity.z = dir.z * spd
	if state != "vault":
		velocity.y = -0.5 if is_on_floor() else velocity.y - 20.0 * dt
		move_and_slide()
	face = yaw + PI
	model.rotation.y = face
	cam.rotation = Vector3(pitch, 0, 0)
	cam.rotation.y = yaw
	stain.rotation = Vector3(-0.35, yaw, 0)
	_animate()

func _animate() -> void:
	var hv := Vector2(velocity.x, velocity.z).length()
	match state:
		"lunge":
			model.play("swing", 1.6)
		"recover":
			model.play("swing" if cd > 2.0 else "walk", 1.0)
		"stun":
			model.play("stun", 1.0)
		"break":
			model.play("break", 1.3)
		"carry", "hooking", "pickup":
			model.play("carry", max(0.3, hv / 3.0))
		_:
			if hv > 3.9:
				model.play("run", hv / 4.3)
			elif hv > 0.3:
				model.play("walk", hv / 2.45)
			else:
				model.play("idle", 1.0)
