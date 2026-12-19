extends Node
## Two-instance network test. Run one copy with FOGBOUND_HOST=1 and one with FOGBOUND_JOIN=127.0.0.1.
## FOGBOUND_KILLER=ai (both survivors, AI killer) or =client (the client plays the killer).
var main
var t := 0.0
var started := false
var log_t := 0.0
var did := {}

func press(k: int, on: bool) -> void:
	var e := InputEventKey.new()
	e.physical_keycode = k
	e.keycode = k
	e.pressed = on
	Input.parse_input_event(e)

func click() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = true
	Input.parse_input_event(e)

func once(k: String) -> bool:
	if did.has(k):
		return false
	did[k] = true
	return true

func face_toward(node, target: Vector3) -> void:
	var d: Vector3 = target - node.global_position
	node.yaw = atan2(-d.x, -d.z)

func _physics_process(dt: float) -> void:
	var host := multiplayer.is_server()
	var mode := OS.get_environment("FOGBOUND_KILLER")
	if not main.running and not started:
		if host and main.players.size() == 2:
			for id in main.players:
				if id != 1 and mode == "client":
					main.killer_peer = id
			main._sync_lobby()
			main._on_start()
		return
	started = true
	t += dt
	log_t += dt
	var who := "HOST" if host else "CLIENT"
	if log_t >= 1.0:
		log_t = 0.0
		var parts := []
		for id in main.surv:
			var n = main.surv[id]
			parts.append("%s:%s hp%d (%.1f,%.1f)" % [main.players[id].name, n.state, n.hp, n.global_position.x, n.global_position.z])
		var ks: String = main.killer.state if main.killer.get("state") != null else "?"
		print("%s t=%.0f | %s | killer %s (%.1f,%.1f) | gen2 %.2f gens_left %d" % [who, t, " | ".join(parts), ks, main.killer.global_position.x, main.killer.global_position.z, main.gens[2].prog, main.gens_left])
	if mode == "ai":
		if not host:
			if t > 1 and once("w"): press(KEY_W, true)
			if t > 3 and once("gen"):
				press(KEY_W, false)
				main.me.global_position = main.gens[2].pos + Vector3(1.3, 0.2, 0)
				press(KEY_E, true)
			if t > 8 and once("e_off"): press(KEY_E, false)
		else:
			if t > 9 and once("sic"):
				var c = null
				for id in main.surv:
					if id != 1: c = main.surv[id]
				main.killer.global_position = c.global_position + Vector3(5, 0, 0)
				main.ai_tgt = c
				main.killer.state = "chase"
				main.killer.last_seen = c.global_position
			if t > 24 and once("go_unhook"):
				for id in main.surv:
					var n = main.surv[id]
					if id != 1 and n.state == "hooked":
						main.me.global_position = main.hooks[n.hook_idx].global_position + Vector3(1.6, 0.2, 0)
						main.killer.global_position = Vector3(30, 0.1, -30)
						main.killer.state = "patrol"
						press(KEY_E, true)
			if t > 27 and once("e_off"): press(KEY_E, false)
	else:
		if host:
			if t > 1 and once("gen"):
				main.me.global_position = main.gens[4].pos + Vector3(1.3, 0.2, 0)
				press(KEY_E, true)
			if t > 5 and once("e_off"): press(KEY_E, false)
		else:
			var hs = main.surv[1]
			if t > 2 and once("approach"):
				main.me.global_position = hs.global_position + Vector3(2.2, 0.1, 0)
				face_toward(main.me, hs.global_position)
			if t > 2.5 and once("hit1"): click()
			if t > 6 and once("approach2"):
				main.me.global_position = hs.global_position + Vector3(2.2, 0.1, 0)
				face_toward(main.me, hs.global_position)
			if t > 6.5 and once("hit2"): click()
			if t > 10 and once("pick"):
				main.me.global_position = hs.global_position + Vector3(1.0, 0.1, 0)
				press(KEY_SPACE, true)
				press(KEY_SPACE, false)
			if t > 12 and once("tohook"):
				var h = main.nearest_hook(main.me.global_position)
				main.me.global_position = h.global_position + Vector3(1.5, 0.1, 0)
			if t > 13 and once("hook"):
				press(KEY_E, true)
				press(KEY_E, false)
	if t > 32:
		print("%s DONE" % who)
		get_tree().quit()
