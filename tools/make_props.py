"""Models Fogbound's map props with Blender (bpy) and exports them as GLB into godot/models/props/.

Material names are keys the game swaps for its own textured materials:
  bark, needles, stone, metal, rust, dark, wood, rope, bulb
Run: python3 tools/make_props.py
"""
import math, os, random
import bpy, bmesh
from mathutils import Vector, noise

OUT = os.path.join(os.path.dirname(__file__), "..", "godot", "models", "props")
os.makedirs(OUT, exist_ok=True)
R = random.Random(5)
MATS = {}


def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    MATS.clear()


def mat(name):
    if name not in MATS:
        m = bpy.data.materials.new(name)
        MATS[name] = m
    return MATS[name]


def obj_from_bm(bm, name, material, smooth=True):
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    for p in me.polygons:
        p.use_smooth = smooth
    o = bpy.data.objects.new(name, me)
    bpy.context.collection.objects.link(o)
    o.data.materials.append(mat(material))
    return o


def prim(kind, material, loc=(0, 0, 0), rot=(0, 0, 0), scale=(1, 1, 1), smooth=False, **kw):
    getattr(bpy.ops.mesh, "primitive_" + kind + "_add")(location=loc, rotation=rot, **kw)
    o = bpy.context.active_object
    o.scale = scale
    o.data.materials.append(mat(material))
    if smooth:
        bpy.ops.object.shade_smooth()
    return o


def cyl_between(a, b, r, material, verts=10):
    a, b = Vector(a), Vector(b)
    d = b - a
    o = prim("cylinder", material, loc=(a + b) / 2, vertices=verts, radius=r, depth=d.length)
    o.rotation_mode = "QUATERNION"
    o.rotation_quaternion = Vector((0, 0, 1)).rotation_difference(d.normalized())
    return o


def tube(points, radii, material, subsurf=1):
    """Skin-modifier tube through points (a branchy chain if points is list of (p, parent_index))."""
    me = bpy.data.meshes.new("tube")
    verts = [p for p, _ in points]
    edges = [(i, par) for i, (_, par) in enumerate(points) if par is not None]
    me.from_pydata(verts, edges, [])
    o = bpy.data.objects.new("tube", me)
    bpy.context.collection.objects.link(o)
    bpy.context.view_layer.objects.active = o
    o.modifiers.new("skin", "SKIN")
    for i, r in enumerate(radii):
        me.skin_vertices[0].data[i].radius = (r, r)
    me.skin_vertices[0].data[0].use_root = True
    if subsurf:
        s = o.modifiers.new("sub", "SUBSURF")
        s.levels = subsurf
    o.data.materials.append(mat(material))
    o.select_set(True)
    bpy.ops.object.convert(target="MESH")
    bpy.ops.object.shade_smooth()
    return o


def export(name):
    objs = [o for o in bpy.context.scene.objects if o.type == "MESH"]
    bpy.ops.object.select_all(action="DESELECT")
    for o in objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = objs[0]
    bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)
    if len(objs) > 1:
        bpy.ops.object.join()
    bpy.context.active_object.name = name
    bpy.ops.export_scene.gltf(filepath=os.path.join(OUT, name + ".glb"), export_format="GLB",
                              export_apply=True, export_materials="EXPORT")
    print("exported", name)


# ------------------------------------------------------------------ pine tree
def pine(name, h, tiers, seed):
    reset()
    rr = random.Random(seed)
    bm = bmesh.new()
    sides = 10
    rings = []
    for k in range(9):
        t = k / 8
        z = t * h * 0.93
        rad = 0.36 * (1 - t) + 0.05 + (0.12 if k == 0 else 0)
        ring = []
        for s in range(sides):
            a = s / sides * math.tau
            wob = 1 + 0.12 * noise.noise(Vector((math.cos(a) * 2, math.sin(a) * 2, z)))
            ring.append(bm.verts.new((math.cos(a) * rad * wob, math.sin(a) * rad * wob, z)))
        rings.append(ring)
    for k in range(8):
        for s in range(sides):
            a, b = rings[k][s], rings[k][(s + 1) % sides]
            c, d = rings[k + 1][(s + 1) % sides], rings[k + 1][s]
            bm.faces.new((a, b, c, d))
    obj_from_bm(bm, "trunk", "bark")

    bm = bmesh.new()
    seg = 28
    for i in range(tiers):
        f = i / (tiers - 1)
        top = h * (0.5 + 0.55 * f) + rr.uniform(-0.2, 0.2)
        R = (2.4 - 1.9 * f) * rr.uniform(0.9, 1.1)
        drop = R * 0.55
        lobes = rr.choice([7, 8, 9])
        ph = rr.uniform(0, math.tau)
        apex = bm.verts.new((0, 0, top))
        prev = None
        loops = 5
        for j in range(1, loops + 1):
            t = j / loops
            ring = []
            for s in range(seg):
                a = s / seg * math.tau
                jag = 1 + (0.22 * math.sin(a * lobes + ph) + 0.12 * noise.noise(Vector((a * 3, i * 7.0, 0)))) * t
                r = R * t * jag
                z = top - drop * t - 0.25 * R * t * t * (0.6 + 0.4 * math.sin(a * lobes + ph))
                z += 0.15 * noise.noise(Vector((math.cos(a) * 3, math.sin(a) * 3, i)))
                ring.append(bm.verts.new((math.cos(a) * r, math.sin(a) * r, z)))
            if prev is None:
                for s in range(seg):
                    bm.faces.new((apex, ring[s], ring[(s + 1) % seg]))
            else:
                for s in range(seg):
                    bm.faces.new((prev[s], ring[s], ring[(s + 1) % seg], prev[(s + 1) % seg]))
            prev = ring
        # underside so the tier has some thickness from below
        inner = []
        for s in range(seg):
            v = prev[s].co
            inner.append(bm.verts.new((v.x * 0.55, v.y * 0.55, v.z + drop * 0.25)))
        for s in range(seg):
            bm.faces.new((prev[(s + 1) % seg], prev[s], inner[s], inner[(s + 1) % seg]))
        c = bm.verts.new((0, 0, top - drop * 0.35))
        for s in range(seg):
            bm.faces.new((inner[(s + 1) % seg], inner[s], c))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    obj_from_bm(bm, "needles", "needles")
    export(name)


