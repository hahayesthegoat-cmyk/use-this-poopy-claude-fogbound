extends Node3D
## Fogbound: builds the Fogwood map, UI and game rules.

const PlayerScript = preload("res://scripts/player.gd")
const KillerScript = preload("res://scripts/killer.gd")
const Humanoid = preload("res://scripts/humanoid.gd")
const SkillCheck = preload("res://scripts/skillcheck.gd")

const W := 40.0
const GYMS := [[-25, -25], [20, -20], [-22, 16], [24, 22], [0, -12], [-6, 24], [31, 0], [-31, -2]]
const GENS := [[-14, -30], [30, -32], [-30, 30], [33, 12], [8, 4]]
const HOOKS := [[-18, -12], [14, -30], [-14, 34], [22, 8], [-34, 16], [4, 18], [-6, -28], [34, -14]]
const WINDOWS := [[-10, -20, 0], [16, -10, 1], [-18, 6, 1], [12, 28, 0], [-28, 24, 0], [0, 12, 0]]

class Pallet:
	var root: Node3D
	var pivot: Node3D
	var body: StaticBody3D
	var shape: CollisionShape3D
	var rot := 0
	var state := "up"   # up, falling, down, broken
	var fall := 0.0
	var by_player := false

class Gen:
	var pos: Vector3
	var prog := 0.0
	var done := false
	var lamp: MeshInstance3D

class Gate:
	var pos: Vector3
	var door: StaticBody3D
	var light: OmniLight3D
	var prog := 0.0
	var open := false

var rng := RandomNumberGenerator.new()
var nav: NavigationRegion3D
var player
var killer
var pallets: Array = []
var gens: Array = []
var gates: Array = []
var hooks: Array = []
var windows: Array = []
var taken: Array = []
var gens_left := 4
var running := false
var god := false
var repairing := false
var hook_timer := 0.0
var flash_t := 0.0
var beat_t := 0.0
var shake := 0.0

# UI
var ui: CanvasLayer
var lbl_gens: Label
var lbl_hp: Label
var lbl_hint: Label
var lbl_flash: Label
var bar: ProgressBar
var sc
var vignette: ColorRect
var vig_mat: ShaderMaterial
var menu: PanelContainer
var menu_title: Label
var menu_msg: Label
var menu_btn: Button
# audio
var heart: AudioStreamPlayer
var thud: AudioStreamPlayer

func _ready() -> void:
	rng.seed = 7
	_environment()
	nav = NavigationRegion3D.new()
	var nm := NavigationMesh.new()
	nm.geometry_parsed_geometry_type = NavigationMesh.PARSED_GEOMETRY_STATIC_COLLIDERS
	nm.agent_radius = 0.5
	nm.agent_height = 2.0
	nm.agent_max_climb = 0.3
	nm.cell_size = 0.25
	nm.cell_height = 0.25
	nav.navigation_mesh = nm
	add_child(nav)
	_build_map()
	nav.bake_navigation_mesh(false)
	_spawn_actors()
	_build_ui()
	_build_audio()
	if OS.has_environment("FOGBOUND_AUTOTEST"):
		_start()
		var tst = load("res://tests/autotest.gd").new()
		tst.main = self
		add_child(tst)

# ---------------------------------------------------------------- world

func _environment() -> void:
	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.03, 0.035, 0.05)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.35, 0.42, 0.58)
	env.ambient_light_energy = 0.45
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 1.15
	env.fog_enabled = true
	env.fog_light_color = Color(0.09, 0.11, 0.15)
	env.fog_density = 0.03
	env.volumetric_fog_enabled = true
	env.volumetric_fog_density = 0.025
	env.volumetric_fog_albedo = Color(0.55, 0.6, 0.72)
	env.volumetric_fog_length = 48.0
	env.glow_enabled = true
	env.glow_intensity = 0.9
	env.glow_bloom = 0.08
	env.ssao_enabled = true
	we.environment = env
	add_child(we)
	var moon := DirectionalLight3D.new()
	moon.light_color = Color(0.62, 0.7, 1.0)
	moon.light_energy = 0.45
	moon.shadow_enabled = true
	moon.rotation_degrees = Vector3(-50, 35, 0)
	moon.directional_shadow_max_distance = 60.0
	add_child(moon)

