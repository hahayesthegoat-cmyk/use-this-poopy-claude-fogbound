extends CharacterBody3D
## The killer: patrols gens, chases on sight, commits to lunges you can dodge,
## carries downed survivors to a hook, breaks pallets, gets stunned.

const Humanoid = preload("res://scripts/humanoid.gd")

var main
var model
var agent: NavigationAgent3D
var stain: SpotLight3D
var state := "patrol"      # patrol, chase, lunge, recover, stun, break, go_down, pickup, carry, hooking, leave
var t := 0.0
var target := Vector3.ZERO
var last_seen := Vector3.ZERO
var lunge_dir := Vector3.ZERO
var cd := 0.0
var hook: Node3D
var break_pallet = null
var yaw := 0.0
var speed := 4.6
var sight := 16.0
var reach := 1.7

func _ready() -> void:
	var cs := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.45
	cap.height = 2.2
	cs.shape = cap
	cs.position.y = 1.1
	add_child(cs)
	model = Humanoid.new()
	add_child(model)
	model.build({leg = 1.05, tor = 1.0, arm = 1.0, w = 0.78, hd = 0.42,
		top = Color(0.14, 0.11, 0.1), pants = Color(0.09, 0.08, 0.08),
		skin = Color(0.43, 0.35, 0.3), face = Color(0.91, 0.89, 0.82)})
	# glowing eye slits on the mask
	var eye_mat := StandardMaterial3D.new()
	eye_mat.albedo_color = Color(1, 0.1, 0.1)
	eye_mat.emission_enabled = true
	eye_mat.emission = Color(1, 0.05, 0.05)
	eye_mat.emission_energy_multiplier = 4.0
	for sx in [-0.1, 0.1]:
		var e := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(0.1, 0.05, 0.02)
		e.mesh = bm
		e.material_override = eye_mat
		e.position = Vector3(sx, 0.3, 0.215)
		model.head.add_child(e)
	# cleaver
	var blade := MeshInstance3D.new()
	var bb := BoxMesh.new()
	bb.size = Vector3(0.04, 0.55, 0.32)
	blade.mesh = bb
	blade.material_override = Humanoid.mat(Color(0.75, 0.75, 0.78), 0.35, 0.8)
	blade.position = Vector3(0, -1.35, 0.2)
	model.ra.add_child(blade)
	# red stain
	stain = SpotLight3D.new()
	stain.light_color = Color(1, 0.05, 0.05)
	stain.light_energy = 4.0
	stain.spot_range = 14.0
	stain.spot_angle = 22.0
	stain.position = Vector3(0, 2.0, 0.3)
	stain.rotation.x = -0.35
	stain.rotation.y = PI
	add_child(stain)
	agent = NavigationAgent3D.new()
	agent.radius = 0.5
	agent.path_desired_distance = 0.6
	agent.target_desired_distance = 0.6
	add_child(agent)

func set_difficulty(d: Dictionary) -> void:
	speed = d.spd
	sight = d.sight
	reach = d.reach