# ------------------------------------------------------------------ dead tree
def dead_tree(name, seed):
    reset()
    rr = random.Random(seed)
    pts = [((0, 0, 0), None)]
    rad = [0.42]
    h = rr.uniform(6, 8)
    lean = Vector((rr.uniform(-0.3, 0.3), rr.uniform(-0.3, 0.3), 0))
    last = 0
    for k in range(1, 7):
        t = k / 6
        p = Vector((0, 0, h * t)) + lean * t * t * 2 + Vector((rr.uniform(-.15, .15), rr.uniform(-.15, .15), 0))
        pts.append((tuple(p), last))
        rad.append(0.36 * (1 - t) + 0.05)
        last = len(pts) - 1
        if 1 < k < 6 and rr.random() < 0.85:
            a = rr.uniform(0, math.tau)
            base = len(pts) - 1
            bp = Vector(p)
            for b in range(3):
                bp = bp + Vector((math.cos(a) * 0.9, math.sin(a) * 0.9, 0.55 - b * 0.12))
                a += rr.uniform(-0.4, 0.4)
                pts.append((tuple(bp), base if b == 0 else len(pts) - 1))
                rad.append(0.14 * (1 - b / 3) * (1 - t * 0.4) + 0.02)
    # roots
    for k in range(4):
        a = k / 4 * math.tau + rr.uniform(-0.4, 0.4)
        pts.append(((math.cos(a) * 1.0, math.sin(a) * 1.0, -0.15), 0))
        rad.append(0.08)
    tube(pts, rad, "bark")
    export(name)


# ------------------------------------------------------------------ rocks
def rock(name, seed, sx, sy, sz):
    reset()
    bm = bmesh.new()
    bmesh.ops.create_icosphere(bm, subdivisions=4, radius=1.0)
    off = Vector((seed * 13.1, seed * 7.7, seed * 3.3))
    for v in bm.verts:
        n = v.co.normalized()
        d = 1 + 0.32 * noise.fractal(n * 1.4 + off, 0.6, 2.2, 4) + 0.08 * noise.noise(n * 6 + off)
        # flat-ish facets: quantize slightly along a few planes
        co = n * d
        co.z = max(co.z, -0.35)
        v.co = Vector((co.x * sx, co.y * sy, (co.z + 0.35) * sz))
    obj_from_bm(bm, "rock", "stone")
    export(name)