func _noise_tex(freq: float, normal := false, col_a := Color.BLACK, col_b := Color.WHITE) -> NoiseTexture2D:
	var n := FastNoiseLite.new()
	n.frequency = freq
	n.seed = rng.randi()
	var t := NoiseTexture2D.new()
	t.noise = n
	t.seamless = true
	t.width = 512
	t.height = 512
	if normal:
		t.as_normal_map = true
		t.bump_strength = 6.0
	else:
		var g := Gradient.new()
		g.set_color(0, col_a)
		g.set_color(1, col_b)
		t.color_ramp = g
	return t

func _mat(col: Color, rough := 0.9, metal := 0.0, tex_scale := 0.5) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.albedo_texture = _noise_tex(0.03, false, Color(0.7, 0.7, 0.7), Color(1.1, 1.1, 1.1))
	m.normal_enabled = true
	m.normal_texture = _noise_tex(0.06, true)
	m.normal_scale = 0.6
	m.roughness = rough
	m.metallic = metal
	m.uv1_triplanar = true
	m.uv1_scale = Vector3.ONE * tex_scale
	return m

var M := {}
func _materials() -> void:
	M.stone = _mat(Color(0.42, 0.4, 0.37))
	M.brick = _mat(Color(0.36, 0.25, 0.22))
	M.wood = _mat(Color(0.45, 0.32, 0.2))
	M.dark = _mat(Color(0.2, 0.15, 0.11))
	M.metal = _mat(Color(0.33, 0.36, 0.4), 0.5, 0.6)
	M.bark = _mat(Color(0.22, 0.16, 0.11))
	M.leaves = _mat(Color(0.07, 0.15, 0.09))
	M.rust = _mat(Color(0.55, 0.28, 0.15), 0.8, 0.4)
	M.rope = _mat(Color(0.6, 0.52, 0.38))

## Solid box with collision; parent = nav region so the killer paths around it.
func box(x: float, z: float, w: float, d: float, h: float, m: Material, y := 0.0, parent: Node = null) -> StaticBody3D:
	var sb := StaticBody3D.new()
	sb.position = Vector3(x, y + h / 2.0, z)
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = Vector3(w, h, d)
	cs.shape = sh
	sb.add_child(cs)
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(w, h, d)
	mi.mesh = bm
	mi.material_override = m
	sb.add_child(mi)
	(parent if parent else nav).add_child(sb)
	return sb

func mesh(m: Mesh, mat: Material, pos: Vector3, parent: Node = null) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = m
	mi.material_override = mat
	mi.position = pos
	(parent if parent else self).add_child(mi)
	return mi

