extends Node
## Quick perk checks (FOGBOUND_PERKTEST=1).
var main
var t := 0.0
var done := {}
func once(k: String) -> bool:
	if done.has(k): return false
	done[k] = true
	return true
func press(k: int, on: bool) -> void:
	var e := InputEventKey.new()
	e.physical_keycode = k
	e.keycode = k
	e.pressed = on
	Input.parse_input_event(e)
func _ready() -> void:
	main.killer.process_mode = Node.PROCESS_MODE_DISABLED
	main.killer.global_position = Vector3(30, 0, -30)
func _physics_process(dt: float) -> void:
	t += dt
	var p = main.me
	if t > 0.3 and once("a"):
		p.perks = ["sburst", "nimble", "hell", "instinct"]
		press(KEY_W, true); press(KEY_SHIFT, true)
	if t > 0.8 and once("b"):
		print("FULL SPRINT burst=%.1f exh=%.0f" % [p.burst, p.exh])
		press(KEY_W, false); press(KEY_SHIFT, false)
		p.exh = 0.0
		p.start_vault(p.global_position + Vector3(0, 0, -1.2), 0.36, false)
		print("NIMBLE burst=%.1f exh=%.0f" % [p.burst, p.exh])
		p.exh = 0.0
		main.set_surv(p, "free", 1)
	if t > 2.0 and once("c"):
		var z0: float = p.global_position.z
		press(KEY_E, true)
		await get_tree().create_timer(0.4).timeout
		press(KEY_E, false)
		print("DASH moved=%.1f invuln_during=%s" % [abs(p.global_position.z - z0), str(p.dash_t > 0)])
		main.apply_hit(p)
		print("HIT DURING DASH hp=%d" % p.hp)
	if t > 3.0 and once("d"):
		p.heal = 0.97
		press(KEY_H, true)
	if t > 5.0 and once("e"):
		press(KEY_H, false)
		print("HEAL hp=%d heal=%.2f perkhud=%s" % [p.hp, p.heal, main.lbl_perks.text.replace("\n", " | ")])
		get_tree().quit()
