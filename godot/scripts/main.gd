extends Node3D
## Fogbound: map, lobby + multiplayer, UI and game rules.
## The host is authoritative for the world (gens, gates, pallets, hits, carrying, hooks);
## each player moves their own character and sends it to everyone 20 times a second.

const PlayerScript = preload("res://scripts/player.gd")
const KillerScript = preload("res://scripts/killer.gd")
const KillerPlayerScript = preload("res://scripts/killer_player.gd")
const PuppetScript = preload("res://scripts/puppet.gd")
const SkillCheck = preload("res://scripts/skillcheck.gd")

const PORT := 24565
const MAX_CLIENTS := 4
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
var pallets: Array = []
var gens: Array = []
var gates: Array = []
var hooks: Array = []
var windows: Array = []
var taken: Array = []

# --- match / network state
var players := {}          # peer id -> {name}
var killer_peer := 0       # 0 = AI killer, otherwise the peer playing the killer
var my_name := "Survivor"
var running := false
var game_over := false
var god := false
var surv := {}             # peer id -> survivor node (my PlayerScript or a puppet)
var me                     # my controller: survivor player or killer player
var am_killer := false
var killer                 # AI killer (host), my killer, or a puppet
var gens_left := 4
var hook_t := {}           # host: peer id -> seconds left on the hook
var ai_tgt = null
var unhook_t := 0.0
var send_t := 0.0
var world_t := 0.0
var scratch_t := 0.0
var scratches: Array = []
var flash_t := 0.0
var beat_t := 0.0
var shake := 0.0

# --- UI
var ui: CanvasLayer
var lbl_gens: Label
var lbl_hp: Label
var lbl_team: Label
var lbl_hint: Label
var lbl_flash: Label
var crosshair: Label
var bar: ProgressBar
var sc
var vignette: ColorRect
var vig_mat: ShaderMaterial
var menu: PanelContainer
var menu_title: Label
var menu_msg: Label
var main_box: VBoxContainer
var lobby_box: VBoxContainer
var end_box: VBoxContainer
var name_edit: LineEdit
var ip_edit: LineEdit
var status_lbl: Label
var lobby_list: Label
var killer_pick: OptionButton
var start_btn: Button
var end_lbl: Label
var heart: AudioStreamPlayer
const CFG_PATH := "user://fogbound.cfg"
const PERKS := {
	"pathways": ["Pathways to Escape", "See pallets and windows within 24 m."],
	"nimble": ["Nimble", "After a fast vault, sprint at 150% for 3 s. Exhausted 60 s."],
	"dance": ["Dance of Deception", "After a fast vault, no scratch marks for 3 s. 60 s cooldown."],
	"resilience": ["Resilience", "While injured, repair and vault 9% faster."],
	"instinct": ["Healing Instinct", "Hold H while injured and still to heal yourself (32 s)."],
	"hell": ["2016-2018 Killers' Hell", "While injured, press E to dash, invulnerable 0.5 s. Exhausted 40 s."],
	"sburst": ["Full Sprint", "When you start sprinting, run at 150% for 3 s. Exhausted 40 s."],
}
var cfg := ConfigFile.new()
var my_perks: Array = []
var perk_btns := {}
var perks_btn: Button
var perks_box: VBoxContainer
var perks_count: Label
var settings_box: VBoxContainer
var loadout_lbl: Label
var lbl_perks: Label
var auras: Array = []
var env: Environment
var moon: DirectionalLight3D
var grass_node: MultiMeshInstance3D
var menu_cam: Camera3D
var menu_orbit := 0.0
var pause_box: PanelContainer
var pause_open := false
var pause_note: Label
var thud: AudioStreamPlayer

func _ready() -> void:
	rng.seed = 7
	cfg.load(CFG_PATH)
	for k in cfg.get_value("player", "perks", []):
		if PERKS.has(k) and my_perks.size() < 4:
			my_perks.append(k)
	_environment()
	nav = NavigationRegion3D.new()
	var nm := NavigationMesh.new()
	nm.geometry_parsed_geometry_type = NavigationMesh.PARSED_GEOMETRY_STATIC_COLLIDERS
	nm.agent_radius = 0.5
	nm.agent_height = 2.0
	nm.agent_max_climb = 0.25
	nm.cell_size = 0.25
	nm.cell_height = 0.25
	nav.navigation_mesh = nm
	add_child(nav)
	_build_map()
	nav.bake_navigation_mesh(false)
	_build_ui()
	_apply_settings()
	menu_cam = Camera3D.new()
	menu_cam.fov = 60
	add_child(menu_cam)
	menu_cam.current = true
	_menu_cam_frame(0.0)
	_build_audio()
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected)
	multiplayer.connection_failed.connect(func(): _status("Couldn't connect. Check the IP, and that the host is hosting."))
	multiplayer.server_disconnected.connect(_on_server_gone)
	# automated tests
	if OS.has_environment("FOGBOUND_SHOT"):
		_solo()
		var ts = load("res://tests/shot.gd").new()
		ts.main = self
		add_child(ts)
	elif OS.has_environment("FOGBOUND_MENUSHOT"):
		_menu_view(OS.get_environment("FOGBOUND_MENUSHOT"))
		for i in 25:
			await get_tree().process_frame
		get_viewport().get_texture().get_image().save_jpg("/tmp/menu_%s.jpg" % OS.get_environment("FOGBOUND_MENUSHOT"), 0.85)
		get_tree().quit()
	elif OS.has_environment("FOGBOUND_PAUSETEST"):
		if not get_tree().has_meta("pt_done"):
			get_tree().set_meta("pt_done", true)
			_solo()
			var tq = load("res://tests/pausetest.gd").new()
			tq.main = self
			add_child(tq)
		else:
			print("BACK IN MENU running=%s menu=%s" % [running, menu.visible])
			get_tree().quit()
	elif OS.has_environment("FOGBOUND_HOOKSHOT"):
		_solo()
		var th = load("res://tests/hookshot.gd").new()
		th.main = self
		add_child(th)
	elif OS.has_environment("FOGBOUND_PERKTEST"):
		_solo()
		var tp = load("res://tests/perktest.gd").new()
		tp.main = self
		add_child(tp)
	elif OS.has_environment("FOGBOUND_AUTOTEST"):
		_solo()
		var tst = load("res://tests/autotest.gd").new()
		tst.main = self
		add_child(tst)
	elif OS.has_environment("FOGBOUND_HOST"):
		name_edit.text = "Host"
		_host()
		var tst2 = load("res://tests/nettest.gd").new()
		tst2.main = self
		add_child(tst2)
	elif OS.has_environment("FOGBOUND_JOIN"):
		name_edit.text = "Client"
		ip_edit.text = OS.get_environment("FOGBOUND_JOIN")
		_join()
		var tst3 = load("res://tests/nettest.gd").new()
		tst3.main = self
		add_child(tst3)


# ---------------------------------------------------------------- world

func _environment() -> void:
	var we := WorldEnvironment.new()
	env = Environment.new()
	var sky := Sky.new()
	var sm := ProceduralSkyMaterial.new()
	sm.sky_top_color = Color(0.03, 0.05, 0.1)
	sm.sky_horizon_color = Color(0.2, 0.24, 0.32)
	sm.ground_horizon_color = Color(0.2, 0.24, 0.32)
	sm.ground_bottom_color = Color(0.04, 0.05, 0.07)
	sm.sun_angle_max = 8.0
	sm.sun_curve = 0.3
	sky.sky_material = sm
	env.sky = sky
	env.background_mode = Environment.BG_SKY
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.42, 0.5, 0.68)
	env.ambient_light_energy = 0.75
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.tonemap_exposure = 1.25
	env.tonemap_white = 6.0
	# misty depth fog, so distant things fade to blue-grey instead of black
	env.fog_enabled = true
	env.fog_light_color = Color(0.22, 0.26, 0.34)
	env.fog_light_energy = 1.0
	env.fog_density = 0.018
	env.fog_sky_affect = 0.6
	env.fog_aerial_perspective = 0.3
	env.volumetric_fog_enabled = true
	env.volumetric_fog_density = 0.012
	env.volumetric_fog_albedo = Color(0.7, 0.75, 0.85)
	env.volumetric_fog_length = 40.0
	env.volumetric_fog_ambient_inject = 0.4
	env.glow_enabled = true
	env.glow_intensity = 0.6
	env.glow_bloom = 0.04
	env.glow_hdr_threshold = 1.2
	env.ssao_enabled = true
	env.ssao_radius = 1.2
	env.ssao_intensity = 1.6
	env.ssil_enabled = true
	env.ssil_intensity = 0.8
	env.adjustment_enabled = true
	env.adjustment_contrast = 1.08
	env.adjustment_saturation = 0.95
	we.environment = env
	add_child(we)
	moon = DirectionalLight3D.new()
	moon.light_color = Color(0.66, 0.76, 1.0)
	moon.light_energy = 1.1
	moon.light_angular_distance = 1.2
	moon.shadow_enabled = true
	moon.shadow_opacity = 0.82
	moon.shadow_blur = 1.5
	moon.rotation_degrees = Vector3(-42, 35, 0)
	moon.directional_shadow_max_distance = 70.0
	moon.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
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