func _build_map() -> void:
	_materials()
	# ground
	var g := StaticBody3D.new()
	var gcs := CollisionShape3D.new()
	var gsh := BoxShape3D.new()
	gsh.size = Vector3(100, 1, 100)
	gcs.shape = gsh
	gcs.position.y = -0.5
	g.add_child(gcs)
	var gm := _mat(Color(0.17, 0.2, 0.13), 1.0, 0.0, 0.25)
	var pm := PlaneMesh.new()
	pm.size = Vector2(100, 100)
	mesh(pm, gm, Vector3.ZERO, g)
	nav.add_child(g)
	# boundary walls with gate gaps
	_wall_x(-W, -25.0)
	_wall_x(W, 28.0)
	box(-W, 0, 1, 2 * W, 4, M.brick)
	box(W, 0, 1, 2 * W, 4, M.brick)
	for gp in [[-25.0, -W], [28.0, W]]:
		var gt := Gate.new()
		gt.pos = Vector3(gp[0], 0, gp[1])
		gt.door = box(gp[0], gp[1], 4, 0.6, 4, M.rust, 0.0, self)
		gt.light = OmniLight3D.new()
		gt.light.light_color = Color(1, 0.15, 0.15)
		gt.light.light_energy = 1.5
		gt.light.omni_range = 8
		gt.light.position = gt.pos + Vector3(0, 4.5, -1 if gp[1] > 0 else 1)
		add_child(gt.light)
		gates.append(gt)
		taken.append(gt.pos)
	# jungle gyms with pallets
	for i in GYMS.size():
		var x: float = GYMS[i][0]
		var z: float = GYMS[i][1]
		var rot := i % 2
		if rot == 1:
			box(x, z - 1.6, 6, 0.5, 2.6, M.stone)
			box(x, z + 1.6, 6, 0.5, 2.6, M.stone)
		else:
			box(x - 1.6, z, 0.5, 6, 2.6, M.stone)
			box(x + 1.6, z, 0.5, 6, 2.6, M.stone)
		_make_pallet(x, z, rot)
		taken.append(Vector3(x, 0, z))
	# windows
	for wd in WINDOWS:
		var x: float = wd[0]
		var z: float = wd[1]
		var rot: int = wd[2]
		if rot == 1:
			box(x, z - 2.6, 0.5, 3.2, 2.6, M.stone)
			box(x, z + 2.6, 0.5, 3.2, 2.6, M.stone)
			box(x, z, 0.5, 2, 0.9, M.stone)
			box(x, z, 0.5, 2, 0.5, M.stone, 2.1)
		else:
			box(x - 2.6, z, 3.2, 0.5, 2.6, M.stone)
			box(x + 2.6, z, 3.2, 0.5, 2.6, M.stone)
			box(x, z, 2, 0.5, 0.9, M.stone)
			box(x, z, 2, 0.5, 0.5, M.stone, 2.1)
		windows.append({x = x, z = z, rot = rot})
		taken.append(Vector3(x, 0, z))
	# generators
	for gp in GENS:
		var gn := Gen.new()
		gn.pos = Vector3(gp[0], 0, gp[1])
		box(gp[0], gp[1], 1.4, 1.0, 1.1, M.metal)
		var lm := SphereMesh.new()
		lm.radius = 0.18
		lm.height = 0.36
		var lmat := StandardMaterial3D.new()
		lmat.albedo_color = Color(0.2, 0.2, 0.2)
		gn.lamp = mesh(lm, lmat, gn.pos + Vector3(0, 1.9, 0))
		var pole := CylinderMesh.new()
		pole.top_radius = 0.04
		pole.bottom_radius = 0.04
		pole.height = 0.8
		mesh(pole, M.dark, gn.pos + Vector3(0, 1.5, 0))
		gens.append(gn)
		taken.append(gn.pos)
	# hooks
	for hp in HOOKS:
		var h := Node3D.new()
		h.position = Vector3(hp[0], 0, hp[1])
		add_child(h)
		var pole := CylinderMesh.new()
		pole.top_radius = 0.12
		pole.bottom_radius = 0.15
		pole.height = 3.4
		mesh(pole, M.dark, Vector3(0, 1.7, 0), h)
		var bmesh := BoxMesh.new()
		bmesh.size = Vector3(1, 0.12, 0.12)
		mesh(bmesh, M.dark, Vector3(0.45, 3.3, 0), h)
		var tor := TorusMesh.new()
		tor.inner_radius = 0.15
		tor.outer_radius = 0.24
		var hk := mesh(tor, M.rust, Vector3(0.9, 2.95, 0), h)
		hk.rotation.x = PI / 2
		box(hp[0], hp[1], 0.3, 0.3, 3.4, M.dark)
		hooks.append(h)
		taken.append(h.position)
	taken.append(Vector3(-6, 0, 32))
	taken.append(Vector3(0, 0, -34))
	# shack
	_build_shack(-6, 2)
	# trees and rocks
	var n := 0
	var tries := 0
	while n < 75 and tries < 1500:
		tries += 1
		var x := rng.randf_range(-37, 37)
		var z := rng.randf_range(-37, 37)
		var ok := true
		for o in taken:
			if Vector2(o.x - x, o.z - z).length() < 3.6:
				ok = false
				break
		if not ok:
			continue
		taken.append(Vector3(x, 0, z))
		n += 1
		if rng.randf() < 0.75:
			var h := rng.randf_range(6, 11)
			var tr := StaticBody3D.new()
			tr.position = Vector3(x, 0, z)
			var cs := CollisionShape3D.new()
			var cy := CylinderShape3D.new()
			cy.radius = 0.4
			cy.height = h
			cs.shape = cy
			cs.position.y = h / 2.0
			tr.add_child(cs)
			var trunk := CylinderMesh.new()
			trunk.top_radius = 0.25
			trunk.bottom_radius = 0.42
			trunk.height = h
			mesh(trunk, M.bark, Vector3(0, h / 2.0, 0), tr)
			for k in 3:
				var cone := CylinderMesh.new()
				cone.top_radius = 0.0
				cone.bottom_radius = 2.1 - k * 0.5
				cone.height = h * 0.38
				mesh(cone, M.leaves, Vector3(0, h * (0.45 + k * 0.2), 0), tr)
			nav.add_child(tr)
		else:
			var s := rng.randf_range(0.8, 2.0)
			box(x, z, s * 1.6, s * 1.3, s, M.stone)

