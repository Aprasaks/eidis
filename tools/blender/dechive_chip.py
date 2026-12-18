"""
DECHIVE 칩 – Blender 5.x, Cycles (2026-12-18)

DECHIVE: "중간에 DECHIVE라는 칩을 두고 빛나는 걸 움직이는 3D로."
  - 어두운 회로판 위 가운데 칩 (윗면에 DECHIVE 글자가 빛남, 사방에 다리)
  - 칩 다리에서 회로선이 사방으로 뻗음 (곧게 → 45° 꺾임 → 곧게, 끝에 패드)
  - 빛 알갱이가 칩에서 바깥으로 회로선을 타고 흐름 (10초 끊김 없는 반복)
반사용 조명: Poly Haven studio_small_09 (CC0), ~/Desktop/eidis-brand/concepts/core/assets/

사용법:
  blender -b -P dechive_chip.py -- --still out.png [--size 1080] [--samples 96] [--frame 1]
  blender -b -P dechive_chip.py -- --anim /dir/f_ [--size 1080] [--samples 48]
"""
import bpy, math, os, random, sys

argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
def arg(name, default=None):
    return argv[argv.index(name) + 1] if name in argv else default

ASSETS = os.path.expanduser(arg("--assets", "~/Desktop/eidis-brand/concepts/core/assets"))
SIZE = int(arg("--size", "1080"))
FPS, LOOP = 24, 240
CYAN = (0.10, 0.85, 1.0, 1)
random.seed(7)
bpy.context.preferences.edit.keyframe_new_interpolation_type = "LINEAR"

for ob in list(bpy.data.objects):
    bpy.data.objects.remove(ob, do_unlink=True)
for coll in (bpy.data.meshes, bpy.data.materials, bpy.data.curves, bpy.data.lights, bpy.data.cameras, bpy.data.worlds):
    for d in list(coll):
        coll.remove(d)
scn = bpy.context.scene
scn.frame_start, scn.frame_end = 1, LOOP
scn.render.fps = FPS
scn.render.resolution_x = int(arg("--w", SIZE)); scn.render.resolution_y = int(arg("--h", SIZE))
PLATE = "--plate" in argv  # 빛 알갱이 없는 바탕 그림 (앱이 빛을 직접 그림)
scn.render.engine = "CYCLES"
try:
    pr = bpy.context.preferences.addons["cycles"].preferences
    pr.compute_device_type = "METAL"; pr.get_devices()
    for d in pr.devices:
        d.use = True
    scn.cycles.device = "GPU"
except Exception as e:
    print("gpu:", e)
scn.cycles.samples = int(arg("--samples", "96"))
scn.cycles.use_denoising = True
scn.view_settings.view_transform = "AgX"

# ───────── 세상: 카메라엔 어둠, 반사엔 스튜디오
w = bpy.data.worlds.new("w"); scn.world = w; w.use_nodes = True
nt = w.node_tree; nt.nodes.clear()
env = nt.nodes.new("ShaderNodeTexEnvironment")
env.image = bpy.data.images.load(os.path.join(ASSETS, "studio_small_09_2k.hdr"), check_existing=True)
bh = nt.nodes.new("ShaderNodeBackground"); bh.inputs["Strength"].default_value = 0.5
bd = nt.nodes.new("ShaderNodeBackground"); bd.inputs["Color"].default_value = (0.002, 0.006, 0.01, 1)
lp = nt.nodes.new("ShaderNodeLightPath"); mx = nt.nodes.new("ShaderNodeMixShader"); wo = nt.nodes.new("ShaderNodeOutputWorld")
nt.links.new(env.outputs["Color"], bh.inputs["Color"]); nt.links.new(lp.outputs["Is Camera Ray"], mx.inputs[0])
nt.links.new(bh.outputs[0], mx.inputs[1]); nt.links.new(bd.outputs[0], mx.inputs[2]); nt.links.new(mx.outputs[0], wo.inputs["Surface"])

# ───────── 재질
def principled(name, color, metal=0.0, rough=0.5, coat=0.0):
    m = bpy.data.materials.new(name); m.use_nodes = True
    b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = color; b.inputs["Metallic"].default_value = metal
    b.inputs["Roughness"].default_value = rough; b.inputs["Coat Weight"].default_value = coat
    return m

def emit(name, color, strength):
    m = bpy.data.materials.new(name); m.use_nodes = True
    n = m.node_tree; n.nodes.clear()
    e = n.nodes.new("ShaderNodeEmission"); e.inputs["Color"].default_value = color; e.inputs["Strength"].default_value = strength
    o = n.nodes.new("ShaderNodeOutputMaterial"); n.links.new(e.outputs[0], o.inputs["Surface"])
    return m