var _texcache := {}
func _tex(path: String) -> Texture2D:
	if not _texcache.has(path):
		_texcache[path] = load(path)
	return _texcache[path]

## Textured PBR material (tileable maps from tools/make_textures.py), world-space triplanar.
func _tmat(tname: String, tint := Color.WHITE, tile := 2.0, cull_off := false) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = tint
	m.albedo_texture = _tex("res://textures/%s_albedo.png" % tname)
	m.normal_enabled = true
	m.normal_texture = _tex("res://textures/%s_normal.png" % tname)
	m.normal_scale = 1.0
	m.roughness_texture = _tex("res://textures/%s_rough.png" % tname)
	m.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
	m.roughness = 1.0
	m.uv1_triplanar = true
	m.uv1_world_triplanar = true
	m.uv1_triplanar_sharpness = 4.0
	m.uv1_scale = Vector3.ONE / tile
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	if cull_off:
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m

## Painted / tinted wood (pallet planks etc.)
func _mat(col: Color, _rough := 0.9, _metal := 0.0, _tex_scale := 0.5) -> StandardMaterial3D:
	return _tmat("wood", col * 2.2, 1.2)

var M := {}
func _materials() -> void:
	M.stone = _tmat("stone", Color(1, 1, 1), 2.0)
	M.brick = _tmat("brick", Color(1, 1, 1), 2.0)
	M.wood = _tmat("wood", Color(1, 1, 1), 2.0)
	M.dark = _tmat("wood", Color(0.5, 0.45, 0.42), 1.5)
	M.metal = _tmat("metal", Color(1.5, 1.5, 1.5), 1.0)
	M.bark = _tmat("bark", Color(1, 1, 1), 1.5)
	M.leaves = _tmat("needles", Color(1, 1, 1), 1.0, true)
	M.needles = M.leaves
	M.rust = _tmat("rust", Color(1, 1, 1), 1.0)
	var rope := StandardMaterial3D.new()
	rope.albedo_color = Color(0.32, 0.27, 0.2)
	rope.roughness = 1.0
	M.rope = rope
	var bulb := StandardMaterial3D.new()
	bulb.albedo_color = Color(0.9, 0.85, 0.6)
	bulb.emission_enabled = true
	bulb.emission = Color(0.9, 0.8, 0.4)
	bulb.emission_energy_multiplier = 0.6
	M.bulb = bulb
	M.ground = _tmat("ground", Color(1, 1, 1), 6.0)

## Places a Blender prop (godot/models/props/<name>.glb) and swaps its placeholder materials for ours.
func prop(pname: String, pos: Vector3, rot_y := 0.0, scl := 1.0, parent: Node = null) -> Node3D:
	var n: Node3D = (load("res://models/props/%s.glb" % pname) as PackedScene).instantiate()
	n.position = pos
	n.rotation.y = rot_y
	n.scale = Vector3.ONE * scl
	(parent if parent else self).add_child(n)
	for mi in n.find_children("*", "MeshInstance3D", true, false):
		var msh: Mesh = mi.mesh
		for i in msh.get_surface_count():
			var sm: Material = msh.surface_get_material(i)
			var key := sm.resource_name if sm else ""
			if M.has(key):
				mi.set_surface_override_material(i, M[key])
	return n

## Invisible collider (for props whose looks come from a model).
func solid(x: float, z: float, w: float, d: float, h: float, y := 0.0, parent: Node = null) -> StaticBody3D:
	var sb := StaticBody3D.new()
	sb.position = Vector3(x, y + h / 2.0, z)
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = Vector3(w, h, d)
	cs.shape = sh
	sb.add_child(cs)
	(parent if parent else nav).add_child(sb)
	return sb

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
	var gm: Material = M.ground
	var pm := PlaneMesh.new()
	pm.size = Vector2(160, 160)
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
		solid(gp[0], gp[1], 1.4, 1.0, 1.1)
		var gry := rng.randf_range(-0.3, 0.3) + (PI if rng.randf() < 0.5 else 0.0)
		prop("generator", gn.pos, gry)
		var lm := SphereMesh.new()
		lm.radius = 0.11
		lm.height = 0.22
		var lmat := StandardMaterial3D.new()
		lmat.albedo_color = Color(0.2, 0.2, 0.2)
		gn.lamp = mesh(lm, lmat, gn.pos + Vector3(0.15, 1.86, -0.3).rotated(Vector3.UP, gry))
		gens.append(gn)
		taken.append(gn.pos)
	# hooks
	for hp in HOOKS:
		var h := Node3D.new()
		h.position = Vector3(hp[0], 0, hp[1])
		add_child(h)
		prop("hook", Vector3.ZERO, 0.0, 1.0, h)
		solid(hp[0], hp[1], 0.3, 0.3, 3.4)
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
		var r := rng.randf()
		if r < 0.78:
			if abs(x + 6) < 8.0 and abs(z - 2) < 7.0:
				continue
			var near := false
			for o in taken:
				if Vector2(o.x - x, o.z - z).length() < 4.6:
					near = true
					break
			if near:
				continue
		taken.append(Vector3(x, 0, z))
		n += 1
		if r < 0.68:
			var tr := StaticBody3D.new()
			tr.position = Vector3(x, 0, z)
			var cs := CollisionShape3D.new()
			var cy := CylinderShape3D.new()
			cy.radius = 0.4
			cy.height = 8.0
			cs.shape = cy
			cs.position.y = 4.0
			tr.add_child(cs)
			nav.add_child(tr)
			prop(["pine_a", "pine_b", "pine_c"][rng.randi() % 3], Vector3(x, 0, z), rng.randf() * TAU, rng.randf_range(0.85, 1.2))
		elif r < 0.78:
			solid(x, z, 0.7, 0.7, 6.0)
			prop(["dead_a", "dead_b"][rng.randi() % 2], Vector3(x, 0, z), rng.randf() * TAU, rng.randf_range(0.9, 1.15))
		else:
			var sc := rng.randf_range(0.7, 1.3)
			var nm: String = ["rock_a", "rock_b", "rock_c"][rng.randi() % 3]
			var ext := {"rock_a": Vector3(1.3, 1.0, 0.8), "rock_b": Vector3(1.0, 0.9, 1.0), "rock_c": Vector3(1.6, 0.8, 0.6)}[nm] as Vector3
			var ry := rng.randf() * TAU
			# collider: rough box around the rock, axis-aligned is close enough at these sizes
			var e: float = max(ext.x, ext.y) * sc * 1.6
			solid(x, z, e, e, ext.z * sc * 1.3)
			prop(nm, Vector3(x, -0.05, z), ry, sc)
	_build_grass()
	# a ring of trees outside the walls so the map edge is a forest, not a void
	for k in 70:
		var ang := k / 70.0 * TAU + rng.randf_range(-0.04, 0.04)
		var rad := rng.randf_range(44, 60)
		var p := Vector3(cos(ang) * rad, 0, sin(ang) * rad)
		p.x = clamp(p.x, -62, 62)
		p.z = clamp(p.z, -62, 62)
		prop(["pine_a", "pine_b", "pine_c"][rng.randi() % 3], p, rng.randf() * TAU, rng.randf_range(1.0, 1.4))

const GRASS_SHADER := """
shader_type spatial;
render_mode cull_disabled;
uniform vec3 tip : source_color = vec3(0.2, 0.27, 0.1);
uniform vec3 root : source_color = vec3(0.05, 0.065, 0.035);
void vertex() {
	float h = UV.y;
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float w = sin(TIME * 1.6 + wp.x * 0.7 + wp.z * 0.5) * 0.08 + sin(TIME * 3.1 + wp.x * 2.0) * 0.03;
	VERTEX.x += w * h * h;
	VERTEX.z += w * 0.6 * h * h;
}
void fragment() {
	ALBEDO = mix(root, tip, UV.y) * (0.75 + 0.5 * COLOR.r);
	ROUGHNESS = 1.0;
	SPECULAR = 0.05;
	BACKLIGHT = vec3(0.08, 0.12, 0.05);
}
"""

func _grass_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var r := RandomNumberGenerator.new()
	r.seed = 3
	for b in 14:
		var a := r.randf() * TAU
		var off := Vector3(r.randf_range(-0.18, 0.18), 0, r.randf_range(-0.18, 0.18))
		var h := r.randf_range(0.16, 0.42)
		var wdt := r.randf_range(0.018, 0.032)
		var side := Vector3(cos(a), 0, sin(a)) * wdt
		var lean := Vector3(-sin(a), 0, cos(a)) * r.randf_range(-0.12, 0.12)
		var shade := r.randf()
		var v0 := off - side
		var v1 := off + side
		var v2 := off + lean + Vector3(0, h, 0)
		st.set_color(Color(shade, 0, 0))
		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(0, 0)); st.add_vertex(v0)
		st.set_uv(Vector2(1, 0)); st.add_vertex(v1)
		st.set_uv(Vector2(0.5, 1)); st.add_vertex(v2)
	return st.commit()

