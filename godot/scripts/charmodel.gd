extends Node3D
## Wraps an animated GLB character: plays named animations with smooth blending.

var anim: AnimationPlayer
var current := ""

func setup(path: String) -> void:
	var scene: PackedScene = load(path)
	var inst := scene.instantiate()
	add_child(inst)
	anim = inst.find_child("AnimationPlayer", true, false)
	if anim:
		for n in anim.get_animation_list():
			var a := anim.get_animation(n)
			a.loop_mode = Animation.LOOP_LINEAR
	for m in inst.find_children("*", "MeshInstance3D", true, false):
		(m as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON

## Play `name` (blends over 0.18 s). Negative speed plays it backwards (moonwalk).
func play(name: String, speed := 1.0, blend := 0.18) -> void:
	if anim == null or not anim.has_animation(name):
		return
	if name != current:
		anim.play(name, blend)
		current = name
	anim.speed_scale = speed