func _physics_process(dt: float) -> void:
	if main == null or not main.running:
		return
	var p = main.player
	var kd := global_position.distance_to(p.global_position)
	cd = max(0.0, cd - dt)
	var spd := speed
	var goal = null
	match state:
		"patrol":
			spd = 3.6
			t -= dt
			if t <= 0.0 or global_position.distance_to(target) < 1.5:
				target = main.patrol_point()
				t = 15.0
			goal = target
			if main.killer_sees():
				state = "chase"
		"chase":
			if main.killer_sees():
				last_seen = p.global_position + p.velocity * 1.0
				var lead := 0.35 if kd > 3.0 else 0.0
				goal = p.global_position + p.velocity * lead
				if kd < reach + 0.75 and cd <= 0.0 and p.state in ["free", "vault"]:
					state = "lunge"
					t = 0.0
					var aim: Vector3 = p.global_position + p.velocity * 0.2 - global_position
					aim.y = 0
					lunge_dir = aim.normalized()
			else:
				goal = last_seen
				if global_position.distance_to(last_seen) < 1.2:
					state = "patrol"
					t = 0.0
			_check_pallets()
		"lunge":
			t += dt
			spd = 0.0
			var v := lunge_dir * (3.0 if t < 0.12 else 8.6)
			velocity.x = v.x
			velocity.z = v.z
			yaw = atan2(lunge_dir.x, lunge_dir.z)
			if t >= 0.12 and p.state in ["free", "vault"] and not main.god:
				var to: Vector3 = p.global_position - global_position
				to.y = 0
				if to.length() < 1.35 and lunge_dir.angle_to(to.normalized()) < 0.7:
					cd = 2.6
					state = "recover"
					t = 0.0
					main.on_hit()
			if t > 0.55 and state == "lunge":
				state = "recover"
				cd = 1.6
				t = 0.0
				if kd < 4.0:
					main.flash("He MISSED!")
		"recover":
			spd = 0.7 if cd > 0.8 else speed
			goal = p.global_position
			if cd <= 0.0:
				state = "chase"
		"stun", "break":
			spd = 0.0
			t -= dt
			if t <= 0.0:
				if state == "break" and break_pallet:
					main.break_pallet(break_pallet)
					break_pallet = null
				state = "chase" if main.killer_sees() else "patrol"
		"go_down":
			goal = p.global_position
			if kd < 1.3:
				state = "pickup"
				t = 1.1
				p.state = "lifted"
		"pickup":
			spd = 0.0
			t -= dt
			if t <= 0.0:
				state = "carry"
				p.state = "carried"
				p.wiggle = 0.0
				hook = main.nearest_hook(global_position)
				main.flash("Picked up! WIGGLE: tap A and D!")
		"carry":
			spd = 3.8
			goal = hook.global_position + Vector3(1.2, 0, 0)
			if p.wiggle >= 1.0:
				main.release_carry()
				state = "stun"
				t = 3.0
			elif global_position.distance_to(goal) < 1.3:
				state = "hooking"
				t = 1.0
		"hooking":
			spd = 0.0
			t -= dt
			if t <= 0.0:
				main.hook_player(hook)
				state = "leave"
				t = 9.0
				target = main.far_gen(global_position)
		"leave":
			spd = 4.0
			t -= dt
			goal = target
			if t <= 0.0:
				state = "patrol"
	# movement
	if state != "lunge":
		if goal != null and spd > 0.0:
			agent.target_position = goal
			var nxt := agent.get_next_path_position()
			var dir := nxt - global_position
			dir.y = 0
			if dir.length() < 0.05:
				dir = goal - global_position
				dir.y = 0
			dir = dir.normalized()
			velocity.x = dir.x * spd
			velocity.z = dir.z * spd
			if dir.length() > 0.1:
				yaw = lerp_angle(yaw, atan2(dir.x, dir.z), min(1.0, dt * 10.0))
		else:
			velocity.x = 0
			velocity.z = 0
	velocity.y = -0.5 if is_on_floor() else velocity.y - 20.0 * dt
	move_and_slide()
	model.rotation.y = yaw
	stain.rotation.y = yaw + PI
	_animate(dt)
	# carried survivor rides on the shoulder
	if p.state in ["lifted", "carried"]:
		var side := Vector3(cos(yaw), 0, -sin(yaw)) * -0.3
		p.global_position = global_position + side + Vector3(0, 1.55, 0)
		p.face = yaw + PI / 2

func _check_pallets() -> void:
	for pl in main.pallets:
		if pl.state == "down" and pl.root.global_position.distance_to(global_position) < 2.2:
			var kd := global_position.distance_to(main.player.global_position)
			if kd > 1.2:
				state = "break"
				t = 1.6
				break_pallet = pl
				main.noise_at(global_position, "break")
				return

func stun(secs := 2.5) -> void:
	if state in ["carry", "pickup"]:
		main.release_carry()
	state = "stun"
	t = secs
	cd = 0.0

func _animate(dt: float) -> void:
	var hv := Vector2(velocity.x, velocity.z).length()
	model.animate(min(hv, 6.0), dt)
	model.body.rotation.x += 0.22
	match state:
		"lunge":
			model.ra.rotation.x = -2.7 if t < 0.14 else 0.9
		"stun":
			model.body.rotation.x = -0.3
			model.la.rotation.x = -2.3
			model.ra.rotation.x = -2.3
			model.head.rotation.z = sin(Time.get_ticks_msec() / 120.0) * 0.4
		"break":
			var s := sin(Time.get_ticks_msec() / 90.0) * 0.9
			model.la.rotation.x = -1.4 + s
			model.ra.rotation.x = -1.4 - s
		"carry", "hooking", "pickup":
			model.la.rotation.x = -2.2
		_:
			model.head.rotation.z = 0.0