func _build_grass() -> void:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = _grass_mesh()
	var pts: Array[Transform3D] = []
	var gr := RandomNumberGenerator.new()
	gr.seed = 99
	var tries := 0
	while pts.size() < 14000 and tries < 60000:
		tries += 1
		var x := gr.randf_range(-W + 0.8, W - 0.8)
		var z := gr.randf_range(-W + 0.8, W - 0.8)
		# patchy: skip some areas so there are dirt clearings
		if sin(x * 0.21) * cos(z * 0.17) + sin(x * 0.07 + z * 0.11) < -0.55:
			continue
		var ok := true
		for o in taken:
			if Vector2(o.x - x, o.z - z).length() < 1.8:
				ok = false
				break
		if ok and abs(x + 6) < 4.6 and abs(z - 2) < 3.2:
			ok = false   # not inside the shack
		if not ok:
			continue
		var t := Transform3D(Basis(Vector3.UP, gr.randf() * TAU).scaled(Vector3.ONE * gr.randf_range(0.7, 1.3)), Vector3(x, 0, z))
		pts.append(t)
	mm.instance_count = pts.size()
	for i in pts.size():
		mm.set_instance_transform(i, pts[i])
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var sm := ShaderMaterial.new()
	var sh := Shader.new()
	sh.code = GRASS_SHADER
	sm.shader = sh
	mmi.material_override = sm
	add_child(mmi)
	grass_node = mmi

func _wall_x(z: float, gx: float) -> void:
	box((-W + gx - 2) / 2.0, z, gx - 2 + W, 1, 4, M.brick)
	box((W + gx + 2) / 2.0, z, W - gx - 2, 1, 4, M.brick)

func _build_shack(x: float, z: float) -> void:
	var wood: Material = M.wood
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
	for sd in [-1, 1]:
		var roof := BoxMesh.new()
		roof.size = Vector3(7.4, 0.14, 3.6)
		var rm := mesh(roof, M.dark, Vector3(x, 3.45, z + sd * 1.55))
		rm.rotation.x = sd * 0.42
	var ridge := BoxMesh.new()
	ridge.size = Vector3(7.4, 0.2, 0.25)
	mesh(ridge, M.dark, Vector3(x, 4.15, z))
	for gx in [-3.0, 3.0]:
		# gable ends
		var gm := PrismMesh.new()
		gm.size = Vector3(5.4, 1.3, 0.3)
		var g := mesh(gm, M.wood, Vector3(x + gx, 3.45, z))
		g.rotation.y = PI / 2
	var lamp := OmniLight3D.new()
	lamp.light_color = Color(1, 0.66, 0.38)
	lamp.light_energy = 1.6
	lamp.omni_range = 8
	lamp.light_volumetric_fog_energy = 2.0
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


func _label(size: int, col := Color(0.91, 0.89, 0.85)) -> Label:
	var l := Label.new()
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", col)
	l.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.9))
	l.add_theme_constant_override("shadow_offset_y", 2)
	return l


# ---------------------------------------------------------------- UI

func _button(text: String, cb: Callable, size := 22) -> Button:
	var b := Button.new()
	b.text = text
	b.add_theme_font_size_override("font_size", size)
	b.custom_minimum_size = Vector2(200, 50)
	b.pressed.connect(cb)
	return b

func _build_ui() -> void:
	ui = CanvasLayer.new()
	add_child(ui)
	vignette = ColorRect.new()
	vignette.set_anchors_preset(Control.PRESET_FULL_RECT)
	vignette.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vig_mat = ShaderMaterial.new()
	var sh := Shader.new()
	sh.code = "shader_type canvas_item; uniform float a = 0.0; void fragment(){ float d = length(UV - 0.5); COLOR = vec4(0.75, 0.02, 0.05, smoothstep(0.42, 0.8, d) * a); }"
	vig_mat.shader = sh
	vignette.material = vig_mat
	ui.add_child(vignette)
	var tl := VBoxContainer.new()
	tl.position = Vector2(18, 12)
	ui.add_child(tl)
	lbl_gens = _label(24, Color(1, 0.83, 0.35))
	lbl_hp = _label(18)
	tl.add_child(lbl_gens)
	tl.add_child(lbl_hp)
	lbl_team = _label(17, Color(0.75, 0.95, 1.0))
	lbl_team.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	lbl_team.position = Vector2(-340, 12)
	lbl_team.size = Vector2(320, 200)
	lbl_team.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	ui.add_child(lbl_team)
	lbl_hint = _label(20)
	lbl_hint.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	lbl_hint.position = Vector2(-350, -110)
	lbl_hint.size = Vector2(700, 30)
	lbl_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	ui.add_child(lbl_hint)
	lbl_flash = _label(26, Color(1, 0.9, 0.6))
	lbl_flash.set_anchors_preset(Control.PRESET_CENTER_TOP)
	lbl_flash.position = Vector2(-450, 70)
	lbl_flash.size = Vector2(900, 40)
	lbl_flash.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	ui.add_child(lbl_flash)
	crosshair = _label(26, Color(1, 1, 1, 0.7))
	crosshair.text = "+"
	crosshair.set_anchors_preset(Control.PRESET_CENTER)
	crosshair.position = Vector2(-8, -18)
	crosshair.visible = false
	ui.add_child(crosshair)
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
	# perk HUD (bottom right)
	lbl_perks = _label(16, Color(1, 0.86, 0.45))
	lbl_perks.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	lbl_perks.position = Vector2(-380, -150)
	lbl_perks.size = Vector2(360, 140)
	lbl_perks.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	lbl_perks.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	ui.add_child(lbl_perks)
	# --- menu over the live map (orbiting camera): main / perks / settings / lobby / end views
	menu = PanelContainer.new()
	menu.set_anchors_preset(Control.PRESET_FULL_RECT)
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.02, 0.02, 0.03, 0.45)
	menu.add_theme_stylebox_override("panel", bg)
	ui.add_child(menu)
	var hb := HBoxContainer.new()
	menu.add_child(hb)
	var side := PanelContainer.new()
	var sbg := StyleBoxFlat.new()
	sbg.bg_color = Color(0.02, 0.015, 0.02, 0.86)
	sbg.border_color = Color(0.6, 0.05, 0.12, 0.8)
	sbg.border_width_right = 3
	sbg.content_margin_left = 48
	sbg.content_margin_right = 48
	sbg.content_margin_top = 24
	sbg.content_margin_bottom = 30
	side.add_theme_stylebox_override("panel", sbg)
	side.custom_minimum_size = Vector2(620, 0)
	hb.add_child(side)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 12)
	side.add_child(vb)
	menu_title = _label(70, Color(0.8, 0.07, 0.18))
	menu_title.text = "FOGBOUND"
	vb.add_child(menu_title)
	menu_msg = _label(16, Color(0.7, 0.68, 0.64))
	menu_msg.text = "Escape the fog. Or don't."
	vb.add_child(menu_msg)
	# ---- main view
	main_box = VBoxContainer.new()
	main_box.add_theme_constant_override("separation", 8)
	vb.add_child(main_box)
	name_edit = LineEdit.new()
	name_edit.placeholder_text = "Your name"
	name_edit.text = cfg.get_value("player", "name", "Survivor%d" % (randi() % 900 + 100))
	name_edit.custom_minimum_size = Vector2(500, 44)
	name_edit.add_theme_font_size_override("font_size", 20)
	name_edit.text_changed.connect(func(t): cfg.set_value("player", "name", t); _save_cfg())
	main_box.add_child(name_edit)
	main_box.add_child(_menu_button("PLAY SOLO", _solo))
	main_box.add_child(_menu_button("HOST GAME", _host))
	var row2 := HBoxContainer.new()
	row2.add_theme_constant_override("separation", 10)
	ip_edit = LineEdit.new()
	ip_edit.placeholder_text = "Host's IP address"
	ip_edit.text = cfg.get_value("player", "last_ip", "")
	ip_edit.custom_minimum_size = Vector2(290, 48)
	ip_edit.add_theme_font_size_override("font_size", 20)
	row2.add_child(ip_edit)
	var jb := _button("JOIN GAME", _join, 24)
	jb.custom_minimum_size = Vector2(200, 48)
	row2.add_child(jb)
	main_box.add_child(row2)
	perks_btn = _menu_button("PERKS", func(): _menu_view("perks"))
	main_box.add_child(perks_btn)
	main_box.add_child(_menu_button("SETTINGS", func(): _menu_view("settings")))
	main_box.add_child(_menu_button("QUIT", func(): get_tree().quit()))
	loadout_lbl = _label(16, Color(1, 0.86, 0.45))
	main_box.add_child(loadout_lbl)
	var ips := []
	for ad in IP.get_local_addresses():
		if ad.count(".") == 3 and not ad.begins_with("127.") and not ad.begins_with("169.254"):
			ips.append(ad)
	var tip := _label(13, Color(0.6, 0.58, 0.55))
	tip.text = "Hosting uses UDP port %d. Over the internet, everyone uses the same VPN app\n(Tailscale or Radmin VPN) and joins the host's VPN IP, or the host forwards the port.\nYour IPs on this PC: %s" % [PORT, ", ".join(ips) if ips.size() else "none found"]
	main_box.add_child(tip)
	# ---- perks view
	perks_box = VBoxContainer.new()
	perks_box.add_theme_constant_override("separation", 6)
	perks_box.visible = false
	vb.add_child(perks_box)
	perks_count = _label(22, Color(1, 0.86, 0.45))
	perks_box.add_child(perks_count)
	for k in PERKS:
		var pb := Button.new()
		pb.toggle_mode = true
		pb.alignment = HORIZONTAL_ALIGNMENT_LEFT
		pb.text = "%s\n%s" % [PERKS[k][0], PERKS[k][1]]
		pb.add_theme_font_size_override("font_size", 14)
		pb.custom_minimum_size = Vector2(520, 54)
		pb.button_pressed = my_perks.has(k)
		pb.toggled.connect(_on_perk_toggled.bind(k, pb))
		perks_box.add_child(pb)
		perk_btns[k] = pb
	perks_box.add_child(_menu_button("BACK", func(): _menu_view("main")))
	# ---- settings view
	settings_box = VBoxContainer.new()
	settings_box.add_theme_constant_override("separation", 10)
	settings_box.visible = false
	vb.add_child(settings_box)
	var sl := _label(18)
	sl.text = "Mouse sensitivity"
	settings_box.add_child(sl)
	var sens := HSlider.new()
	sens.min_value = 0.0006
	sens.max_value = 0.006
	sens.step = 0.0001
	sens.value = cfg.get_value("settings", "sens", 0.0025)
	sens.custom_minimum_size = Vector2(500, 30)
	sens.value_changed.connect(func(v): cfg.set_value("settings", "sens", v); _save_cfg())
	settings_box.add_child(sens)
	settings_box.add_child(_check("Grass", "grass", true))
	settings_box.add_child(_check("Volumetric fog (pretty, costs FPS)", "vfog", true))
	settings_box.add_child(_check("Soft shadows + ambient occlusion", "fx", true))
	settings_box.add_child(_check("Fullscreen", "fullscreen", false))
	var ctl := _label(15, Color(0.78, 0.76, 0.72))
	ctl.text = "SURVIVOR: WASD move · Shift sprint · C crouch · Hold E repair / open gate / unhook\nSpace: skill checks, drop pallets, vault · A/D: wiggle · H: Healing Instinct · E: dash (Killers' Hell)\nKILLER: WASD · Left click lunge · Space pick up / break pallet / vault · E hook\nEsc frees the mouse"
	settings_box.add_child(ctl)
	settings_box.add_child(_menu_button("BACK", func(): _menu_view("main")))
	# ---- lobby view
	lobby_box = VBoxContainer.new()
	lobby_box.add_theme_constant_override("separation", 10)
	lobby_box.visible = false
	vb.add_child(lobby_box)
	lobby_list = _label(22, Color(0.75, 0.95, 1.0))
	lobby_box.add_child(lobby_list)
	var krow := HBoxContainer.new()
	var kl := _label(20)
	kl.text = "Killer: "
	krow.add_child(kl)
	killer_pick = OptionButton.new()
	killer_pick.add_theme_font_size_override("font_size", 20)
	killer_pick.custom_minimum_size = Vector2(300, 44)
	killer_pick.item_selected.connect(_on_killer_pick)
	krow.add_child(killer_pick)
	lobby_box.add_child(krow)
	start_btn = _menu_button("START MATCH", _on_start)
	lobby_box.add_child(start_btn)
	lobby_box.add_child(_menu_button("PERKS", func(): _menu_view("perks")))
	lobby_box.add_child(_menu_button("LEAVE", _leave))
	# ---- end view
	end_box = VBoxContainer.new()
	end_box.visible = false
	vb.add_child(end_box)
	end_lbl = _label(20)
	end_box.add_child(end_lbl)
	end_box.add_child(_menu_button("BACK TO MENU", _leave))
	status_lbl = _label(18, Color(1, 0.7, 0.4))
	vb.add_child(status_lbl)
	_refresh_perks()
	# ---- pause menu (Esc in a match)
	pause_box = PanelContainer.new()
	pause_box.set_anchors_preset(Control.PRESET_FULL_RECT)
	var pbg := StyleBoxFlat.new()
	pbg.bg_color = Color(0.02, 0.01, 0.02, 0.72)
	pause_box.add_theme_stylebox_override("panel", pbg)
	pause_box.visible = false
	ui.add_child(pause_box)
	var pc := CenterContainer.new()
	pause_box.add_child(pc)
	var pv := VBoxContainer.new()
	pv.add_theme_constant_override("separation", 10)
	pc.add_child(pv)
	var pt := _label(64, Color(0.8, 0.07, 0.18))
	pt.text = "PAUSED"
	pt.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	pv.add_child(pt)
	pause_note = _label(16, Color(0.75, 0.72, 0.68))
	pause_note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	pv.add_child(pause_note)
	pv.add_child(_menu_button("RESUME", func(): _set_pause(false)))
	var psl := _label(16)
	psl.text = "Mouse sensitivity"
	pv.add_child(psl)
	var ps := HSlider.new()
	ps.min_value = 0.0006
	ps.max_value = 0.006
	ps.step = 0.0001
	ps.value = cfg.get_value("settings", "sens", 0.0025)
	ps.custom_minimum_size = Vector2(500, 26)
	ps.value_changed.connect(func(v): cfg.set_value("settings", "sens", v); _save_cfg())
	pv.add_child(ps)
	pv.add_child(_check("Grass", "grass", true))
	pv.add_child(_check("Volumetric fog", "vfog", true))
	pv.add_child(_check("Fullscreen", "fullscreen", false))
	pv.add_child(_menu_button("QUIT TO MENU", _quit_to_menu))
	pv.add_child(_menu_button("QUIT TO DESKTOP", func(): get_tree().quit()))