func _wall_x(z: float, gx: float) -> void:
	box((-W + gx - 2) / 2.0, z, gx - 2 + W, 1, 4, M.brick)
	box((W + gx + 2) / 2.0, z, W - gx - 2, 1, 4, M.brick)

func _build_shack(x: float, z: float) -> void:
	var wood := _mat(Color(0.5, 0.42, 0.33))
	box(x, z - 2.5, 6.4, 0.4, 2.8, wood)
	box(x - 1.2, z + 2.5, 3.6, 0.4, 2.8, wood)
	box(x + 2.6, z + 2.5, 0.8, 0.4, 2.8, wood)
	box(x - 3, z - 1.65, 0.4, 1.7, 2.8, wood)
	box(x - 3, z + 1.65, 0.4, 1.7, 2.8, wood)
	box(x - 3, z, 0.4, 1.6, 0.9, wood)
	box(x + 3, z - 1.65, 0.4, 1.7, 2.8, wood)
	box(x + 3, z + 1.65, 0.4, 1.7, 2.8, wood)
	box(x + 4.3, z - 1.6, 2.2, 0.4, 2.6, wood)
	box(x + 4.3, z + 1.6, 2.2, 0.4, 2.6, wood)
	var roof := BoxMesh.new()
	roof.size = Vector3(7, 0.25, 6)
	mesh(roof, M.bark, Vector3(x, 2.92, z))
	var lamp := OmniLight3D.new()
	lamp.light_color = Color(1, 0.66, 0.38)
	lamp.light_energy = 1.2
	lamp.omni_range = 7
	lamp.position = Vector3(x, 2.3, z)
	lamp.shadow_enabled = true
	add_child(lamp)
	windows.append({x = x - 3, z = z, rot = 1})
	_make_pallet(x + 3.9, z, 1)
	taken.append(Vector3(x, 0, z))
	for o in [Vector3(x - 3, 0, z + 3), Vector3(x + 3, 0, z - 3), Vector3(x + 4, 0, z + 3)]:
		taken.append(o)

func _make_pallet(x: float, z: float, rot: int) -> void:
	var p := Pallet.new()
	p.rot = rot
	p.root = Node3D.new()
	p.root.position = Vector3(x, 0, z)
	p.root.rotation.y = PI / 2 if rot == 1 else 0.0
	add_child(p.root)
	p.pivot = Node3D.new()
	p.pivot.position = Vector3(-1.1, 0, 0)
	p.root.add_child(p.pivot)
	var planks := Node3D.new()
	planks.position = Vector3(1.1, 0.24, 0)
	planks.scale = Vector3(1.08, 2.6, 1.15)
	p.pivot.add_child(planks)
	# makeshift barricade: mismatched painted planks, rusty sheet, rope, base beam
	for zz in [-0.5, 0.0, 0.5]:
		_plank(planks, Vector3(2.6, 0.1, 0.16), Vector3(0, -0.06, zz), M.dark)
	_plank(planks, Vector3(0.34, 0.22, 1.55), Vector3(-1.18, 0.02, 0), M.dark)
	for i in 7:
		var xx := -0.85 + i * 0.31
		var r := rng.randf()
		var col := Color(0.25, 0.54, 0.57) if r < 0.25 else (Color(0.6, 0.23, 0.16) if r < 0.45 else Color(0.45, 0.33, 0.22).lightened(rng.randf() * 0.15))
		var pm := _mat(col.lerp(Color(0.54, 0.48, 0.38), 0.25))
		var pl := _plank(planks, Vector3(0.28, 0.07, rng.randf_range(1.25, 1.6)), Vector3(xx, 0.04, rng.randf_range(-0.11, 0.11)), pm)
		pl.rotation.y = rng.randf_range(-0.045, 0.045)
		_plank(planks, Vector3(0.3, 0.08, 1.4), Vector3(xx, -0.15, 0), M.dark)
	_plank(planks, Vector3(0.95, 0.02, 0.72), Vector3(0.05, 0.1, -0.18), M.rust).rotation.y = 0.12
	for rr in [0.75, -0.6, 0.35]:
		_plank(planks, Vector3(2.4, 0.03, 0.03), Vector3(0, 0.125, 0), M.rope).rotation.y = rr
	p.pivot.rotation.z = PI / 2 + 0.07
	# collider (only when dropped)
	p.body = StaticBody3D.new()
	p.shape = CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = Vector3(2.7, 0.9, 0.7)
	p.shape.shape = sh
	p.shape.position.y = 0.45
	p.shape.disabled = true
	p.body.add_child(p.shape)
	p.root.add_child(p.body)
	pallets.append(p)

