"""Generate Fogbound's survivor and killer as rigged, animated GLB models with Blender (bpy).

Run:  python3 tools/make_characters.py [--preview]
Writes godot/models/survivor.glb and godot/models/killer.glb (and preview PNGs with --preview).
Characters face -Y in Blender, which becomes +Z in Godot.
"""
import math, sys, os
import bpy, bmesh
from mathutils import Vector, Matrix

OUT = os.path.join(os.path.dirname(__file__), "..", "godot", "models")
PREVIEW = "--preview" in sys.argv
FPS = 24


def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.context.scene.render.fps = FPS


def material(name, color, rough=0.8, metal=0.0, emit=None):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = (*color, 1)
    b.inputs["Roughness"].default_value = rough
    b.inputs["Metallic"].default_value = metal
    if emit:
        b.inputs["Emission Color"].default_value = (*emit, 1)
        b.inputs["Emission Strength"].default_value = 6.0
    return m


# ---------------------------------------------------------------- skeleton spec
# joint name -> (position, parent joint, skin radius (x, y))
def survivor_joints(s=1.0, hunch=0.0):
    J = {
        "hips": ((0, 0, 0.95), None, (0.165, 0.115)),
        "spine": ((0, 0.01, 1.12), "hips", (0.15, 0.105)),
        "chest": ((0, 0.0 - hunch * 0.6, 1.32), "spine", (0.185, 0.115)),
        "neck": ((0, 0.01 - hunch, 1.5), "chest", (0.055, 0.055)),
        "head": ((0, -0.01 - hunch, 1.62), "neck", (0.1, 0.115)),
        "headtop": ((0, 0.0 - hunch, 1.77), "head", (0.085, 0.09)),
    }
    for side, sx in (("L", 1), ("R", -1)):
        J[f"shoulder.{side}"] = ((sx * 0.2, 0.01 - hunch * 0.5, 1.44), "chest", (0.062, 0.062))
        J[f"elbow.{side}"] = ((sx * 0.25, 0.03 - hunch * 0.3, 1.17), f"shoulder.{side}", (0.048, 0.048))
        J[f"wrist.{side}"] = ((sx * 0.27, 0.0, 0.94), f"elbow.{side}", (0.038, 0.034))
        J[f"hand.{side}"] = ((sx * 0.275, -0.01, 0.84), f"wrist.{side}", (0.045, 0.025))
        J[f"hip.{side}"] = ((sx * 0.1, 0, 0.9), "hips", (0.088, 0.088))
        J[f"knee.{side}"] = ((sx * 0.11, -0.02, 0.5), f"hip.{side}", (0.062, 0.066))
        J[f"ankle.{side}"] = ((sx * 0.115, 0.01, 0.09), f"knee.{side}", (0.048, 0.05))
        J[f"toe.{side}"] = ((sx * 0.115, -0.15, 0.03), f"ankle.{side}", (0.046, 0.03))
    if s != 1.0:
        J = {k: (tuple(c * s for c in p), par, (r[0] * s, r[1] * s)) for k, (p, par, r) in J.items()}
    return J


def build_body(J, name):
    """Organic body from the joint graph using Blender's Skin modifier + subdivision."""
    me = bpy.data.meshes.new(name)
    ob = bpy.data.objects.new(name, me)
    bpy.context.collection.objects.link(ob)
    names = list(J.keys())
    bm = bmesh.new()
    verts = {n: bm.verts.new(Vector(J[n][0])) for n in names}
    for n in names:
        par = J[n][1]
        if par:
            bm.edges.new((verts[par], verts[n]))
    bm.to_mesh(me)
    bm.free()
    sk = ob.modifiers.new("skin", "SKIN")
    sk.use_smooth_shade = True
    for i, n in enumerate(names):
        sv = me.skin_vertices[0].data[i]
        sv.radius = J[n][2]
        sv.use_root = (n == "hips")
    sub = ob.modifiers.new("sub", "SUBSURF")
    sub.levels = 3
    sub.render_levels = 3
    bpy.context.view_layer.objects.active = ob
    ob.select_set(True)
    bpy.ops.object.modifier_apply(modifier="skin")
    bpy.ops.object.modifier_apply(modifier="sub")
    bpy.ops.object.shade_smooth()
    return ob