def board_mat():
    """회로판: 짙은 청록 + 아주 옅은 격자 (판 무늬) + 코팅 광택."""
    m = principled("board", (0.006, 0.02, 0.028, 1), 0.0, 0.45, 0.6)
    n = m.node_tree; b = n.nodes["Principled BSDF"]
    tc = n.nodes.new("ShaderNodeTexCoord")
    br = n.nodes.new("ShaderNodeTexBrick"); br.inputs["Scale"].default_value = 1.6
    br.inputs["Mortar Size"].default_value = 0.004; br.inputs["Color1"].default_value = (0.006, 0.02, 0.028, 1)
    br.inputs["Color2"].default_value = (0.008, 0.024, 0.032, 1); br.inputs["Mortar"].default_value = (0.012, 0.04, 0.05, 1)
    br.inputs["Brick Width"].default_value = 0.5; br.inputs["Row Height"].default_value = 0.5; br.offset = 0.0
    n.links.new(tc.outputs["Object"], br.inputs["Vector"]); n.links.new(br.outputs["Color"], b.inputs["Base Color"])
    return m

def trace_mat():
    """회로선: 흐린 청록 바탕 + 칩에서 바깥으로 흐르는 빛 알갱이.
    U = 선을 따라 0→1. 머리 = fract(2t + 랜덤), 머리 뒤로 꼬리가 짧게 남음."""
    m = bpy.data.materials.new("trace"); m.use_nodes = True
    n = m.node_tree; n.nodes.clear()
    L = lambda a, b: n.links.new(a, b)
    def math_(op, a=None, b=None):
        x = n.nodes.new("ShaderNodeMath"); x.operation = op
        if a is not None:
            (L(a, x.inputs[0]) if not isinstance(a, (int, float)) else x.inputs[0].__setattr__("default_value", a))
        if b is not None:
            (L(b, x.inputs[1]) if not isinstance(b, (int, float)) else x.inputs[1].__setattr__("default_value", b))
        return x.outputs[0]
    tc = n.nodes.new("ShaderNodeTexCoord"); sep = n.nodes.new("ShaderNodeSeparateXYZ")
    L(tc.outputs["UV"], sep.inputs[0]); u = sep.outputs["X"]
    oi = n.nodes.new("ShaderNodeObjectInfo")
    tv = n.nodes.new("ShaderNodeValue"); tv.label = "time"
    tv.outputs[0].default_value = 0.0; tv.outputs[0].keyframe_insert("default_value", frame=1)
    tv.outputs[0].default_value = 1.0; tv.outputs[0].keyframe_insert("default_value", frame=LOOP + 1)
    # 선마다 속도 2바퀴 또는 3바퀴 (정수 → 반복 끊김 없음)
    spd = math_("ADD", math_("FLOOR", math_("MULTIPLY", oi.outputs["Random"], 2.0)), 2.0)
    head = math_("FRACT", math_("ADD", math_("MULTIPLY", tv.outputs[0], spd), math_("MULTIPLY", oi.outputs["Random"], 7.0)))
    d = math_("FRACT", math_("SUBTRACT", head, u))          # 머리에서 뒤로 잰 거리
    tail = math_("POWER", math_("MAXIMUM", math_("SUBTRACT", 1.0, math_("DIVIDE", d, 0.16)), 0.0), 2.0)
    strength = math_("ADD", math_("MULTIPLY", tail, 0.0 if PLATE else 30.0), 0.35)
    e = n.nodes.new("ShaderNodeEmission"); e.inputs["Color"].default_value = CYAN
    L(strength, e.inputs["Strength"])
    # 바탕은 살짝 금속 동선처럼 (빛 없을 때 반사)
    b = n.nodes.new("ShaderNodeBsdfPrincipled"); b.inputs["Base Color"].default_value = (0.05, 0.25, 0.3, 1)
    b.inputs["Metallic"].default_value = 1.0; b.inputs["Roughness"].default_value = 0.3
    ad = n.nodes.new("ShaderNodeAddShader"); L(b.outputs[0], ad.inputs[0]); L(e.outputs[0], ad.inputs[1])
    o = n.nodes.new("ShaderNodeOutputMaterial"); L(ad.outputs[0], o.inputs["Surface"])
    return m

