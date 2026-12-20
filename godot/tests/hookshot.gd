extends Node
var main
var f := 0
func _ready() -> void:
	main.killer.process_mode = Node.PROCESS_MODE_DISABLED
	main.killer.global_position = Vector3(30, 0, -30)
func _process(_dt: float) -> void:
	f += 1
	if f == 5:
		main.set_surv(main.me, "hooked", 2, 1, 2)
	if f > 5:
		main.me.yaw = PI - 0.5
		main.me.pitch = 0.05
	if f == 45:
		get_viewport().get_texture().get_image().save_jpg("/tmp/hookshot.jpg", 0.85)
		get_tree().quit()