# ------------------------------------------------------------------ generator
def generator():
    reset()
    # skid base
    for y in (-0.42, 0.42):
        prim("cube", "dark", loc=(0, y, 0.07), scale=(0.75, 0.06, 0.07))
    prim("cube", "metal", loc=(0, 0, 0.17), scale=(0.7, 0.48, 0.04))
    # engine block + head
    prim("cube", "metal", loc=(-0.12, 0, 0.47), scale=(0.42, 0.33, 0.27))
    prim("cube", "metal", loc=(-0.12, 0, 0.8), scale=(0.36, 0.26, 0.07))
    for k in range(3):
        x = -0.38 + k * 0.26
        prim("cylinder", "metal", loc=(x, 0, 0.95), vertices=12, radius=0.085, depth=0.24)
        prim("cylinder", "rust", loc=(x, 0, 1.1), vertices=10, radius=0.03, depth=0.16)
        prim("cube", "dark", loc=(x, 0, 1.18), scale=(0.07, 0.07, 0.02))
    # cooling fins
    for k in range(6):
        prim("cube", "dark", loc=(-0.12, -0.34, 0.3 + k * 0.07), scale=(0.38, 0.015, 0.012))
    # flywheel + belt guard
    prim("cylinder", "rust", loc=(-0.12, 0.38, 0.5), rot=(math.pi / 2, 0, 0), vertices=24, radius=0.3, depth=0.07)
    prim("cylinder", "dark", loc=(-0.12, 0.43, 0.5), rot=(math.pi / 2, 0, 0), vertices=12, radius=0.07, depth=0.06)
    # fuel tank
    prim("cylinder", "metal", loc=(0.48, 0, 0.5), rot=(math.pi / 2, 0, 0), vertices=18, radius=0.21, depth=0.62)
    prim("cylinder", "dark", loc=(0.48, 0, 0.73), vertices=10, radius=0.05, depth=0.06)
    # control box + gauges
    prim("cube", "dark", loc=(0.48, -0.36, 0.95), scale=(0.15, 0.06, 0.13))
    prim("cylinder", "bulb", loc=(0.43, -0.43, 0.98), rot=(math.pi / 2, 0, 0), vertices=12, radius=0.035, depth=0.01)
    prim("cylinder", "bulb", loc=(0.53, -0.43, 0.98), rot=(math.pi / 2, 0, 0), vertices=12, radius=0.035, depth=0.01)
    cyl_between((0.48, -0.36, 0.82), (0.48, -0.3, 0.2), 0.025, "dark")
    # exhaust pipe
    tube([((-0.5, 0.2, 0.75), None), ((-0.62, 0.2, 0.85), 0), ((-0.64, 0.2, 1.3), 1), ((-0.6, 0.2, 1.38), 2)],
         [0.05, 0.05, 0.05, 0.06], "rust", subsurf=1)
    # light pole
    cyl_between((0.15, 0.3, 0.75), (0.15, 0.3, 1.72), 0.03, "dark")
    prim("cylinder", "dark", loc=(0.15, 0.3, 1.74), vertices=12, radius=0.11, depth=0.05)
    # cables
    tube([((0.3, -0.2, 0.9), None), ((0.1, -0.45, 0.6), 0), ((-0.2, -0.55, 0.22), 1), ((-0.6, -0.5, 0.08), 2), ((-0.9, -0.6, 0.03), 3)],
         [0.025] * 5, "rope", subsurf=1)
    tube([((0.33, 0.25, 0.9), None), ((0.15, 0.32, 1.0), 0), ((0.15, 0.3, 1.2), 1)], [0.02] * 3, "rope", subsurf=1)
    export("generator")


# ------------------------------------------------------------------ hook (Blender y -> Godot -z)
def hook():
    reset()
    # base: wooden posts in a stone pile
    for k in range(7):
        a = k / 7 * math.tau
        prim("ico_sphere", "stone", loc=(math.cos(a) * 0.45, math.sin(a) * 0.45, 0.08), subdivisions=2,
             radius=R.uniform(0.17, 0.26), scale=(1.2, 1, 0.7), smooth=True)
    prim("cube", "wood", loc=(0, 0, 1.75), scale=(0.13, 0.13, 1.75))
    prim("cube", "wood", loc=(0.5, 0, 3.38), scale=(0.68, 0.1, 0.09))
    brace = cyl_between((0.08, 0, 2.7), (0.62, 0, 3.3), 0.06, "wood", verts=6)
    # rusty bands + bolts
    prim("cube", "rust", loc=(0, 0, 3.38), scale=(0.16, 0.16, 0.12))
    prim("cube", "rust", loc=(0, 0, 1.2), scale=(0.15, 0.15, 0.05))
    # chain
    for k in range(4):
        prim("torus", "rust", loc=(0.9, 0, 3.27 - k * 0.075), rot=(0, 0, (k % 2) * math.pi / 2),
             major_radius=0.04, minor_radius=0.012, major_segments=10, minor_segments=6)
    # the hook: shank then curve with a sharp tip
    pts = [((0.9, 0, 3.0), None), ((0.9, 0, 2.82), 0)]
    rad = [0.03, 0.03]
    for k in range(1, 10):
        th = math.pi + k / 9 * math.pi * 1.25
        pts.append(((1.02 + math.cos(th) * 0.12, 0, 2.82 + math.sin(th) * 0.12), len(pts) - 1))
        rad.append(0.03 * (1 - k / 11))
    tube(pts, rad, "rust", subsurf=2)
    export("hook")


if __name__ == "__main__":
    pine("pine_a", 10.5, 7, 1)
    pine("pine_b", 8.5, 6, 2)
    pine("pine_c", 12.0, 8, 3)
    dead_tree("dead_a", 4)
    dead_tree("dead_b", 9)
    rock("rock_a", 1, 1.3, 1.0, 0.8)
    rock("rock_b", 2, 1.0, 0.9, 1.0)
    rock("rock_c", 3, 1.6, 0.8, 0.6)
    generator()
    hook()