func _plank(parent: Node3D, size: Vector3, pos: Vector3, m: Material) -> MeshInstance3D:
	var bm := BoxMesh.new()
	bm.size = size
	return mesh(bm, m, pos, parent)

func _spawn_actors() -> void:
	player = PlayerScript.new()
	player.main = self
	player.position = Vector3(-6, 0.1, 32)
	add_child(player)
	killer = KillerScript.new()
	killer.main = self
	killer.position = Vector3(0, 0.1, -34)
	add_child(killer)

# ---------------------------------------------------------------- UI

func _label(size: int, col := Color(0.91, 0.89, 0.85)) -> Label:
	var l := Label.new()
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", col)
	l.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.9))
	l.add_theme_constant_override("shadow_offset_y", 2)
	return l

func _build_ui() -> void:
	ui = CanvasLayer.new()
	add_child(ui)
	vignette = ColorRect.new()
	vignette.set_anchors_preset(Control.PRESET_FULL_RECT)
	vignette.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sm := ShaderMaterial.new()
	var sh := Shader.new()
	sh.code = "shader_type canvas_item; uniform float a = 0.0; void fragment(){ float d = length(UV - 0.5); COLOR = vec4(0.75, 0.02, 0.05, smoothstep(0.3, 0.75, d) * a); }"
	sm.shader = sh
	vignette.material = sm
	vig_mat = sm
	ui.add_child(vignette)
	var tl := VBoxContainer.new()
	tl.position = Vector2(18, 12)
	ui.add_child(tl)
	lbl_gens = _label(24, Color(1, 0.83, 0.35))
	lbl_hp = _label(18)
	tl.add_child(lbl_gens)
	tl.add_child(lbl_hp)
	lbl_hint = _label(20)
	lbl_hint.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	lbl_hint.position = Vector2(-300, -110)
	lbl_hint.size = Vector2(600, 30)
	lbl_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	ui.add_child(lbl_hint)
	lbl_flash = _label(26, Color(1, 0.9, 0.6))
	lbl_flash.set_anchors_preset(Control.PRESET_CENTER_TOP)
	lbl_flash.position = Vector2(-400, 70)
	lbl_flash.size = Vector2(800, 40)
	lbl_flash.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	ui.add_child(lbl_flash)
	bar = ProgressBar.new()
	bar.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	bar.position = Vector2(-150, -75)
	bar.size = Vector2(300, 14)
	bar.show_percentage = false
	bar.max_value = 1.0
	bar.visible = false
	ui.add_child(bar)
	sc = SkillCheck.new()
	sc.set_anchors_preset(Control.PRESET_CENTER)
	sc.position = Vector2(-80, -80)
	sc.size = Vector2(160, 160)
	sc.visible = false
	ui.add_child(sc)
	# start / end menu
	menu = PanelContainer.new()
	menu.set_anchors_preset(Control.PRESET_FULL_RECT)
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.03, 0.02, 0.03, 0.94)
	menu.add_theme_stylebox_override("panel", bg)
	ui.add_child(menu)
	var center := CenterContainer.new()
	menu.add_child(center)
	var vb := VBoxContainer.new()
	vb.alignment = BoxContainer.ALIGNMENT_CENTER
	vb.add_theme_constant_override("separation", 14)
	center.add_child(vb)
	menu_title = _label(84, Color(0.78, 0.06, 0.18))
	menu_title.text = "FOGBOUND"
	menu_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(menu_title)
	menu_msg = _label(18)
	menu_msg.text = "Repair 4 generators, open an exit gate and get out.\n\nWASD move · Shift sprint · C crouch · Mouse look\nE hold: repair / open gate · Space: skill checks, drop pallets, vault\nWhen you're carried: tap A and D to wiggle · Esc: free the mouse"
	menu_msg.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(menu_msg)
	menu_btn = Button.new()
	menu_btn.text = "ENTER THE FOG"
	menu_btn.add_theme_font_size_override("font_size", 26)
	menu_btn.custom_minimum_size = Vector2(320, 60)
	menu_btn.pressed.connect(_start)
	vb.add_child(menu_btn)

func _start() -> void:
	if menu_btn.text != "ENTER THE FOG":
		get_tree().reload_current_scene()
		return
	menu.visible = false
	running = true
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func flash(s: String) -> void:
	lbl_flash.text = s
	flash_t = 2.5