func _menu_button(text: String, cb: Callable) -> Button:
	var b := _button(text, cb, 24)
	b.custom_minimum_size = Vector2(500, 48)
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	return b

func _check(text: String, key: String, def: bool) -> CheckBox:
	var c := CheckBox.new()
	c.text = text
	c.add_theme_font_size_override("font_size", 18)
	c.button_pressed = cfg.get_value("settings", key, def)
	c.toggled.connect(func(on): cfg.set_value("settings", key, on); _save_cfg(); _apply_settings())
	return c

var menu_from := "main"
func _menu_view(v: String) -> void:
	if v == "perks" or v == "settings":
		menu_from = "lobby" if lobby_box.visible else "main"
	elif v == "main" and menu_from == "lobby":
		v = "lobby"
		menu_from = "main"
	main_box.visible = v == "main"
	perks_box.visible = v == "perks"
	settings_box.visible = v == "settings"
	lobby_box.visible = v == "lobby"
	end_box.visible = v == "end"
	_refresh_perks()

func _on_perk_toggled(on: bool, k: String, b: Button) -> void:
	if on and not my_perks.has(k):
		if my_perks.size() >= 4:
			b.set_pressed_no_signal(false)
			_status("You can only bring 4 perks.")
			return
		my_perks.append(k)
	elif not on:
		my_perks.erase(k)
	_status("")
	cfg.set_value("player", "perks", my_perks)
	_save_cfg()
	_refresh_perks()

func _refresh_perks() -> void:
	perks_count.text = "PERKS: %d / 4 picked" % my_perks.size()
	for k in perk_btns:
		var b: Button = perk_btns[k]
		b.set_pressed_no_signal(my_perks.has(k))
		b.modulate = Color(1, 0.88, 0.5) if my_perks.has(k) else Color(1, 1, 1)
	var names := []
	for k in my_perks:
		names.append(PERKS[k][0])
	loadout_lbl.text = "Loadout: " + (", ".join(names) if names.size() else "no perks (pick some in PERKS)")
	perks_btn.text = "PERKS (%d/4)" % my_perks.size()

func _save_cfg() -> void:
	cfg.save(CFG_PATH)

func _apply_settings() -> void:
	if grass_node:
		grass_node.visible = cfg.get_value("settings", "grass", true)
	if env:
		env.volumetric_fog_enabled = cfg.get_value("settings", "vfog", true)
		var fx: bool = cfg.get_value("settings", "fx", true)
		env.ssao_enabled = fx
		env.ssil_enabled = fx
	if moon:
		moon.light_angular_distance = 1.2 if cfg.get_value("settings", "fx", true) else 0.0
	if not OS.has_environment("FOGBOUND_SHOT") and DisplayServer.get_name() != "headless":
		var fs: bool = cfg.get_value("settings", "fullscreen", false)
		var want := DisplayServer.WINDOW_MODE_FULLSCREEN if fs else DisplayServer.WINDOW_MODE_WINDOWED
		if DisplayServer.window_get_mode() != want and (fs or DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN):
			DisplayServer.window_set_mode(want)

## Yellow see-through outlines on pallets and windows (Pathways to Escape).
func _build_auras() -> void:
	var am := StandardMaterial3D.new()
	am.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	am.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	am.no_depth_test = true
	am.albedo_color = Color(1, 0.82, 0.25, 0.22)
	am.cull_mode = BaseMaterial3D.CULL_DISABLED
	for p in pallets:
		var bm := BoxMesh.new()
		bm.size = Vector3(2.5, 1.5, 0.35)
		var mi := mesh(bm, am, Vector3(0, 0.75, 0), p.root)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		auras.append([mi, p])
	for w in windows:
		var bm := BoxMesh.new()
		bm.size = Vector3(0.6, 1.2, 2.0) if w.rot == 1 else Vector3(2.0, 1.2, 0.6)
		var mi := mesh(bm, am, Vector3(w.x, 1.5, w.z))
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		auras.append([mi, null])