# bones: (bone name, head joint, tail joint)
BONES = [("hips", "hips", "spine"), ("spine", "spine", "chest"), ("chest", "chest", "neck"),
         ("neck", "neck", "head"), ("head", "head", "headtop")]
for _s in ("L", "R"):
    BONES += [(f"upperarm.{_s}", f"shoulder.{_s}", f"elbow.{_s}"), (f"forearm.{_s}", f"elbow.{_s}", f"wrist.{_s}"),
              (f"hand.{_s}", f"wrist.{_s}", f"hand.{_s}"), (f"thigh.{_s}", f"hip.{_s}", f"knee.{_s}"),
              (f"shin.{_s}", f"knee.{_s}", f"ankle.{_s}"), (f"foot.{_s}", f"ankle.{_s}", f"toe.{_s}")]
PARENT = {"spine": "hips", "chest": "spine", "neck": "chest", "head": "neck"}
for _s in ("L", "R"):
    PARENT.update({f"upperarm.{_s}": "chest", f"forearm.{_s}": f"upperarm.{_s}", f"hand.{_s}": f"forearm.{_s}",
                   f"thigh.{_s}": "hips", f"shin.{_s}": f"thigh.{_s}", f"foot.{_s}": f"shin.{_s}"})


def build_rig(J, name):
    arm = bpy.data.armatures.new(name + "_rig")
    rig = bpy.data.objects.new(name + "_rig", arm)
    bpy.context.collection.objects.link(rig)
    bpy.context.view_layer.objects.active = rig
    bpy.ops.object.mode_set(mode="EDIT")
    for bn, a, b in BONES:
        eb = arm.edit_bones.new(bn)
        eb.head = Vector(J[a][0])
        eb.tail = Vector(J[b][0])
        eb.align_roll(Vector((0, -1, 0)))   # every bone's Z axis points forward
    for bn, pn in PARENT.items():
        arm.edit_bones[bn].parent = arm.edit_bones[pn]
        arm.edit_bones[bn].use_connect = False
    bpy.ops.object.mode_set(mode="OBJECT")
    return rig


def skin_to_rig(body, rig):
    bpy.ops.object.select_all(action="DESELECT")
    body.select_set(True)
    rig.select_set(True)
    bpy.context.view_layer.objects.active = rig
    bpy.ops.object.parent_set(type="ARMATURE_AUTO")


def attach(obj, rig, bone):
    """Rigidly attach a prop to a bone."""
    obj.parent = rig
    obj.parent_type = "BONE"
    obj.parent_bone = bone
    pb = rig.pose.bones[bone]
    obj.matrix_parent_inverse = (rig.matrix_world @ pb.matrix @ Matrix.Translation((0, pb.length, 0))).inverted()


def paint_regions(body, rules):
    """Assign material slots per face by position. rules: list of (material, test(center))."""
    me = body.data
    for m, _ in rules:
        me.materials.append(m)
    for poly in me.polygons:
        c = poly.center
        for i, (_, test) in enumerate(rules):
            if test(c):
                poly.material_index = i
                break


def prim(kind, loc, scale, mat, rot=(0, 0, 0), **kw):
    if kind == "sphere":
        bpy.ops.mesh.primitive_uv_sphere_add(segments=24, ring_count=14, location=loc, rotation=rot)
    elif kind == "cube":
        bpy.ops.mesh.primitive_cube_add(location=loc, rotation=rot)
    elif kind == "cyl":
        bpy.ops.mesh.primitive_cylinder_add(vertices=kw.get("verts", 20), location=loc, rotation=rot)
    elif kind == "cone":
        bpy.ops.mesh.primitive_cone_add(vertices=kw.get("verts", 24), radius1=kw.get("r1", 1), radius2=kw.get("r2", 0.5), depth=kw.get("depth", 1), location=loc, rotation=rot)
    o = bpy.context.active_object
    o.scale = scale
    bpy.ops.object.transform_apply(scale=True)
    if kw.get("smooth", True):
        bpy.ops.object.shade_smooth()
    if kw.get("bevel"):
        bv = o.modifiers.new("bv", "BEVEL")
        bv.width = kw["bevel"]
        bv.segments = 3
    o.data.materials.append(mat)
    return o


