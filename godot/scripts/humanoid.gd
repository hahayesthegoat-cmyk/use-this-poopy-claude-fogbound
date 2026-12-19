extends Node3D
## Simple jointed character built from boxes, with procedural walk/run animation.

var hip: Node3D
var body: Node3D
var head: Node3D
var la: Node3D
var ra: Node3D
var ll: Node3D
var rl: Node3D
var leg_len := 0.82
var phase := 0.0

static func mat(c: Color, rough := 0.8, metal := 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.metallic = metal
	return m

func _box(parent: Node3D, size: Vector3, pos: Vector3, m: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = m
	mi.position = pos
	parent.add_child(mi)
	return mi

func _limb(parent: Node3D, size: Vector3, pos: Vector3, m: Material) -> Node3D:
	var p := Node3D.new()
	p.position = pos
	parent.add_child(p)
	_box(p, size, Vector3(0, -size.y / 2.0, 0), m)
	return p

## o: {leg, tor, arm, w, hd, top, pants, skin, face}
func build(o: Dictionary) -> void:
	leg_len = o.leg
	var top: Material = mat(o.top)
	var pants: Material = mat(o.pants)
	var skin: Material = mat(o.skin)
	hip = Node3D.new()
	hip.position.y = o.leg
	add_child(hip)
	body = Node3D.new()
	hip.add_child(body)
	_box(body, Vector3(o.w, o.tor, o.w * 0.55), Vector3(0, o.tor / 2.0, 0), top)
	_box(body, Vector3(o.w * 1.02, 0.1, o.w * 0.57), Vector3(0, 0.05, 0), mat(Color(0.1, 0.08, 0.06)))
	head = Node3D.new()
	head.position.y = o.tor + 0.12
	body.add_child(head)
	_box(head, Vector3(o.hd, o.hd * 1.15, o.hd), Vector3(0, o.hd * 0.58, 0), mat(o.face))
	ll = _limb(hip, Vector3(o.w * 0.36, o.leg, o.w * 0.4), Vector3(-o.w * 0.24, 0, 0), pants)
	rl = _limb(hip, Vector3(o.w * 0.36, o.leg, o.w * 0.4), Vector3(o.w * 0.24, 0, 0), pants)
	for l in [ll, rl]:
		_box(l, Vector3(o.w * 0.38, 0.12, o.w * 0.55), Vector3(0, -o.leg + 0.06, 0.05), mat(Color(0.08, 0.07, 0.06)))
	la = _limb(body, Vector3(o.w * 0.26, o.arm, o.w * 0.28), Vector3(-o.w * 0.64, o.tor - 0.05, 0), top)
	ra = _limb(body, Vector3(o.w * 0.26, o.arm, o.w * 0.28), Vector3(o.w * 0.64, o.tor - 0.05, 0), top)
	for a in [la, ra]:
		_box(a, Vector3(o.w * 0.24, 0.14, o.w * 0.24), Vector3(0, -o.arm - 0.04, 0), skin)

## Swing limbs by speed (m/s). Negative dt plays the walk backwards (moonwalk).
func animate(speed: float, dt: float) -> void:
	var a: float = min(1.0, speed / 4.0) * 0.85
	var run: float = clamp((speed - 2.6) / 1.4, 0.0, 1.0)
	phase += dt * (speed * 2.2 + run * 2.0)
	var s := sin(phase) * a
	ll.rotation.x = s
	rl.rotation.x = -s
	la.rotation.x = -s * (0.6 + run * 0.5)
	ra.rotation.x = s * (0.6 + run * 0.5)
	body.rotation.x = 0.05 + run * 0.3
	hip.position.y = leg_len + abs(cos(phase)) * a * 0.08
	hip.rotation.x = 0.0