func _perk_frame() -> void:
	if me == null or am_killer:
		lbl_perks.text = ""
		return
	for a in auras:
		var mi: MeshInstance3D = a[0]
		mi.visible = me.has_perk("pathways") and (a[1] == null or a[1].state != "broken") and mi.global_position.distance_to(me.global_position) < 24.0
	var lines := []
	for k in me.perks:
		var st := ""
		match k:
			"pathways": st = "Active"
			"nimble": st = "Exhausted %ds" % ceil(me.exh) if me.exh > 0 else "Ready (fast vault)"
			"dance": st = "No scratch marks!" if me.no_scratch > 0 else ("Cooldown %ds" % ceil(me.dance_cd) if me.dance_cd > 0 else "Ready (fast vault)")
			"resilience": st = "Active" if me.hp == 1 else "Needs injured"
			"instinct": st = ("Hold H  %d%%" % int(me.heal * 100)) if me.hp == 1 else "Healthy"
			"hell": st = "Exhausted %ds" % ceil(me.exh) if me.exh > 0 else ("E to dash" if me.hp == 1 else "Needs injured")
			"sburst": st = "Exhausted %ds" % ceil(me.exh) if me.exh > 0 else "Ready (Shift)"
		lines.append("%s  ·  %s" % [PERKS[k][0], st])
	lbl_perks.text = "\n".join(lines)

func _menu_cam_frame(dt: float) -> void:
	if menu_cam == null or me != null:
		return
	menu_orbit += dt * 0.05
	menu_cam.position = Vector3(cos(menu_orbit) * 30.0, 16.0, sin(menu_orbit) * 30.0)
	menu_cam.look_at(Vector3(0, 0, 0))

func _status(s: String) -> void:
	status_lbl.text = s

func flash(s: String) -> void:
	lbl_flash.text = s
	flash_t = 2.5

# ---------------------------------------------------------------- lobby / network

func _solo() -> void:
	my_name = name_edit.text.strip_edges() if name_edit.text.strip_edges() != "" else "Survivor"
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	players = {1: {name = my_name}}
	begin_game.rpc(players, 0)

func _host() -> void:
	my_name = name_edit.text.strip_edges() if name_edit.text.strip_edges() != "" else "Host"
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_server(PORT, MAX_CLIENTS)
	if err != OK:
		_status("Couldn't host (is port %d already in use?)" % PORT)
		return
	multiplayer.multiplayer_peer = peer
	players = {1: {name = my_name}}
	killer_peer = 0
	_show_lobby()
	_sync_lobby()
	_status("Hosting! Friends join with your IP. Port %d (UDP)." % PORT)

func _join() -> void:
	my_name = name_edit.text.strip_edges() if name_edit.text.strip_edges() != "" else "Survivor"
	var ip := ip_edit.text.strip_edges()
	cfg.set_value("player", "last_ip", ip)
	_save_cfg()
	if ip == "":
		_status("Type the host's IP address first.")
		return
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client(ip, PORT)
	if err != OK:
		_status("Couldn't start connecting.")
		return
	multiplayer.multiplayer_peer = peer
	_status("Connecting to %s..." % ip)

func _on_connected() -> void:
	_status("Connected! Waiting for the host to start...")
	_show_lobby()
	register_player.rpc_id(1, my_name)

func _on_peer_connected(_id: int) -> void:
	pass

func _on_peer_disconnected(id: int) -> void:
	if not multiplayer.is_server():
		return
	if not running:
		players.erase(id)
		if killer_peer == id:
			killer_peer = 0
		_sync_lobby()
		return
	if id == killer_peer:
		finish.rpc({}, "The killer left the game.")
	elif surv.has(id):
		set_surv(surv[id], "dead")
		announce.rpc("%s left the game." % players.get(id, {name = "A survivor"}).name)

func _on_server_gone() -> void:
	running = false
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	_show_end("DISCONNECTED", "Lost connection to the host.")

func _leave() -> void:
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	get_tree().reload_current_scene()

func _show_lobby() -> void:
	menu_from = "main"
	_menu_view("lobby")

func _show_end(title: String, text: String) -> void:
	if pause_open:
		_set_pause(false)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	menu.visible = true
	menu_from = "main"
	_menu_view("end")
	menu_title.text = title
	end_lbl.text = text

@rpc("any_peer", "reliable")
func register_player(n: String) -> void:
	if not multiplayer.is_server():
		return
	var id := multiplayer.get_remote_sender_id()
	if running or players.size() >= MAX_CLIENTS + 1:
		return
	players[id] = {name = n.substr(0, 20)}
	_sync_lobby()

func _sync_lobby() -> void:
	lobby_update.rpc(players, killer_peer)

@rpc("authority", "call_local", "reliable")
func lobby_update(p: Dictionary, k: int) -> void:
	players = p
	killer_peer = k
	var lines := []
	for id in players:
		var tag := " (host)" if id == 1 else ""
		var role := "  [KILLER]" if id == k else "  survivor"
		lines.append("%s%s%s" % [players[id].name, tag, role])
	lobby_list.text = "Players (%d/5):\n%s\n\nKiller: %s" % [players.size(), "\n".join(lines), "AI killer" if k == 0 else players.get(k, {name = "?"}).name]
	var host := multiplayer.is_server()
	killer_pick.disabled = not host
	start_btn.visible = host
	killer_pick.clear()
	killer_pick.add_item("AI killer", 0)
	var sel := 0
	var i := 1
	for id in players:
		killer_pick.add_item(players[id].name, id)
		if id == k:
			sel = i
		i += 1
	killer_pick.select(sel)

func _on_killer_pick(index: int) -> void:
	if multiplayer.is_server():
		killer_peer = killer_pick.get_item_id(index)
		_sync_lobby()

func _on_start() -> void:
	if not multiplayer.is_server():
		return
	if killer_peer != 0 and players.size() < 2:
		_status("A human killer needs at least one survivor. Pick the AI killer to play alone.")
		return
	begin_game.rpc(players, killer_peer)

@rpc("authority", "call_local", "reliable")
func begin_game(p: Dictionary, k: int) -> void:
	players = p
	killer_peer = k
	var my_id := multiplayer.get_unique_id()
	am_killer = (k == my_id)
	var ids := players.keys()
	ids.sort()
	var i := 0
	var n_surv := ids.size() - (1 if k != 0 else 0)
	for id in ids:
		if id == k:
			continue
		var pos := Vector3(-6 + (i - (n_surv - 1) / 2.0) * 1.6, 0.1, 32)
		i += 1
		var node
		if id == my_id:
			node = PlayerScript.new()
			node.main = self
			node.peer_id = id
			node.position = pos
			node.perks = my_perks.duplicate()
			node.sens = cfg.get_value("settings", "sens", 0.0025)
			add_child(node)
			me = node
		else:
			node = PuppetScript.new()
			add_child(node)
			node.setup("res://models/survivor.glb", false, players[id].name)
			node.peer_id = id
			node.global_position = pos
		surv[id] = node
	var kpos := Vector3(0, 0.1, -34)
	if k == 0 and multiplayer.is_server():
		killer = KillerScript.new()
		killer.main = self
		killer.position = kpos
		add_child(killer)
	elif k == my_id:
		killer = KillerPlayerScript.new()
		killer.main = self
		killer.position = kpos
		killer.sens = cfg.get_value("settings", "sens", 0.0025)
		add_child(killer)
		me = killer
		crosshair.visible = true
	else:
		killer = PuppetScript.new()
		add_child(killer)
		killer.setup("res://models/killer.glb", true, "")
		killer.global_position = kpos
	menu.visible = false
	running = true
	if me and not am_killer and me.has_perk("pathways"):
		_build_auras()
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	if am_killer:
		flash("You are the KILLER. Hunt them down.")
	else:
		flash("Repair 4 generators and escape!")

@rpc("authority", "call_local", "reliable")
func announce(text: String) -> void:
	flash(text)

@rpc("authority", "call_local", "reliable")
func msg_rpc(text: String) -> void:
	flash(text)

func msg_to(n, text: String) -> void:
	if n == null:
		return
	if n == me:
		flash(text)
	elif multiplayer.is_server():
		msg_rpc.rpc_id(n.peer_id, text)

# ---------------------------------------------------------------- sync

func _flags(n) -> int:
	return (1 if n.repairing else 0) | (2 if n.opening else 0) | (4 if n.sprinting else 0) | (8 if n.crouching else 0) \
		| (16 if n.resil else 0) | (32 if n.no_scratch > 0.0 else 0) | (64 if n.invuln else 0)

func _send_states() -> void:
	if me and not am_killer and me.model.anim:
		s_state.rpc(me.global_position, me.face, me.velocity, me.model.current, me.model.anim.speed_scale, _flags(me), me.wiggle)
	if am_killer and me.model.anim:
		k_state.rpc(me.global_position, me.face, me.velocity, me.model.current, me.model.anim.speed_scale)
	if killer_peer == 0 and multiplayer.is_server() and killer and killer.model.anim:
		k_state.rpc(killer.global_position, killer.yaw, killer.velocity, killer.model.current, killer.model.anim.speed_scale)