# ---------------------------------------------------------------- animation helpers
class Animator:
    """Keys bone rotations as 'swing' (forward/back, + = tail moves forward) and 'spread' (+ = away from body)."""

    def __init__(self, rig):
        self.rig = rig
        self.sign = {}
        for b in rig.data.bones:
            m = b.matrix_local.to_3x3()
            x, y, z = m.col[0], m.col[1], m.col[2]
            fwd = x.cross(y)            # tail motion for +rotation about local X
            side = z.cross(y)           # tail motion for +rotation about local Z
            out = 1 if b.head_local.x >= 0 else -1
            self.sign[b.name] = (1 if fwd.y < 0 else -1, 1 if side.x * out > 0 else -1)
        for pb in rig.pose.bones:
            pb.rotation_mode = "XYZ"

    def new(self, name):
        act = bpy.data.actions.new(name)
        act.use_fake_user = True
        self.rig.animation_data_create()
        self.rig.animation_data.action = act
        for pb in self.rig.pose.bones:
            pb.rotation_euler = (0, 0, 0)
            pb.location = (0, 0, 0)
        return act

    def key(self, frame, pose, hips_drop=0.0, hips_fwd=0.0):
        for pb in self.rig.pose.bones:
            v = pose.get(pb.name, 0)
            v = v if isinstance(v, tuple) else (v, 0)
            sw, sp = v[0], v[1]
            tw = v[2] if len(v) > 2 else 0
            s1, s2 = self.sign[pb.name]
            pb.rotation_euler = (math.radians(sw) * s1, math.radians(tw), math.radians(sp) * s2)
            pb.keyframe_insert("rotation_euler", frame=frame)
            if pb.name == "hips":
                pb.location = (0, -hips_drop, 0)    # local Y = up for the hips bone
                pb.keyframe_insert("location", frame=frame)

    def cycle(self, name, frames, fn):
        """fn(phase 0..1) -> (pose dict, hips_drop, hips_fwd). Keys every 2 frames, loops."""
        self.new(name)
        for f in range(0, frames + 1, 2):
            pose, drop, fwd = fn((f % frames) / frames)
            self.key(f + 1, pose, drop, fwd)


def gait(p, amp_leg, amp_knee, amp_arm, elbow, lean, bounce, crouch=0.0, run=False, injured=False, twist=8.0):
    """Walk/run cycle. Phase p: left thigh forward at p=.25. Knees bend on the SWINGING leg."""
    th = p * math.tau
    s, c = math.sin(th), math.cos(th)
    pose = {}
    for side, k in (("L", 1), ("R", -1)):
        sk, ck = s * k, c * k
        amp = amp_leg
        if injured and side == "R":
            amp *= 0.8                       # shorter step on the hurt leg
        pose[f"thigh.{side}"] = amp * sk + crouch * 55 + (8 if run else 2)
        swing = max(0.0, ck) ** 0.8          # leg travelling forward
        stance = max(0.0, -ck)
        knee = amp_knee * swing + (12 if run else 5) * stance ** 2 + crouch * 90 + 4
        if run:
            knee += 25 * max(0.0, -sk) * swing  # back kick right after push-off
        pose[f"shin.{side}"] = -knee
        # toe lifts during swing, pushes off at the end of stance
        pose[f"foot.{side}"] = knee * 0.3 - 18 * max(0.0, -sk) * stance - crouch * 30
        arm = amp_arm
        if injured and side == "L":
            # clutching the wound
            pose["upperarm.L"] = (25 + 4 * s, 18, 0)
            pose["forearm.L"] = 115
            continue
        pose[f"upperarm.{side}"] = (-arm * sk + (12 if run else 3), 8 + (4 if run else 0))
        pose[f"forearm.{side}"] = elbow + arm * 0.35 * max(0.0, -sk) - arm * 0.15 * max(0.0, sk)
    hurt = 14 if injured else 0
    pose["hips"] = (0, 2.5 * c * (1.6 if injured else 1), twist * s)
    pose["spine"] = (lean * 0.6 + crouch * 20 + hurt, 0, -twist * 0.4 * s)
    pose["chest"] = (lean * 0.4 + hurt * 0.6, 0, -twist * 0.9 * s)
    pose["neck"] = (-lean * 0.55 - hurt * 0.8, 0, twist * 0.5 * s)
    pose["head"] = (-lean * 0.2, 0, twist * 0.3 * s)
    if run:
        drop = bounce * 0.045 * (1 - abs(s))         # low at mid-stance, high in flight
    else:
        drop = bounce * 0.03 * abs(s)                 # low at contact, high at passing
    if injured:
        drop += 0.035 * max(0.0, s)                   # dip when landing on the hurt leg
    return pose, drop + crouch * 0.38, 0.0