M_BOARD = board_mat()
M_BOARD.node_tree.nodes["Principled BSDF"].inputs["Coat Weight"].default_value = 0.25
M_TRACE = trace_mat()
M_CHIP = principled("chip", (0.012, 0.014, 0.018, 1), 0.2, 0.25, 1.0)
M_CHIP_TOP = principled("chip_top", (0.02, 0.025, 0.03, 1), 0.6, 0.38, 0.4)
M_PIN = principled("pin", (0.85, 0.88, 0.9, 1), 1.0, 0.18)
M_PAD = principled("pad", (0.75, 0.8, 0.82, 1), 1.0, 0.25)
M_PADGLOW = emit("pad_glow", CYAN, 4.0)
M_EDGE = emit("edge", CYAN, 6.0)
M_TEXT = emit("text", (0.75, 0.97, 1.0, 1), 9.0)

def put(ob, mat, bevel=0.0):
    if mat:
        ob.data.materials.append(mat)
    if bevel:
        bv = ob.modifiers.new("bv", "BEVEL"); bv.width = bevel; bv.segments = 3; bv.limit_method = "ANGLE"
    return ob

def box(loc, size, mat, bevel=0.0, rot=0.0):
    bpy.ops.mesh.primitive_cube_add(size=1, location=loc, rotation=(0, 0, rot))
    ob = bpy.context.object; ob.scale = size; bpy.ops.object.transform_apply(scale=True)
    return put(ob, mat, bevel)

def disc(loc, r, depth, mat, verts=48):
    bpy.ops.mesh.primitive_cylinder_add(vertices=verts, radius=r, depth=depth, location=loc)
    return put(bpy.context.object, mat)

# ───────── 판
bpy.ops.mesh.primitive_plane_add(size=60, location=(0, 0, 0))
put(bpy.context.object, M_BOARD)

# ───────── 칩
H = 0.9  # 칩 반너비
box((0, 0, 0.11), (2 * H, 2 * H, 0.2), M_CHIP, bevel=0.03)
box((0, 0, 0.215), (2 * H - 0.3, 2 * H - 0.3, 0.02), M_CHIP_TOP, bevel=0.008)
# 칩 둘레 빛 테두리 (판 위)
for s in (1, -1):
    box((0, s * (H + 0.32), 0.004), (2 * H + 0.66, 0.025, 0.006), M_EDGE)
    box((s * (H + 0.32), 0, 0.004), (0.025, 2 * H + 0.66, 0.006), M_EDGE)
# 글자
fc = bpy.data.curves.new("label", "FONT"); fc.body = "DECHIVE"
fc.align_x = "CENTER"; fc.align_y = "CENTER"; fc.size = 0.36; fc.extrude = 0.006
try:
    fc.font = bpy.data.fonts.load("/System/Library/Fonts/Supplemental/Arial Bold.ttf", check_existing=True)
except Exception as e:
    print("font:", e)
fc.space_character = 1.08
lab = bpy.data.objects.new("label", fc); scn.collection.objects.link(lab); lab.location = (0, 0, 0.228)
lab.data.materials.append(M_TEXT)

# ───────── 다리 + 회로선
PINS = 9
pitch = (2 * H - 0.36) / (PINS - 1)
traces = []
for side in range(4):
    rot = side * math.pi / 2
    c, s_ = math.cos(rot), math.sin(rot)
    R = lambda x, y: (x * c - y * s_, x * s_ + y * c)
    for i in range(PINS):
        p = -H + 0.18 + i * pitch
        # 다리
        px, py = R(H + 0.09, p)
        box((px, py, 0.05), (0.18, 0.05, 0.03) if side % 2 == 0 else (0.05, 0.18, 0.03), M_PIN, bevel=0.006)
        # 경로: 곧게 → 45° 바깥쪽으로 꺾임 → 곧게
        sign = 1 if p > 1e-6 else (-1 if p < -1e-6 else random.choice((1, -1)))
        # 바깥 다리일수록 먼저·더 크게 꺾음 → 선끼리 절대 안 겹침
        x0 = H + 0.2
        x1 = x0 + 0.25 + (H - abs(p)) * 0.7
        bend = 0.25 + abs(p) * 1.5
        x2 = x1 + bend
        y2 = p + sign * bend
        x3 = x2 + 0.8 + random.random() * 2.4
        pts = [(x0, p), (x1, p), (x2, y2), (x3, y2)]
        traces.append([R(*q) for q in pts])