@rpc("any_peer", "unreliable_ordered")
func s_state(pos: Vector3, f: float, vel: Vector3, anim: String, spd: float, flags: int, wig: float) -> void:
	var n = surv.get(multiplayer.get_remote_sender_id())
	if n != null and n != me:
		n.net_update(pos, f, vel, anim, spd, flags, wig)

@rpc("any_peer", "unreliable_ordered")
func k_state(pos: Vector3, f: float, vel: Vector3, anim: String, spd: float) -> void:
	if killer != null and killer != me and killer.has_method("net_update"):
		killer.net_update(pos, f, vel, anim, spd, 0, 0.0)

func _sender() -> int:
	var s := multiplayer.get_remote_sender_id()
	return s if s != 0 else multiplayer.get_unique_id()

# ---------------------------------------------------------------- host authority

## Host: change a survivor's state for everyone.
func set_surv(n, st: String, hp := -1, hook_stage := -1, hook_idx := -1, burst := 0.0, pos := Vector3.ZERO) -> void:
	if not multiplayer.is_server():
		return
	surv_set.rpc(n.peer_id, st, n.hp if hp < 0 else hp, n.hook_stage if hook_stage < 0 else hook_stage, hook_idx, burst, pos)

@rpc("authority", "call_local", "reliable")
func surv_set(id: int, st: String, hp: int, hs: int, hidx: int, burst: float, pos: Vector3) -> void:
	var n = surv.get(id)
	if n == null:
		return
	var old: String = n.state
	n.state = st
	n.hp = hp
	n.hook_stage = hs
	n.hook_idx = hidx
	if pos != Vector3.ZERO:
		n.global_position = pos
		if n != me:
			n.net_pos = pos
	if n == me:
		me.burst = max(me.burst, burst)
		if st != "free":
			sc.stop()
		if st in ["lifted", "carried"]:
			me.wiggle = 0.0
		if st == "dead":
			flash("You were sacrificed...")
		elif st == "hooked":
			flash("You were hooked!")
		elif st == "down":
			flash("You are DOWN! Crawl!")
	if am_killer and me.carrying == id and old in ["lifted", "carried"] and not st in ["lifted", "carried"] and st != "hooked":
		me.dropped_survivor()

func apply_hit(n) -> void:
	if not multiplayer.is_server() or not n.state in ["free", "vault"]:
		return
	if n == me and god:
		return
	if n.invuln:
		return   # Killers' Hell dash
	var hp: int = n.hp - 1
	_noise(n.global_position, 0.9)
	if hp <= 0:
		set_surv(n, "down", 0)
		if killer_peer == 0:
			killer.state = "go_down"
			ai_tgt = n
	else:
		set_surv(n, "free", hp, -1, -1, 2.0)
		msg_to(n, "You got hit! Sprint burst!")

func release_carry(n) -> void:
	if not multiplayer.is_server():
		return
	var kf: float = _killer_face()
	var side := Vector3(cos(kf), 0, -sin(kf)) * 1.2
	var p: Vector3 = killer.global_position + side
	p.y = 0.1
	set_surv(n, "free", 1, -1, -1, 2.0, p)
	msg_to(n, "You broke free! RUN!")
	if killer_peer != 0:
		k_stun.rpc_id(killer_peer, 3.0)

func hook_surv(n, hook) -> void:
	if not multiplayer.is_server():
		return
	var hidx: int = hook if hook is int else hooks.find(hook)
	var hs: int = n.hook_stage + 1
	_noise(hooks[hidx].global_position, 1.0)
	if hs >= 3:
		set_surv(n, "dead", 2, hs, -1)
		announce.rpc("%s was sacrificed!" % players.get(n.peer_id, {name = "A survivor"}).name)
		return
	var alive := 0
	for o in surv.values():
		if not o.state in ["dead", "escaped"]:
			alive += 1
	hook_t[n.peer_id] = 60.0 if alive > 1 else 15.0
	set_surv(n, "hooked", 2, hs, hidx)

func break_pallet(p) -> void:
	if multiplayer.is_server():
		pallet_broken.rpc(pallets.find(p))

@rpc("any_peer", "call_local", "reliable")
func req_drop(i: int) -> void:
	if multiplayer.is_server() and i >= 0 and i < pallets.size() and pallets[i].state == "up":
		pallet_drop.rpc(i)

@rpc("authority", "call_local", "reliable")
func pallet_drop(i: int) -> void:
	pallets[i].state = "falling"
	pallets[i].fall = 0.0

@rpc("authority", "call_local", "reliable")
func pallet_broken(i: int) -> void:
	if i < 0:
		return
	var p = pallets[i]
	p.state = "broken"
	p.root.visible = false
	p.shape.disabled = true
	if me:
		thud.play()

@rpc("any_peer", "call_local", "reliable")
func req_break(i: int) -> void:
	if multiplayer.is_server() and i >= 0 and pallets[i].state == "down":
		pallet_broken.rpc(i)

@rpc("any_peer", "call_local", "reliable")
func req_gen(i: int, kind: String) -> void:
	if not multiplayer.is_server() or i < 0 or gens[i].done:
		return
	if kind == "great":
		gens[i].prog = min(0.999, gens[i].prog + 0.03)
	else:
		gens[i].prog = max(0.0, gens[i].prog - 0.1)
		noise_at(gens[i].pos, "fail")

@rpc("any_peer", "call_local", "reliable")
func req_unhook(id: int) -> void:
	if not multiplayer.is_server():
		return
	var n = surv.get(id)
	var r = surv.get(_sender())
	if n == null or r == null or n.state != "hooked" or n.hook_idx < 0:
		return
	if r.global_position.distance_to(hooks[n.hook_idx].global_position) > 3.5:
		return
	hook_t.erase(id)
	set_surv(n, "free", 1, -1, -1, 2.0, hooks[n.hook_idx].global_position + Vector3(1.4, 0.1, 0.6))
	msg_to(n, "%s unhooked you! RUN!" % players.get(r.peer_id, {name = "A teammate"}).name)

@rpc("any_peer", "call_local", "reliable")
func req_escape() -> void:
	var n = surv.get(_sender())
	if multiplayer.is_server() and n and n.state in ["free", "vault", "escaping"]:
		set_surv(n, "escaped")
		announce.rpc("%s escaped!" % players.get(n.peer_id, {name = "A survivor"}).name)

@rpc("any_peer", "call_local", "reliable")
func req_heal() -> void:
	var n = surv.get(_sender())
	if multiplayer.is_server() and n and n.state == "free" and n.hp == 1:
		set_surv(n, "free", 2)
		msg_to(n, "Healing Instinct: you healed yourself!")

@rpc("any_peer", "call_local", "reliable")
func req_hit(id: int) -> void:
	var n = surv.get(id)
	if multiplayer.is_server() and n and _sender() == killer_peer and killer.global_position.distance_to(n.global_position) < 3.2:
		apply_hit(n)

@rpc("any_peer", "call_local", "reliable")
func req_lift(id: int) -> void:
	var n = surv.get(id)
	if multiplayer.is_server() and n and _sender() == killer_peer and n.state == "down":
		set_surv(n, "carried")

@rpc("any_peer", "call_local", "reliable")
func req_hook(id: int, hidx: int) -> void:
	var n = surv.get(id)
	if multiplayer.is_server() and n and _sender() == killer_peer and n.state == "carried" and hidx >= 0:
		hook_surv(n, hidx)

@rpc("authority", "call_local", "reliable")
func k_stun(secs: float) -> void:
	if am_killer:
		me.stunned(secs)

@rpc("authority", "call_local", "reliable")
func gen_done(i: int, left: int) -> void:
	var g = gens[i]
	g.done = true
	g.prog = 1.0
	gens_left = left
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
	thud.play()
	if gens_left > 0:
		flash("A generator was repaired. %d to go." % gens_left)
	else:
		flash("The exit gates are powered!")
		for gate in gates:
			gate.light.light_color = Color(1, 1, 1)

@rpc("authority", "call_local", "reliable")
func gate_open(i: int) -> void:
	var gt = gates[i]
	gt.open = true
	gt.prog = 1.0
	if is_instance_valid(gt.door):
		gt.door.queue_free()
	gt.light.light_color = Color(0.25, 1, 0.38)
	flash("An exit gate is open! ESCAPE!")

@rpc("authority", "unreliable_ordered")
func world_sync(gp: Array, tp: Array) -> void:
	for i in gp.size():
		gens[i].prog = gp[i]
	for i in tp.size():
		gates[i].prog = tp[i]

@rpc("authority", "call_local", "reliable")
func finish(r: Dictionary, text: String) -> void:
	game_over = true
	running = false
	sc.stop()
	var lines := []
	for id in r:
		var st: String = r[id]
		lines.append("%s: %s" % [players.get(id, {name = "?"}).name, "ESCAPED" if st == "escaped" else "sacrificed"])
	var title := "MATCH OVER"
	if am_killer:
		var kills := 0
		for v in r.values():
			if v != "escaped":
				kills += 1
		title = "%d KILL%s" % [kills, "" if kills == 1 else "S"]
	elif me:
		title = "ESCAPED" if me.state == "escaped" else "SACRIFICED"
	_show_end(title, (text + "\n\n" if text != "" else "") + "\n".join(lines))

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