def drop_pose(p):
    """Pull a standing pallet down: reach up, yank it down with the whole body, recover. 0.5 s."""
    def ease(t):
        t = max(0.0, min(1.0, t))
        return t * t * (3 - 2 * t)
    reach = ease(p / 0.3)
    yank = ease((p - 0.3) / 0.35)
    back = ease((p - 0.7) / 0.3)
    arm = 30 + 120 * reach - 110 * yank - 20 * back
    pose = {
        "spine": (-8 * reach + 35 * yank - 20 * back, 0, 0),
        "chest": (-6 * reach + 15 * yank - 8 * back, 0, 0),
        "neck": (10 * reach - 25 * yank + 12 * back, 0, 0),
    }
    for side, k in (("L", 1), ("R", -1)):
        pose[f"upperarm.{side}"] = (arm, 14 - 6 * yank)
        pose[f"forearm.{side}"] = 15 + 25 * yank
        pose[f"hand.{side}"] = 20 * yank
    # step into it with the left leg, right leg braced behind
    pose["thigh.L"] = 25 * reach + 15 * yank - 30 * back
    pose["shin.L"] = -(15 + 30 * yank - 35 * back)
    pose["thigh.R"] = -15 * reach - 5 * yank + 15 * back
    pose["shin.R"] = -(10 + 10 * yank)
    return pose, 0.1 * yank * (1 - back), 0.0


def vault_pose(p):
    """Window vault, 0..1: reach for the sill, swing the body over on the hands, land running."""
    def seg(a, b):
        return max(0.0, min(1.0, (p - a) / (b - a)))
    def ease(t):
        return t * t * (3 - 2 * t)
    reach, over, land = ease(seg(0.0, 0.25)), ease(seg(0.2, 0.6)), ease(seg(0.55, 1.0))
    body = 15 + 30 * reach + 12 * over - 57 * land                     # whole-body pitch forward
    pose = {
        "hips": (body, 0, 0),
        "spine": (10 * reach - 10 * land, 0, 0),
        "chest": (10 * reach, 0, 0),
        "neck": (-30 * reach - 20 * over + 50 * land, 0, 0),
    }
    for side, k in (("L", 1), ("R", -1)):
        # arms reach down to the sill and push off
        pose[f"upperarm.{side}"] = (75 * reach - 70 * over + (-10 if k > 0 else 25) * land, 12)
        pose[f"forearm.{side}"] = 10 + 20 * over + 50 * land
        # legs tuck up and over, then reach for the ground
        tuck = math.sin(min(1.0, seg(0.15, 0.75)) * math.pi)
        lead = 1.0 if k > 0 else 0.7
        pose[f"thigh.{side}"] = 105 * tuck * lead - body * 0.3 + (30 if k > 0 else -15) * land
        pose[f"shin.{side}"] = -(110 * tuck + 20 * land)
        pose[f"foot.{side}"] = 20 * tuck
    return pose, 0.12 * reach * (1 - land), 0.0