def make_trace(pts, idx):
    cu = bpy.data.curves.new(f"tr{idx}", "CURVE"); cu.dimensions = "3D"
    cu.bevel_depth = 0.014; cu.bevel_resolution = 2; cu.use_fill_caps = True
    sp = cu.splines.new("POLY"); sp.points.add(len(pts) - 1)
    for k, (x, y) in enumerate(pts):
        sp.points[k].co = (x, y, 0.012, 1)
    ob = bpy.data.objects.new(f"tr{idx}", cu); scn.collection.objects.link(ob)
    cu.materials.append(M_TRACE)
    # 끝 패드: 금속 고리 + 빛
    ex, ey = pts[-1]
    disc((ex, ey, 0.01), 0.06, 0.02, M_PAD)
    disc((ex, ey, 0.021), 0.032, 0.004, M_PADGLOW)

for k, t in enumerate(traces):
    make_trace(t, k)

# 칩 아래 빛 (판과 다리를 실제로 비춤)
ld = bpy.data.lights.new("glow", "AREA"); ld.energy = 60; ld.color = CYAN[:3]; ld.size = 2.2
li = bpy.data.objects.new("glow", ld); scn.collection.objects.link(li); li.location = (0, 0, 0.6)
li.rotation_euler = (math.pi, 0, 0)
ld2 = bpy.data.lights.new("key", "AREA"); ld2.energy = 30; ld2.size = 4
li2 = bpy.data.objects.new("key", ld2); scn.collection.objects.link(li2); li2.location = (-3, -3, 5); li2.visible_glossy = False
tk = li2.constraints.new("TRACK_TO"); tgt0 = bpy.data.objects.new("o", None); scn.collection.objects.link(tgt0)
tk.target = tgt0; tk.track_axis = "TRACK_NEGATIVE_Z"; tk.up_axis = "UP_Y"

# ───────── 카메라
cd = bpy.data.cameras.new("cam"); cd.lens = float(arg("--lens", "42"))
cam = bpy.data.objects.new("cam", cd); scn.collection.objects.link(cam)
cam.location = tuple(float(v) for v in arg("--cam", "0,-5.2,6.8").split(","))
tr = cam.constraints.new("TRACK_TO"); tr.target = tgt0; tr.track_axis = "TRACK_NEGATIVE_Z"; tr.up_axis = "UP_Y"
scn.camera = cam
cd.dof.use_dof = True; cd.dof.focus_object = tgt0; cd.dof.aperture_fstop = 2.8

# ───────── 블룸
scn.render.use_compositing = True
ng = bpy.data.node_groups.new("glow", "CompositorNodeTree"); scn.compositing_node_group = ng
rl = ng.nodes.new("CompositorNodeRLayers"); gl = ng.nodes.new("CompositorNodeGlare")
gl.inputs["Type"].default_value = "Bloom"
try:
    gl.inputs["Threshold"].default_value = 1.2; gl.inputs["Strength"].default_value = 0.5; gl.inputs["Size"].default_value = 0.8
except Exception as e:
    print("glare opts:", e)
outn = ng.nodes.new("NodeGroupOutput"); ng.interface.new_socket("Image", in_out="OUTPUT", socket_type="NodeSocketColor")
ng.links.new(rl.outputs["Image"], gl.inputs["Image"]); ng.links.new(gl.outputs["Image"], outn.inputs[0])

if arg("--paths"):
    # 회로선·패드·칩을 화면 좌표(0~1, 위가 0)로 내보냄 → 앱이 그 위에 빛을 그림
    import json
    from bpy_extras.object_utils import world_to_camera_view
    from mathutils import Vector
    bpy.context.view_layer.update()
    def sc(x, y, z=0.012):
        v = world_to_camera_view(scn, cam, Vector((x, y, z)))
        return [round(v.x, 5), round(1 - v.y, 5)]
    data = {"w": scn.render.resolution_x, "h": scn.render.resolution_y,
            "chip": [sc(x, y, 0.21) for x, y in ((-H, -H), (H, -H), (H, H), (-H, H))],
            "center": sc(0, 0, 0.22),
            "traces": [{"pts": [sc(x, y) for x, y in t], "end": list(t[-1]),
                        "ang": round(math.degrees(math.atan2(t[-1][1], t[-1][0])), 2)} for t in traces]}
    with open(arg("--paths"), "w") as f:
        json.dump(data, f)
    print("PATHS", arg("--paths"))
if arg("--save"):
    bpy.ops.wm.save_as_mainfile(filepath=os.path.expanduser(arg("--save")))
if arg("--still"):
    scn.frame_set(int(arg("--frame", "1")))
    scn.render.filepath = arg("--still")
    bpy.ops.render.render(write_still=True)
    print("WROTE", arg("--still"))
if arg("--anim"):
    scn.render.filepath = arg("--anim")
    scn.render.image_settings.file_format = "PNG"
    bpy.ops.render.render(animation=True)