func _vaultable():
	var pp: Vector3 = me.global_position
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
		if not g.done and g.pos.distance_to(me.global_position) < 1.9:
			return g
	return null

func _near_gate():
	if gens_left > 0:
		return null
	for gt in gates:
		if not gt.open and gt.pos.distance_to(me.global_position) < 3.0:
			return gt
	return null


# ---------------------------------------------------------------- queries used by the killers

func _killer_face() -> float:
	if killer == null:
		return 0.0
	var f = killer.get("face")
	return f if f != null else killer.yaw

func ai_target():
	## The AI killer sticks with its current target during a chase/carry, else picks the closest survivor it can see.
	if ai_tgt != null and is_instance_valid(ai_tgt) and not ai_tgt.state in ["dead", "escaped", "hooked"]:
		if killer.state != "patrol" or ai_tgt.state in ["down", "lifted", "carried"]:
			return ai_tgt
	var best = null
	var bd := 1e9
	for n in surv.values():
		if n.state in ["free", "vault"] and killer_sees_t(n):
			var d: float = n.global_position.distance_to(killer.global_position)
			if d < bd:
				bd = d
				best = n
	if best == null:
		for n in surv.values():
			if not n.state in ["dead", "escaped", "hooked"]:
				var d2: float = n.global_position.distance_to(killer.global_position)
				if d2 < bd:
					bd = d2
					best = n
	if best == null:
		for n in surv.values():
			if not n.state in ["dead", "escaped"]:
				best = n
				break
	ai_tgt = best
	return best

func killer_sees_t(t) -> bool:
	if t == null or not t.state in ["free", "vault", "down"]:
		return false
	var from: Vector3 = killer.global_position + Vector3(0, 2.0, 0)
	var to: Vector3 = t.global_position + Vector3(0, 1.0 if t.crouching else 1.3, 0)
	var d := from.distance_to(to)
	var sight: float = killer.sight * (0.55 if t.crouching else 1.0)
	if d > sight:
		return false
	var fwd := Vector3(sin(killer.yaw), 0, cos(killer.yaw))
	var dir := to - from
	dir.y = 0
	if d > 4.0 and fwd.dot(dir.normalized()) < -0.2:
		return false
	var q := PhysicsRayQueryParameters3D.create(from, to)
	var ex := [killer.get_rid()]
	if t.has_method("get_rid"):
		ex.append(t.get_rid())
	q.exclude = ex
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

func nearest_hook_idx(from: Vector3, maxd: float) -> int:
	var h := nearest_hook(from)
	return hooks.find(h) if h.global_position.distance_to(from) < maxd else -1

func downed_near(from: Vector3, maxd: float) -> int:
	for id in surv:
		if surv[id].state == "down" and surv[id].global_position.distance_to(from) < maxd:
			return id
	return 0

func pallet_down_near(from: Vector3, maxd: float) -> int:
	for i in pallets.size():
		if pallets[i].state == "down" and pallets[i].root.global_position.distance_to(from) < maxd:
			return i
	return -1

func window_near(from: Vector3):
	for w in windows:
		if _near_v(w.rot, w.x, w.z, from):
			return w
	return null

func survivor_in_lunge(from: Vector3, dir: Vector3) -> int:
	for id in surv:
		var n = surv[id]
		if not n.state in ["free", "vault"]:
			continue
		var to: Vector3 = n.global_position - from
		to.y = 0
		if to.length() < 1.45 and (to.length() < 0.6 or dir.angle_to(to.normalized()) < 0.75):
			return id
	return 0

# ---------------------------------------------------------------- survivor actions

func _unhandled_input(e: InputEvent) -> void:
	if e is InputEventKey and e.pressed and not e.echo:
		if e.physical_keycode == KEY_ESCAPE:
			if running and not menu.visible:
				_set_pause(not pause_open)
			else:
				Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		elif e.physical_keycode == KEY_SPACE and running and me and not am_killer:
			_space()
	if e is InputEventMouseButton and e.pressed and running and not pause_open and not menu.visible:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func _set_pause(on: bool) -> void:
	pause_open = on
	pause_box.visible = on
	var solo := multiplayer.multiplayer_peer is OfflineMultiplayerPeer
	Engine.time_scale = 0.0 if (on and solo) else 1.0
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if on else Input.MOUSE_MODE_CAPTURED
	if on:
		pause_note.text = "Game paused." if solo else "Multiplayer: the match keeps going while this is open!"
	elif me:
		me.sens = cfg.get_value("settings", "sens", 0.0025)

func _quit_to_menu() -> void:
	Engine.time_scale = 1.0
	_leave()

func _space() -> void:
	if sc.active:
		var r: String = sc.judge()
		sc.stop()
		var g = _near_gen()
		if g:
			if r == "great":
				flash("GREAT skill check!")
			if r != "good":
				req_gen.rpc_id(1, gens.find(g), r)
			if r == "miss":
				flash("Skill check failed! The killer heard that.")
				thud.play()
		return
	if me.state != "free":
		return
	var v = _vaultable()
	if v != null:
		var pos: Vector3 = me.global_position
		var to := pos
		if v.rot == 0:
			to.z = v.z - sign(pos.z - v.z if pos.z != v.z else 1.0) * 1.15
		else:
			to.x = v.x - sign(pos.x - v.x if pos.x != v.x else 1.0) * 1.15
		var fast: bool = me.sprinting or me.burst > 0.0
		me.start_vault(to, 0.36 if fast else 0.95, v.get("pallet", false))
		if fast:
			thud.play()
			if multiplayer.is_server():
				noise_at(pos, "vault")
		return
	for i in pallets.size():
		var p = pallets[i]
		if p.state == "up" and p.root.global_position.distance_to(me.global_position) < 2.3:
			me.start_drop(p.root.global_position)
			req_drop.rpc_id(1, i)
			return

func _hooked_mate_near():
	for id in surv:
		var n = surv[id]
		if n != me and n.state == "hooked" and n.hook_idx >= 0 and me.global_position.distance_to(hooks[n.hook_idx].global_position) < 2.2:
			return n
	return null

func has_interaction() -> bool:
	if am_killer or me == null:
		return false
	return _near_gen() != null or _near_gate() != null or _hooked_mate_near() != null

func _noise(pos: Vector3, vol: float) -> void:
	thud.volume_db = linear_to_db(vol)
	thud.play()
	noise_at(pos, "loud")

func noise_at(pos: Vector3, _kind: String) -> void:
	if multiplayer.is_server() and killer_peer == 0 and killer and killer.state == "patrol" and killer.global_position.distance_to(pos) < 35.0:
		killer.target = pos
		killer.t = 10.0

# ---------------------------------------------------------------- frame

func _process(dt: float) -> void:
	_menu_cam_frame(dt)

func _physics_process(dt: float) -> void:
	if not running:
		return
	_perk_frame()
	var hint := ""
	bar.visible = false
	# --- my survivor
	if me and not am_killer:
		me.repairing = false
		me.opening = false
		match me.state:
			"hooked":
				hint = "On the hook... hold on!"
			"down":
				hint = "You are DOWN. Crawl..."
			"carried", "lifted":
				hint = "WIGGLE! Tap A and D: %d%%" % int(me.wiggle * 100)
			"escaped":
				hint = "You escaped! Waiting for the others..."
			"dead":
				hint = "You were sacrificed. Spectating..."
			"free":
				hint = _survivor_frame(dt)
	# --- my killer
	if am_killer:
		hint = _killer_hints()
	# --- host rules
	if multiplayer.is_server():
		_host_frame(dt)
	# --- everyone: carried / hooked positions
	var kf := _killer_face()
	for n in surv.values():
		if n.state in ["lifted", "carried"] and killer:
			var side := Vector3(cos(kf), 0, -sin(kf)) * -0.3
			n.global_position = killer.global_position + side + Vector3(0, 1.55, 0)
			n.face = kf + PI / 2
		elif n.state == "hooked" and n.hook_idx >= 0:
			# shoulder (0.2 left of center, 1.44 up the model) lands on the hook's bend at (1.02, 2.72)
			n.global_position = hooks[n.hook_idx].global_position + Vector3(0.82, 0.08, 0.05)
			n.face = 0.0
	_pallets_frame(dt)
	# --- network send
	send_t -= dt
	if send_t <= 0.0:
		send_t = 0.05
		_send_states()
	# --- scratch marks for the killer
	if am_killer:
		_scratch_frame(dt)
	# --- heartbeat + red vignette for survivors
	if me and not am_killer and killer:
		var kd: float = killer.global_position.distance_to(me.global_position)
		beat_t -= dt
		if kd < 24.0 and beat_t <= 0.0 and me.state in ["free", "vault", "down"]:
			var k := 1.0 - kd / 24.0
			heart.volume_db = linear_to_db(0.15 + k * 0.85)
			heart.play()
			beat_t = 1.1 - k * 0.7
		var chased: bool = (killer_peer == 0 and multiplayer.is_server() and killer.state == "chase" and ai_tgt == me) or kd < 8.0
		vig_mat.set_shader_parameter("a", 0.32 if chased else max(0.0, 1.0 - kd / 24.0) * 0.18)
	# --- camera shake (survivor camera)
	if me and not am_killer:
		if shake > 0.0:
			shake -= dt
			me.cam.h_offset = randf_range(-1, 1) * shake * 0.2
			me.cam.v_offset = randf_range(-1, 1) * shake * 0.2
		else:
			me.cam.h_offset = 0
			me.cam.v_offset = 0
	# --- HUD
	lbl_gens.text = "Generators left: %d" % max(0, gens_left)
	if me and not am_killer:
		lbl_hp.text = "%s · Hook stage %d / 3" % [("Healthy" if me.hp == 2 else "Injured") if me.state == "free" else me.state.capitalize(), me.hook_stage]
	elif am_killer:
		lbl_hp.text = "KILLER · %s" % ("Carrying a survivor" if me.carrying != 0 else me.state.capitalize())
	var team := []
	for id in surv:
		var n = surv[id]
		var st: String = n.state
		var label := "Healthy" if st == "free" and n.hp == 2 else ("Injured" if st in ["free", "vault"] else st.capitalize())
		team.append("%s: %s" % [players.get(id, {name = "?"}).name, label])
	lbl_team.text = "\n".join(team)
	flash_t -= dt
	lbl_flash.visible = flash_t > 0.0
	lbl_hint.text = hint