def make_anims(rig, killer=False):
    A = Animator(rig)
    A.cycle("idle", 48, lambda p: ({"chest": 2 * math.sin(p * math.tau), "neck": -1.5 * math.sin(p * math.tau),
                                    "upperarm.L": (0, 6), "upperarm.R": (0, 6), "forearm.L": 8, "forearm.R": 8,
                                    "spine": 12 if killer else 0}, 0.005 * math.sin(p * math.tau), 0))
    A.cycle("walk", 20, lambda p: gait(p, 30, 55, 22, 12, 14 if killer else 4, 1))
    A.cycle("run", 16, lambda p: gait(p, 45, 100, 50, 85, 22 if killer else 15, 1, run=True, twist=10))
    if not killer:
        A.cycle("crouch", 28, lambda p: gait(p, 18, 30, 10, 40, 30, 0.3, crouch=1.0))
        A.cycle("walk_hurt", 22, lambda p: gait(p, 26, 45, 18, 15, 8, 1, injured=True))
        A.cycle("run_hurt", 16, lambda p: gait(p, 42, 90, 45, 85, 20, 1, run=True, injured=True, twist=9))
        A.cycle("vault", 24, vault_pose)
        A.cycle("pallet_drop", 12, drop_pose)
        A.cycle("crawl", 40, lambda p: ({"hips": 82, "spine": -10, "neck": -55,
                                          "upperarm.L": 150 + 25 * math.sin(p * math.tau), "upperarm.R": 150 - 25 * math.sin(p * math.tau),
                                          "forearm.L": 20, "forearm.R": 20, "thigh.L": -8 + 10 * math.sin(p * math.tau),
                                          "thigh.R": -8 - 10 * math.sin(p * math.tau), "shin.L": -20, "shin.R": -20}, 0.72, 0.0))
        A.cycle("repair", 16, lambda p: ({"spine": 20, "chest": 10, "neck": -10, "thigh.L": 35, "thigh.R": 20, "shin.L": -60, "shin.R": -40,
                                           "upperarm.L": 60 + 8 * math.sin(p * math.tau), "upperarm.R": 55 - 8 * math.sin(p * math.tau),
                                           "forearm.L": 50, "forearm.R": 55}, 0.18, 0.0))
        # impaled through the left shoulder: left hand grips the hook overhead, the rest hangs and struggles
        A.cycle("hooked", 48, lambda p: ({
            "upperarm.L": (150 + 6 * math.sin(p * math.tau), 22), "forearm.L": 75 + 8 * math.sin(p * math.tau),
            "hand.L": 25,
            "upperarm.R": (14 + 6 * math.sin(p * math.tau + 1), 10), "forearm.R": 22, "hand.R": 10,
            "spine": (4, 7), "chest": (3, 5), "neck": (32 + 4 * math.sin(p * math.tau), -12), "head": (8, -6),
            "thigh.L": 14 + 7 * math.sin(p * math.tau), "thigh.R": 4 - 7 * math.sin(p * math.tau),
            "shin.L": -28, "shin.R": -16, "foot.L": 35, "foot.R": 30}, 0.0, 0.0))
        A.cycle("carried", 16, lambda p: ({"upperarm.L": 40 * math.sin(p * math.tau), "upperarm.R": -40 * math.sin(p * math.tau),
                                            "thigh.L": 20 * math.sin(p * math.tau), "thigh.R": -20 * math.sin(p * math.tau),
                                            "shin.L": -30, "shin.R": -30, "neck": 20}, 0.0, 0.0))
        A.cycle("slide", 24, lambda p: ({"spine": -25, "chest": -10, "thigh.L": 70, "thigh.R": 55, "shin.L": -20, "shin.R": -50,
                                          "upperarm.L": (-30, 30), "upperarm.R": (-35, 30)}, 0.25, 0.0))
    else:
        A.cycle("swing", 20, lambda p: ({"spine": 18, "chest": 10 - 25 * min(1, p * 3) + 35 * max(0, p * 3 - 1),
                                          "upperarm.R": (175 - 230 * max(0, min(1, (p - 0.3) * 4)), 15), "forearm.R": 30,
                                          "upperarm.L": (25, 10), "thigh.L": 30, "shin.L": -25, "thigh.R": -15}, 0.05, 0.0))
        A.cycle("stun", 24, lambda p: ({"spine": -15 + 8 * math.sin(p * math.tau), "neck": 20, "upperarm.L": (150, 25), "upperarm.R": (150, 25),
                                         "forearm.L": 100, "forearm.R": 100, "thigh.L": 10, "shin.L": -20}, 0.03, 0.0))
        A.cycle("carry", 32, lambda p: gait(p, 22, 35, 0, 10, 10, 1) if False else _carry(p))
        A.cycle("break", 12, lambda p: ({"spine": 35, "chest": 10, "upperarm.L": (120 - 90 * abs(math.sin(p * math.pi)), 10),
                                          "upperarm.R": (120 - 90 * abs(math.sin(p * math.pi)), 10), "forearm.L": 30, "forearm.R": 30,
                                          "thigh.R": 25 * abs(math.sin(p * math.pi)), "shin.R": -30}, 0.08, 0.0))
    rig.animation_data.action = None


