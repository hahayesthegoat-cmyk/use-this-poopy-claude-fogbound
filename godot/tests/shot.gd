extends Node
## Renders screenshots from fixed spots (FOGBOUND_SHOT=<out dir>). Needs a real renderer.
var main
var i := -1
var wait := 0
const SPOTS := [
	# player pos, yaw, pitch
	[Vector3(-6, 0.1, 30), 0.0, 0.25],      # spawn looking at map
	[Vector3(-6, 0.1, 2.5), 0.0, 0.2],      # inside the shack
	[Vector3(-25, 0.1, -21), 0.0, 0.3],     # jungle gym pallet
	[Vector3(9.5, 0.1, 6.2), 0.5, 0.45],    # generator close
	[Vector3(22, 0.1, 11), 0.3, 0.25],      # hook
]

func _ready() -> void:
	main.killer.process_mode = Node.PROCESS_MODE_DISABLED
	main.killer.global_position = Vector3(-3, 0, -3)

func _process(_dt: float) -> void:
	wait -= 1
	if wait > 0:
		return
	if i >= 0:
		var img: Image = get_viewport().get_texture().get_image()
		img.save_jpg(OS.get_environment("FOGBOUND_SHOT") + "/shot%d.jpg" % i, 0.85)
		print("saved ", i)
	i += 1
	if i >= SPOTS.size():
		get_tree().quit()
		return
	var s = SPOTS[i]
	main.me.global_position = s[0]
	main.me.yaw = s[1]
	main.me.pitch = s[2]
	wait = 40