func _survivor_frame(dt: float) -> String:
	var hint := ""
	var e := Input.is_physical_key_pressed(KEY_E) and not pause_open
	var g = _near_gen()
	var gt = _near_gate()
	var mate = _hooked_mate_near()
	if mate:
		hint = "Unhooking..." if e else "Hold E to unhook %s" % players.get(mate.peer_id, {name = "your teammate"}).name
		if e:
			unhook_t += dt
			if unhook_t >= 1.0:
				unhook_t = 0.0
				req_unhook.rpc_id(1, mate.peer_id)
		else:
			unhook_t = 0.0
		bar.visible = true
		bar.value = unhook_t
	elif me.has_perk("instinct") and me.hp == 1 and me.state == "free" and Input.is_physical_key_pressed(KEY_H) and not pause_open and not me.moving:
		hint = "Healing yourself..."
		me.heal += dt / 32.0
		bar.visible = true
		bar.value = me.heal
		if me.heal >= 1.0:
			me.heal = 0.0
			req_heal.rpc_id(1)
	elif g:
		hint = "Repairing..." if e else "Hold E to repair"
		if e:
			me.repairing = true
			if not sc.active and rng.randf() < dt * 0.12:
				sc.start()
		bar.visible = true
		bar.value = g.prog
	elif gt:
		hint = "Opening gate..." if e else "Hold E to open the exit gate"
		me.opening = e
		bar.visible = true
		bar.value = gt.prog
	elif _vaultable() != null:
		hint = "SPACE to vault"
	else:
		for p in pallets:
			if p.state == "up" and p.root.global_position.distance_to(me.global_position) < 2.3:
				hint = "SPACE to drop pallet"
	if sc.active and not me.repairing:
		sc.stop()
	if sc.active and sc.angle > TAU:
		sc.stop()
		if g:
			req_gen.rpc_id(1, gens.find(g), "miss")
			flash("Skill check failed! The killer heard that.")
			thud.play()
	if abs(me.global_position.z) > W + 1.2 and me.state == "free":
		me.state = "escaping"
		req_escape.rpc_id(1)
	return hint

func _killer_hints() -> String:
	if me.state == "carry":
		return "E to hook" if nearest_hook_idx(me.global_position, 2.4) >= 0 else "Carry them to a hook"
	if me.state != "free":
		return ""
	if downed_near(me.global_position, 1.8) != 0:
		return "SPACE to pick up"
	if pallet_down_near(me.global_position, 2.4) >= 0:
		return "SPACE to break the pallet"
	if window_near(me.global_position) != null:
		return "SPACE to vault the window"
	return "Left click to lunge" if me.cd <= 0.0 else ""

func _host_frame(dt: float) -> void:
	# gens and gates from the repair / open flags of every survivor
	for n in surv.values():
		if n.state != "free":
			continue
		if n.repairing:
			for i in gens.size():
				var g = gens[i]
				if not g.done and g.pos.distance_to(n.global_position) < 2.2:
					g.prog += dt / 40.0 * (1.09 if n.resil else 1.0)
					if g.prog >= 1.0:
						g.done = true
						gens_left -= 1
						gen_done.rpc(i, gens_left)
						noise_at(g.pos, "gen")
					break
		if n.opening and gens_left <= 0:
			for i in gates.size():
				var gt = gates[i]
				if not gt.open and gt.pos.distance_to(n.global_position) < 3.4:
					gt.prog += dt / 12.0
					if gt.prog >= 1.0:
						gate_open.rpc(i)
					break
	# hook timers
	for id in hook_t.keys():
		var n = surv.get(id)
		if n == null or n.state != "hooked":
			hook_t.erase(id)
			continue
		hook_t[id] -= dt
		if hook_t[id] <= 0.0:
			hook_t.erase(id)
			var alive := 0
			for o in surv.values():
				if not o.state in ["dead", "escaped"]:
					alive += 1
			if alive > 1:
				set_surv(n, "dead")
				announce.rpc("%s died on the hook..." % players.get(id, {name = "A survivor"}).name)
			else:
				set_surv(n, "free", 1, -1, -1, 2.0, hooks[n.hook_idx].global_position + Vector3(1.4, 0.1, 0))
				msg_to(n, "Unhooked! You're injured. Get away!")
	# a human killer's victim wiggled free
	if killer_peer != 0:
		for n in surv.values():
			if n.state == "carried" and n.wiggle >= 1.0:
				release_carry(n)
	# world progress for everyone's bars
	world_t -= dt
	if world_t <= 0.0:
		world_t = 0.1
		var gp := []
		for g in gens:
			gp.append(g.prog)
		var tp := []
		for gt in gates:
			tp.append(gt.prog)
		world_sync.rpc(gp, tp)
	# match over?
	if not game_over and surv.size() > 0:
		var done := true
		var r := {}
		for id in surv:
			var st: String = surv[id].state
			r[id] = st
			if not st in ["dead", "escaped"]:
				done = false
		if done:
			finish.rpc(r, "")

func _pallets_frame(dt: float) -> void:
	for p in pallets:
		if p.state != "falling":
			continue
		p.fall = min(1.0, p.fall + dt / 0.32)
		var k: float = p.fall / 0.7 if p.fall < 0.7 else 1.0
		k = k * k if p.fall < 0.7 else 1.0 - sin((p.fall - 0.7) / 0.3 * PI) * 0.08
		p.pivot.rotation.z = 0.32 + (PI / 2 + 0.07 - 0.32) * (1.0 - k)
		if p.fall >= 0.7 and p.shape.disabled:
			p.shape.disabled = false
			thud.play()
			if me and not am_killer and me.global_position.distance_to(p.root.global_position) < 12.0:
				shake = 0.35
			# stun: the host decides, using the killer's position
			if multiplayer.is_server() and killer:
				var kl: Vector3 = p.root.to_local(killer.global_position)
				if abs(kl.x) < 1.6 and abs(kl.z) < 1.5:
					if killer_peer == 0:
						if killer.state != "stun":
							killer.stun(2.5)
							killer.global_position = p.root.to_global(Vector3(kl.x, 0, 1.3 if kl.z >= 0 else -1.3))
					else:
						for n in surv.values():
							if n.state in ["lifted", "carried"]:
								release_carry(n)
						k_stun.rpc_id(killer_peer, 2.5)
					announce.rpc("STUNNED! RUN!")
			# don't trap my survivor inside the dropped pallet
			if me and not am_killer:
				var pl: Vector3 = p.root.to_local(me.global_position)
				if abs(pl.x) < 1.4 and abs(pl.z) < 0.8:
					me.global_position = p.root.to_global(Vector3(pl.x, 0.1, 0.9 if pl.z >= 0 else -0.9))
		if p.fall >= 1.0:
			p.state = "down"

func _scratch_frame(dt: float) -> void:
	scratch_t -= dt
	if scratch_t <= 0.0:
		scratch_t = 0.18
		for n in surv.values():
			if n.state == "free" and n.sprinting and n.no_scratch <= 0.0:
				var m := MeshInstance3D.new()
				var pm := PlaneMesh.new()
				pm.size = Vector2(0.6, 0.18)
				m.mesh = pm
				var mat := StandardMaterial3D.new()
				mat.albedo_color = Color(1, 0.35, 0.1)
				mat.emission_enabled = true
				mat.emission = Color(1, 0.3, 0.05)
				mat.emission_energy_multiplier = 1.5
				mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
				mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
				m.material_override = mat
				m.position = n.global_position + Vector3(randf_range(-0.4, 0.4), 0.03, randf_range(-0.4, 0.4))
				m.position.y = 0.03
				m.rotation.y = randf() * TAU
				add_child(m)
				scratches.append([m, 0.0])
	for i in range(scratches.size() - 1, -1, -1):
		var s = scratches[i]
		s[1] += dt
		s[0].material_override.albedo_color.a = 1.0 - s[1] / 8.0
		if s[1] > 8.0:
			s[0].queue_free()
			scratches.remove_at(i)