func _end(win: bool) -> void:
	running = false
	sc.stop()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	menu.visible = true
	menu_title.text = "ESCAPED" if win else "SACRIFICED"
	menu_title.add_theme_color_override("font_color", Color(1, 0.83, 0.35) if win else Color(0.78, 0.06, 0.18))
	menu_msg.text = "You made it out of the fog." if win else "The Entity claims another."
	menu_btn.text = "PLAY AGAIN"

# ---------------------------------------------------------------- audio

func _tone(freqs: Array, dur: float, vol: float) -> AudioStreamWAV:
	var rate := 22050
	var n := int(rate * dur)
	var data := PackedByteArray()
	data.resize(n * 2)
	for i in n:
		var tt := float(i) / rate
		var v := 0.0
		for f in freqs:
			var fr: float = f * (1.0 - tt * 1.5)
			v += sin(TAU * fr * tt)
		v *= exp(-tt * 9.0) * vol / freqs.size()
		data.encode_s16(i * 2, int(clamp(v, -1.0, 1.0) * 32000))
	var s := AudioStreamWAV.new()
	s.format = AudioStreamWAV.FORMAT_16_BITS
	s.mix_rate = rate
	s.data = data
	return s

func _build_audio() -> void:
	heart = AudioStreamPlayer.new()
	heart.stream = _tone([60.0, 45.0], 0.35, 1.0)
	add_child(heart)
	thud = AudioStreamPlayer.new()
	thud.stream = _tone([110.0, 70.0, 180.0], 0.5, 1.0)
	add_child(thud)

# ---------------------------------------------------------------- rules

func _unhandled_input(e: InputEvent) -> void:
	if e is InputEventKey and e.pressed and not e.echo:
		if e.physical_keycode == KEY_ESCAPE:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		elif e.physical_keycode == KEY_SPACE and running:
			_space()
	if e is InputEventMouseButton and e.pressed and running:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func _space() -> void:
	if sc.active:
		var r: String = sc.judge()
		sc.stop()
		var g = _near_gen()
		if r == "great":
			if g: g.prog = min(1.0, g.prog + 0.03)
			flash("GREAT skill check!")
		elif r == "miss":
			_skill_fail(g)
		return
	if player.state != "free":
		return
	# vault a dropped pallet or a window
	var v = _vaultable()
	if v != null:
		var axis := "z" if v.rot == 0 else "x"
		var pos: Vector3 = player.global_position
		var to := pos
		if axis == "z":
			to.z = v.z - sign(pos.z - v.z if pos.z != v.z else 1.0) * 1.15
		else:
			to.x = v.x - sign(pos.x - v.x if pos.x != v.x else 1.0) * 1.15
		var fast: bool = player.sprinting or player.burst > 0.0
		player.start_vault(to, 0.36 if fast else 0.95, v.get("pallet", false))
		if fast:
			_noise(player.global_position, 0.9)
		return
	# drop a standing pallet
	for p in pallets:
		if p.state == "up" and p.root.global_position.distance_to(player.global_position) < 2.3:
			p.state = "falling"
			p.fall = 0.0
			p.by_player = true
			return

func _vaultable():
	var pp: Vector3 = player.global_position
	for p in pallets:
		if p.state == "down":
			var c: Vector3 = p.root.global_position
			if _near_v(p.rot, c.x, c.z, pp):
				return {x = c.x, z = c.z, rot = p.rot, pallet = true}
	for w in windows:
		if _near_v(w.rot, w.x, w.z, pp):
			return w
	return null

func _near_v(rot: int, x: float, z: float, o: Vector3) -> bool:
	if rot == 1:
		return abs(o.z - z) < 1.2 and abs(o.x - x) < 1.4
	return abs(o.x - x) < 1.2 and abs(o.z - z) < 1.4

func _near_gen():
	for g in gens:
		if not g.done and g.pos.distance_to(player.global_position) < 1.9:
			return g
	return null

func _near_gate():
	if gens_left > 0:
		return null
	for gt in gates:
		if not gt.open and gt.pos.distance_to(player.global_position) < 3.0:
			return gt
	return null

func has_interaction() -> bool:
	return _near_gen() != null or _near_gate() != null

func _skill_fail(g) -> void:
	if g:
		g.prog = max(0.0, g.prog - 0.1)
		flash("Skill check failed! The killer heard that.")
		_noise(g.pos, 1.0)

func _noise(pos: Vector3, vol: float) -> void:
	thud.volume_db = linear_to_db(vol)
	thud.play()
	noise_at(pos, "loud")

