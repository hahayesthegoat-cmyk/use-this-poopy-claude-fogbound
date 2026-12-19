extends Node
var main
var f := 0
func esc() -> void:
	var e := InputEventKey.new()
	e.physical_keycode = KEY_ESCAPE
	e.keycode = KEY_ESCAPE
	e.pressed = true
	Input.parse_input_event(e)
	var u := e.duplicate()
	u.pressed = false
	Input.parse_input_event(u)
func _process(_dt: float) -> void:
	f += 1
	if f == 30:
		esc()
	if f == 40:
		print("PAUSE open=%s visible=%s time_scale=%.1f" % [main.pause_open, main.pause_box.visible, Engine.time_scale])
		esc()
	if f == 50:
		print("RESUME open=%s time_scale=%.1f" % [main.pause_open, Engine.time_scale])
		esc()
	if f == 60:
		main._quit_to_menu()
		print("QUIT TO MENU time_scale=%.1f" % Engine.time_scale)
