extends Node
## Headless smoke test: drives the game for a while and prints what happens.
var main
var t := 0.0
var step := 0
var log_t := 0.0

func press(k: int, on: bool) -> void:
	var e := InputEventKey.new()
	e.physical_keycode = k
	e.keycode = k
	e.pressed = on
	Input.parse_input_event(e)

func _physics_process(dt: float) -> void:
	t += dt
	log_t += dt
	var p = main.player
	var k = main.killer
	if log_t >= 1.0:
		log_t = 0.0
		print("anims: me=%s killer=%s | " % [p.model.current, k.model.current]);print("t=%.0f player=%s hp=%d pos=(%.1f,%.1f) killer=%s kd=%.1f gens_left=%d gen0=%.2f" % [t, p.state, p.hp, p.global_position.x, p.global_position.z, k.state, k.global_position.distance_to(p.global_position), main.gens_left, main.gens[2].prog])
	if step == 0 and t > 0.5:
		step = 1
		press(KEY_W, true)          # walk forward 2 s
	elif step == 1 and t > 2.5:
		step = 2
		press(KEY_W, false)
		p.global_position = main.gens[2].pos + Vector3(1.3, 0.2, 0)
		press(KEY_E, true)          # repair gen 3 for 4 s
	elif step == 2 and t > 6.5:
		step = 3
		press(KEY_E, false)
		k.global_position = p.global_position + Vector3(6, 0, 0)  # killer shows up
		k.state = "chase"
		k.last_seen = p.global_position
		k.yaw = -PI / 2
	elif step == 3 and t > 30.0:
		print("RESULT state=%s hook_stage=%d" % [p.state, p.hook_stage])
		get_tree().quit()