func noise_at(pos: Vector3, _kind: String) -> void:
	if killer.state == "patrol" and killer.global_position.distance_to(pos) < 35.0:
		killer.target = pos
		killer.t = 10.0

func killer_sees() -> bool:
	if not player.state in ["free", "vault", "down"]:
		return false
	var from: Vector3 = killer.global_position + Vector3(0, 2.0, 0)
	var to: Vector3 = player.global_position + Vector3(0, 1.0 if player.crouching else 1.3, 0)
	var d := from.distance_to(to)
	var rng_: float = killer.sight * (0.55 if player.crouching else 1.0)
	if d > rng_:
		return false
	var fwd := Vector3(sin(killer.yaw), 0, cos(killer.yaw))
	var dir := (to - from)
	dir.y = 0
	if d > 4.0 and fwd.dot(dir.normalized()) < -0.2:
		return false
	var q := PhysicsRayQueryParameters3D.create(from, to)
	q.exclude = [killer.get_rid(), player.get_rid()]
	return get_world_3d().direct_space_state.intersect_ray(q).is_empty()

func patrol_point() -> Vector3:
	var open_gens := gens.filter(func(g): return not g.done)
	if open_gens.is_empty():
		return Vector3(rng.randf_range(-30, 30), 0, rng.randf_range(-30, 30))
	var g = open_gens[rng.randi() % open_gens.size()]
	return g.pos + Vector3(rng.randf_range(-3, 3), 0, rng.randf_range(-3, 3))

func far_gen(from: Vector3) -> Vector3:
	var best := Vector3(-from.x, 0, -from.z)
	var bd := 0.0
	for g in gens:
		if not g.done and g.pos.distance_to(from) > bd:
			bd = g.pos.distance_to(from)
			best = g.pos
	return best

func nearest_hook(from: Vector3) -> Node3D:
	var best: Node3D = hooks[0]
	for h in hooks:
		if h.global_position.distance_to(from) < best.global_position.distance_to(from):
			best = h
	return best

func on_hit() -> void:
	player.hp -= 1
	_noise(player.global_position, 0.9)
	if player.state == "vault":
		player.state = "free"
	if player.hp <= 0:
		player.state = "down"
		sc.stop()
		killer.state = "go_down"
		flash("You are DOWN! Crawl!")
	else:
		player.burst = 2.0
		flash("You got hit! Sprint burst!")

func release_carry() -> void:
	player.state = "free"
	player.hp = 1
	player.burst = 2.0
	var side := Vector3(cos(killer.yaw), 0, -sin(killer.yaw)) * 1.2
	player.global_position = Vector3(killer.global_position.x, 0.1, killer.global_position.z) + side
	flash("You broke free! RUN!")

func hook_player(h: Node3D) -> void:
	player.hook_stage += 1
	player.hp = 2
	if player.hook_stage >= 3:
		_end(false)
		return
	player.state = "hooked"
	player.global_position = h.global_position + Vector3(0.9, 0.1, 0)
	hook_timer = 15.0
	_noise(h.global_position, 1.0)
	flash("You were hooked!")

func break_pallet(p) -> void:
	p.state = "broken"
	p.root.visible = false
	p.shape.disabled = true
	_noise(p.root.global_position, 0.6)