def _carry(p):
    pose, drop, fwd = gait(p, 22, 35, 0, 10, 10, 1)
    pose["upperarm.L"] = (165, 12)
    pose["forearm.L"] = 60
    return pose, drop, fwd


# ---------------------------------------------------------------- characters
def make_survivor():
    reset()
    J = survivor_joints()
    body = build_body(J, "survivor")
    jacket = material("jacket", (0.07, 0.3, 0.32), 0.7)
    jeans = material("jeans", (0.08, 0.1, 0.18), 0.85)
    skin = material("skin", (0.72, 0.5, 0.36), 0.6)
    shoes = material("shoes", (0.05, 0.04, 0.035), 0.7)
    hairm = material("hair", (0.12, 0.07, 0.04), 0.6)
    eye = material("eye", (0.02, 0.02, 0.02), 0.3)
    paint_regions(body, [
        (shoes, lambda c: c.z < 0.13),
        (skin, lambda c: c.z > 1.49 or (abs(c.x) > 0.22 and c.z < 0.99)),
        (jeans, lambda c: c.z < 0.97),
        (jacket, lambda c: True),
    ])
    parts = []
    # hair cap and fringe
    parts.append((prim("sphere", (0, 0.015, 1.7), (0.112, 0.125, 0.085), hairm), "head"))
    parts.append((prim("sphere", (0, -0.07, 1.735), (0.09, 0.05, 0.035), hairm), "head"))
    # eyes, nose
    for sx in (-0.04, 0.04):
        parts.append((prim("sphere", (sx, -0.105, 1.64), (0.016, 0.01, 0.012), eye), "head"))
    parts.append((prim("sphere", (0, -0.12, 1.61), (0.016, 0.02, 0.025), skin), "head"))
    # jacket collar + backpack with straps
    parts.append((prim("cyl", (0, 0.0, 1.47), (0.12, 0.11, 0.04), jacket), "chest"))
    pack = material("pack", (0.24, 0.17, 0.11), 0.85)
    parts.append((prim("cube", (0, 0.17, 1.25), (0.15, 0.07, 0.2), pack, bevel=0.03), "chest"))
    parts.append((prim("cube", (0, 0.215, 1.15), (0.12, 0.03, 0.08), pack, bevel=0.02), "chest"))
    return J, body, parts


def make_killer():
    reset()
    J = survivor_joints(s=1.2, hunch=0.12)
    # bulkier killer
    J = {k: (p, par, (r[0] * 1.25, r[1] * 1.2)) if k in ("chest", "spine", "hips", "shoulder.L", "shoulder.R", "elbow.L", "elbow.R")
         else (p, par, r) for k, (p, par, r) in J.items()}
    body = build_body(J, "killer")
    coat = material("coat", (0.06, 0.05, 0.045), 0.9)
    apron = material("apron", (0.3, 0.05, 0.04), 0.7)
    flesh = material("flesh", (0.35, 0.27, 0.22), 0.7)
    boots = material("boots", (0.04, 0.035, 0.03), 0.8)
    mask = material("mask", (0.82, 0.8, 0.72), 0.55)
    glow = material("glow", (1, 0.05, 0.05), 0.4, emit=(1, 0.04, 0.03))
    steel = material("steel", (0.7, 0.7, 0.72), 0.3, 0.9)
    handle = material("handle", (0.2, 0.12, 0.07), 0.8)
    pants = material("pants", (0.08, 0.07, 0.065), 0.9)
    paint_regions(body, [
        (boots, lambda c: c.z < 0.16),
        (flesh, lambda c: c.z > 1.83 or (abs(c.x) > 0.3 and c.z < 1.18)),
        (apron, lambda c: c.y < -0.1 and 1.08 < c.z < 1.62 and abs(c.x) < 0.17),
        (coat, lambda c: c.z > 0.62),
        (pants, lambda c: True),
    ])
    parts = []
    hz, hy = 1.93, -0.15
    # white mask with glowing eye slits and stitched mouth, hood behind
    parts.append((prim("sphere", (0, hy - 0.06, hz + 0.01), (0.12, 0.08, 0.15), mask), "head"))
    for sx in (-0.05, 0.05):
        parts.append((prim("cube", (sx, hy - 0.135, hz + 0.04), (0.03, 0.01, 0.009), glow, smooth=False), "head"))
    parts.append((prim("cube", (0, hy - 0.14, hz - 0.07), (0.05, 0.006, 0.004), handle, smooth=False), "head"))
    for i in range(5):
        parts.append((prim("cube", (-0.04 + i * 0.02, hy - 0.142, hz - 0.07), (0.002, 0.006, 0.015), handle, smooth=False), "head"))
    parts.append((prim("sphere", (0, hy + 0.04, hz + 0.05), (0.15, 0.14, 0.17), coat), "head"))
    # long coat skirt + bloody apron
    # coat tails hanging from the back of the hips
    # cleaver in the right hand
    hx, hy2, hz2 = J["hand.R"][0]
    parts.append((prim("cyl", (hx, hy2, hz2 - 0.02), (0.022, 0.022, 0.09), handle, verts=10), "hand.R"))
    parts.append((prim("cube", (hx, hy2 - 0.13, hz2 - 0.2), (0.008, 0.16, 0.13), steel, bevel=0.004, smooth=False), "hand.R"))
    return J, body, parts


