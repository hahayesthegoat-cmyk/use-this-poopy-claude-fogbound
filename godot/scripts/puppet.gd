extends Node3D
## A remote player's character (survivor or killer), smoothed between network updates.

const CharModel = preload("res://scripts/charmodel.gd")

var main
var peer_id := 0
var is_killer := false
var model
var tag: Label3D
var stain: SpotLight3D
# synced fields (same names as the local controllers, so game rules can treat them alike)
var state := "free"
var hp := 2
var hook_stage := 0
var hook_idx := -1
var velocity := Vector3.ZERO
var face := 0.0
var yaw := 0.0
var repairing := false
var opening := false
var sprinting := false
var crouching := false
var wiggle := 0.0
var resil := false
var no_scratch := 0.0
var invuln := false
var net_pos := Vector3.ZERO
var has_pos := false

func setup(path: String, killer: bool, display_name: String) -> void:
	is_killer = killer
	model = CharModel.new()
	add_child(model)
	model.setup(path)
	if killer:
		stain = SpotLight3D.new()
		stain.light_color = Color(1, 0.05, 0.05)
		stain.light_energy = 4.0
		stain.spot_range = 14.0
		stain.spot_angle = 22.0
		stain.position = Vector3(0, 2.0, 0)
		stain.rotation.x = -0.35
		add_child(stain)
	else:
		tag = Label3D.new()
		tag.text = display_name
		tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		tag.position.y = 2.15
		tag.font_size = 40
		tag.outline_size = 8
		tag.modulate = Color(0.75, 0.95, 1.0)
		tag.no_depth_test = true
		add_child(tag)

## Called from the network with the owner's latest state.
func net_update(pos: Vector3, f: float, vel: Vector3, anim: String, spd: float, flags: int, wig: float) -> void:
	net_pos = pos
	if not has_pos:
		global_position = pos
		has_pos = true
	face = f
	yaw = f
	velocity = vel
	repairing = flags & 1 != 0
	opening = flags & 2 != 0
	sprinting = flags & 4 != 0
	crouching = flags & 8 != 0
	resil = flags & 16 != 0
	no_scratch = 1.0 if flags & 32 != 0 else 0.0
	invuln = flags & 64 != 0
	wiggle = wig
	model.play(anim, spd)

func _process(dt: float) -> void:
	if state in ["lifted", "carried", "hooked"]:
		pass  # positioned by main (on the killer's shoulder / on the hook)
	elif has_pos:
		# dead-reckon with velocity, then pull toward the latest network position
		global_position += velocity * dt
		global_position = global_position.lerp(net_pos, min(1.0, dt * 10.0))
	model.rotation = Vector3(0, face, 0)
	model.position = Vector3.ZERO
	if state in ["lifted", "carried"]:
		model.rotation = Vector3(0, face, PI / 2)
		model.position = Vector3(0.9, 0, 0).rotated(Vector3.UP, face)
	elif state == "hooked":
		model.position.y = 1.2   # hanging: left shoulder on the hook
	if stain:
		stain.rotation.y = face + PI
	visible = not state in ["dead", "escaped"]
	if tag:
		tag.visible = visible