func _physics_process(dt: float) -> void:
	if not running:
		return
	repairing = false
	var hint := ""
	bar.visible = false
	# hooked: a survivor bot comes for you
	if player.state == "hooked":
		hook_timer -= dt
		hint = "On the hook... a survivor is coming (%d)" % ceil(hook_timer)
		if hook_timer <= 0.0:
			player.state = "free"
			player.hp = 1
			player.burst = 2.0
			player.global_position += Vector3(1.4, 0, 0)
			flash("Unhooked! You're injured. Get away!")
	elif player.state == "down":
		hint = "You are DOWN. Crawl..."
	elif player.state == "carried":
		hint = "WIGGLE! Tap A and D: %d%%" % int(player.wiggle * 100)
	elif player.state == "free":
		var g = _near_gen()
		var gt = _near_gate()
		var e := Input.is_physical_key_pressed(KEY_E)
		if g:
			hint = "Repairing..." if e else "Hold E to repair"
			if e:
				repairing = true
				g.prog += dt / 40.0
				if not sc.active and rng.randf() < dt * 0.12:
					sc.start()
				if g.prog >= 1.0:
					g.done = true
					g.prog = 1.0
					sc.stop()
					var l := OmniLight3D.new()
					l.light_color = Color(1, 0.83, 0.35)
					l.light_energy = 2.0
					l.omni_range = 10
					l.position = g.pos + Vector3(0, 1.9, 0)
					add_child(l)
					var lm := StandardMaterial3D.new()
					lm.albedo_color = Color(1, 0.83, 0.35)
					lm.emission_enabled = true
					lm.emission = Color(1, 0.8, 0.3)
					lm.emission_energy_multiplier = 3.0
					g.lamp.material_override = lm
					gens_left -= 1
					_noise(g.pos, 1.0)
					if gens_left > 0:
						flash("Generator done! %d to go." % gens_left)
					else:
						flash("The exit gates are powered! Find one!")
						for gate in gates:
							gate.light.light_color = Color(1, 1, 1)
			bar.visible = true
			bar.value = g.prog
		elif gt:
			hint = "Opening gate..." if e else "Hold E to open the exit gate"
			if e:
				gt.prog += dt / 12.0
				if gt.prog >= 1.0:
					gt.open = true
					gt.door.queue_free()
					gt.light.light_color = Color(0.25, 1, 0.38)
					flash("The gate is open! ESCAPE!")
			bar.visible = true
			bar.value = gt.prog
		elif _vaultable() != null:
			hint = "SPACE to vault"
		else:
			for p in pallets:
				if p.state == "up" and p.root.global_position.distance_to(player.global_position) < 2.3:
					hint = "SPACE to drop pallet"
		if sc.active and not repairing:
			sc.stop()
		if sc.active and sc.angle > TAU:
			sc.stop()
			_skill_fail(g)
		if abs(player.global_position.z) > W + 1.2:
			_end(true)
			return
	# falling pallets: stun the killer if he's under it when it lands
	for p in pallets:
		if p.state == "falling":
			p.fall = min(1.0, p.fall + dt / 0.32)
			var k: float = p.fall / 0.7 if p.fall < 0.7 else 1.0
			k = k * k if p.fall < 0.7 else 1.0 - sin((p.fall - 0.7) / 0.3 * PI) * 0.08
			p.pivot.rotation.z = 0.32 + (PI / 2 + 0.07 - 0.32) * (1.0 - k)
			if p.fall >= 0.7 and p.shape.disabled:
				p.shape.disabled = false
				_noise(p.root.global_position, 1.0)
				shake = 0.35
				var kl: Vector3 = p.root.to_local(killer.global_position)
				if abs(kl.x) < 1.6 and abs(kl.z) < 1.5 and not killer.state in ["stun"]:
					killer.stun(2.5)
					var push := 1.3 if kl.z >= 0 else -1.3
					killer.global_position = p.root.to_global(Vector3(kl.x, 0, push))
					flash("STUNNED! RUN!")
				# don't trap the player inside the collider
				var pl: Vector3 = p.root.to_local(player.global_position)
				if abs(pl.x) < 1.4 and abs(pl.z) < 0.8:
					player.global_position = p.root.to_global(Vector3(pl.x, 0.1, 0.9 if pl.z >= 0 else -0.9))
			if p.fall >= 1.0:
				p.state = "down"
	# heartbeat + red vignette
	var kd: float = killer.global_position.distance_to(player.global_position)
	beat_t -= dt
	if kd < 24.0 and beat_t <= 0.0 and player.state != "hooked":
		var k := 1.0 - kd / 24.0
		heart.volume_db = linear_to_db(0.15 + k * 0.85)
		heart.play()
		beat_t = 1.1 - k * 0.7
	var va: float = 0.55 if killer.state == "chase" else max(0.0, 1.0 - kd / 24.0) * 0.3
	vig_mat.set_shader_parameter("a", va)
	# camera shake
	if shake > 0.0:
		shake -= dt
		player.cam.h_offset = randf_range(-1, 1) * shake * 0.2
		player.cam.v_offset = randf_range(-1, 1) * shake * 0.2
	else:
		player.cam.h_offset = 0
		player.cam.v_offset = 0
	# HUD
	lbl_gens.text = "Generators left: %d" % max(0, gens_left)
	lbl_hp.text = "%s · Hook stage %d / 3" % [("Healthy" if player.hp == 2 else "Injured") if player.state == "free" else player.state.capitalize(), player.hook_stage]
	flash_t -= dt
	lbl_flash.visible = flash_t > 0.0
	lbl_hint.text = hint