def finish(name, J, body, parts, killer):
    rig = build_rig(J, name)
    skin_to_rig(body, rig)
    for obj, bone in parts:
        attach(obj, rig, bone)
    make_anims(rig, killer)
    os.makedirs(OUT, exist_ok=True)
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.export_scene.gltf(filepath=os.path.join(OUT, f"{name}.glb"), export_format="GLB",
                              export_animations=True, export_animation_mode="ACTIONS", export_apply=False)
    if PREVIEW:
        preview(name, rig)
    if "--strip" in sys.argv:
        strip(name, rig, ["hooked"] if not killer else ["run", "walk"])


def preview(name, rig):
    scn = bpy.context.scene
    scn.render.engine = "CYCLES"
    scn.cycles.samples = 24
    scn.cycles.device = "CPU"
    scn.render.resolution_x = 900
    scn.render.resolution_y = 520
    world = bpy.data.worlds.new("w")
    world.use_nodes = True
    world.node_tree.nodes["Background"].inputs[0].default_value = (0.06, 0.07, 0.09, 1)
    scn.world = world
    bpy.ops.object.light_add(type="AREA", location=(1.5, -3, 3.5))
    bpy.context.active_object.data.energy = 600
    bpy.ops.object.light_add(type="AREA", location=(-2, 1, 2.5))
    bpy.context.active_object.data.energy = 200
    tall = 1.25 if name == "killer" else 1.0
    bpy.ops.object.camera_add(location=(2.4 * tall, -5.0 * tall, 1.25 * tall), rotation=(math.radians(86), 0, math.radians(25)))
    scn.camera = bpy.context.active_object
    acts = ["idle", "run", "walk", "crawl", "hooked"] if name == "survivor" else ["idle", "run", "swing", "stun", "carry"]
    for act in acts:
        rig.animation_data.action = bpy.data.actions[act]
        scn.frame_set(6)
        scn.render.filepath = f"/tmp/preview_{name}_{act}.png"
        bpy.ops.render.render(write_still=True)


def strip(name, rig, acts):
    """Fast side-view filmstrips (Workbench) for checking animation cycles."""
    scn = bpy.context.scene
    scn.render.engine = "BLENDER_WORKBENCH"
    scn.render.resolution_x = 220
    scn.render.resolution_y = 300
    scn.display.shading.light = "STUDIO"
    scn.display.shading.color_type = "MATERIAL"
    bpy.ops.object.camera_add(location=(5.5, -0.3, 1.0), rotation=(math.radians(90), 0, math.radians(90)))
    cam = bpy.context.active_object
    cam.data.type = "ORTHO"
    cam.data.ortho_scale = 2.9
    scn.camera = cam
    for act in acts:
        a = bpy.data.actions[act]
        rig.animation_data.action = a
        n0, n1 = int(a.frame_range[0]), int(a.frame_range[1])
        for i in range(8):
            scn.frame_set(n0 + round((n1 - n0) * i / 8))
            scn.render.filepath = f"/tmp/strip_{name}_{act}_{i}.png"
            bpy.ops.render.render(write_still=True)


if __name__ == "__main__":
    for nm, fn, k in (("survivor", make_survivor, False), ("killer", make_killer, True)):
        J, body, parts = fn()
        finish(nm, J, body, parts, k)
        print("built", nm)
