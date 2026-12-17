"""
EIDIS 지식 코어 – Blender 5.x 절차적 장면 (2026-12-17 DECHIVE "코어를 누르면 확 커져서 저장된 지식을 그래프뷰처럼")

생각: 코어 자체가 '접혀 있는 지식 그래프'다.
  - 겉껍질 = 점(지식 하나)과 선(이어짐)으로 된 구. 누르면 이 점들이 펼쳐져 그래프 화면이 된다.
  - 가운데 = 뜨거운 핵 (이디스의 판단).
  - 둘레 = 기울어진 고리 셋(눈금·끊긴 호), 떠다니는 데이터 조각, 먼지.
10초(240프레임 @24fps) 끊김 없는 반복.

사용법:
  blender -b -P eidis_core.py -- --still out.png [--frame 60] [--alpha]
  blender -b -P eidis_core.py -- --anim /dir/frame_ [--alpha]
"""
import bpy, bmesh, math, random, sys
from mathutils import Vector, Matrix

argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
def arg(name, default=None):
    return argv[argv.index(name) + 1] if name in argv else default

FPS, LOOP = 24, 240
SIZE = int(arg("--size", "1080"))
GOLD = (1.0, 0.55, 0.12, 1)
AMBER = (1.0, 0.36, 0.04, 1)
HOT = (1.0, 0.86, 0.62, 1)
CYAN = (0.35, 0.85, 1.0, 1)
random.seed(17)

# ───────── 초기화
for ob in list(bpy.data.objects):
    bpy.data.objects.remove(ob, do_unlink=True)
for coll in (bpy.data.meshes, bpy.data.materials, bpy.data.curves, bpy.data.lights, bpy.data.cameras):
    for d in list(coll):
        coll.remove(d)
scn = bpy.context.scene
scn.frame_start, scn.frame_end = 1, LOOP
scn.render.fps = FPS
scn.render.resolution_x = scn.render.resolution_y = SIZE
for eng in ("BLENDER_EEVEE", "BLENDER_EEVEE_NEXT"):
    try:
        scn.render.engine = eng; break
    except Exception:
        pass
try:
    scn.eevee.taa_render_samples = 32
except Exception:
    pass
scn.view_settings.view_transform = "Standard"
scn.view_settings.look = "None"
scn.render.film_transparent = "--alpha" in argv
world = bpy.data.worlds.new("w") if not scn.world else scn.world
scn.world = world
world.use_nodes = True
bg = world.node_tree.nodes.get("Background")
bg.inputs[0].default_value = (0.004, 0.006, 0.012, 1)
bg.inputs[1].default_value = 1.0

# ───────── 재료: 빛만 내는 것 (알파로 은은하게)
def emit(name, color, strength, alpha=1.0):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    for n in list(nt.nodes):
        nt.nodes.remove(n)
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    em = nt.nodes.new("ShaderNodeEmission")
    em.inputs["Color"].default_value = color
    em.inputs["Strength"].default_value = strength
    if alpha < 1.0:
        tr = nt.nodes.new("ShaderNodeBsdfTransparent")
        mix = nt.nodes.new("ShaderNodeMixShader")
        mix.inputs[0].default_value = alpha
        nt.links.new(tr.outputs[0], mix.inputs[1])
        nt.links.new(em.outputs[0], mix.inputs[2])
        nt.links.new(mix.outputs[0], out.inputs[0])
        try:
            m.surface_render_method = "BLENDED"
        except Exception:
            m.blend_method = "BLEND"
    else:
        nt.links.new(em.outputs[0], out.inputs[0])
    return m

M_NODE = emit("node", GOLD, 4.0)
M_NODE_HOT = emit("node_hot", HOT, 7.0)
M_NODE_CY = emit("node_cyan", CYAN, 5.0)
M_EDGE = emit("edge", AMBER, 1.6, 0.6)
M_EDGE_FAINT = emit("edge_faint", AMBER, 1.0, 0.3)
M_RING = emit("ring", GOLD, 2.6, 0.9)
M_TICK = emit("tick", AMBER, 2.0, 0.7)
M_FRAG = emit("frag", GOLD, 1.8, 0.5)
M_CORE = emit("core", HOT, 18.0)
M_HALO = emit("halo", AMBER, 1.2, 0.14)
M_DUST = emit("dust", GOLD, 3.0, 0.7)

def new_obj(name, data, mat=None, parent=None):
    ob = bpy.data.objects.new(name, data)
    scn.collection.objects.link(ob)
    if mat:
        ob.data.materials.append(mat)
    if parent:
        ob.parent = parent
    return ob

def empty(name, parent=None):
    ob = bpy.data.objects.new(name, None)
    scn.collection.objects.link(ob)
    if parent:
        ob.parent = parent
    return ob

def curve_obj(name, polylines, depth, mat, parent=None, closed=False):
    cu = bpy.data.curves.new(name, "CURVE")
    cu.dimensions = "3D"
    cu.bevel_depth = depth
    cu.bevel_resolution = 1
    for pts in polylines:
        sp = cu.splines.new("POLY")
        sp.points.add(len(pts) - 1)
        for i, p in enumerate(pts):
            sp.points[i].co = (p[0], p[1], p[2], 1)
        sp.use_cyclic_u = closed
    return new_obj(name, cu, mat, parent)

def spheres(name, centers, radii, mat, parent=None, subdiv=1):
    bm = bmesh.new()
    for c, r in zip(centers, radii):
        bmesh.ops.create_icosphere(bm, subdivisions=subdiv, radius=r, matrix=Matrix.Translation(c))
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    for p in me.polygons:
        p.use_smooth = True
    return new_obj(name, me, mat, parent)

def fib_sphere(n, r, jitter=0.0):
    pts = []
    g = math.pi * (3 - math.sqrt(5))
    for i in range(n):
        y = 1 - 2 * (i + 0.5) / n
        rr = math.sqrt(1 - y * y)
        a = g * i
        v = Vector((math.cos(a) * rr, math.sin(a) * rr, y))
        pts.append(v * (r * (1 + random.uniform(-jitter, jitter))))
    return pts

root = empty("EIDIS_core")

# ───────── 겉껍질: 지식 그래프가 접혀 있는 구 (점 = 지식, 선 = 이어짐)
shell = empty("graph_shell", root)
N = 260
pts = fib_sphere(N, 1.0, 0.025)
edges = set()
for i, p in enumerate(pts):
    near = sorted(range(N), key=lambda j: (pts[j] - p).length)[1:4]
    for j in near:
        edges.add(tuple(sorted((i, j))))
# 몇 개는 멀리 건너뛰는 연결 (다른 주제끼리 이어짐) — 구 안쪽을 가로지른다
far = []
for _ in range(26):
    i, j = random.sample(range(N), 2)
    a, b = pts[i], pts[j]
    mid = (a + b) * 0.5 * 0.55
    far.append([a, a.lerp(mid, 0.5), mid, b.lerp(mid, 0.5), b])
curve_obj("graph_edges", [[pts[i], pts[j]] for i, j in edges], 0.0026, M_EDGE, shell)
curve_obj("graph_far", far, 0.0018, M_EDGE_FAINT, shell)
hub = set(random.sample(range(N), 22))
cy = set(random.sample([i for i in range(N) if i not in hub], 10))
spheres("graph_nodes", [pts[i] for i in range(N) if i not in hub and i not in cy],
        [random.uniform(0.009, 0.016) for i in range(N) if i not in hub and i not in cy], M_NODE, shell)
spheres("graph_hubs", [pts[i] for i in hub], [random.uniform(0.016, 0.024) for _ in hub], M_NODE_HOT, shell, 2)
spheres("graph_cyan", [pts[i] for i in cy], [0.014 for _ in cy], M_NODE_CY, shell)

# 안쪽 껍질: 더 작고 빽빽한 두 번째 층 (반대로 돈다)
inner = empty("inner_shell", root)
ipts = fib_sphere(120, 0.55, 0.05)
iedges = set()
for i, p in enumerate(ipts):
    for j in sorted(range(len(ipts)), key=lambda j: (ipts[j] - p).length)[1:3]:
        iedges.add(tuple(sorted((i, j))))
curve_obj("inner_edges", [[ipts[i], ipts[j]] for i, j in iedges], 0.0018, M_EDGE_FAINT, inner)
spheres("inner_nodes", ipts, [0.008] * len(ipts), M_NODE, inner)

# ───────── 핵
spheres("core", [Vector((0, 0, 0))], [0.13], M_CORE, root, 3)
spheres("core_halo1", [Vector((0, 0, 0))], [0.22], M_HALO, root, 3)
spheres("core_halo2", [Vector((0, 0, 0))], [0.34], M_HALO, root, 3)
# 핵에서 겉껍질 허브로 뻗는 빛줄기
curve_obj("spokes", [[Vector((0, 0, 0)), pts[i] * 0.97] for i in list(hub)[:12]], 0.0022, M_EDGE_FAINT, shell)

# ───────── 고리 셋 (끊긴 호 + 눈금), 서로 다른 기울기
def ring(name, r, tilt, gaps, ticks, parent):
    holder = empty(name, parent)
    holder.rotation_euler = tilt
    arcs, cur, seg = [], 0.0, 2 * math.pi / gaps
    for g in range(gaps):
        a0 = g * seg + random.uniform(0.04, 0.12)
        a1 = (g + 1) * seg - random.uniform(0.04, 0.16)
        n = max(4, int((a1 - a0) * 40))
        arcs.append([Vector((math.cos(a0 + (a1 - a0) * k / n) * r, math.sin(a0 + (a1 - a0) * k / n) * r, 0)) for k in range(n + 1)])
    curve_obj(name + "_arcs", arcs, 0.006, M_RING, holder)
    tk = []
    for t in range(ticks):
        a = 2 * math.pi * t / ticks
        L = 0.05 if t % 6 == 0 else 0.022
        d = Vector((math.cos(a), math.sin(a), 0))
        tk.append([d * (r + 0.02), d * (r + 0.02 + L)])
    curve_obj(name + "_ticks", tk, 0.0022, M_TICK, holder)
    return holder

rings = [
    ring("ring_a", 1.5, (math.radians(16), 0, 0), 5, 144, root),
    ring("ring_b", 1.3, (math.radians(48), 0, math.radians(38)), 3, 96, root),
    ring("ring_c", 1.18, (math.radians(46), 0, math.radians(-40)), 7, 72, root),
]
spinners = [empty("spin_" + r.name, r.parent) for r in rings]
for s, r in zip(spinners, rings):
    s.rotation_euler = r.rotation_euler
    for c in list(r.children):
        c.parent = s
    r.rotation_euler = (0, 0, 0)

# ───────── 떠다니는 데이터 조각 (곡면 위 짧은 띠·칸)
frag = empty("fragments", root)
strips = []
for _ in range(70):
    r = random.uniform(1.04, 1.42)
    th = random.uniform(0, 2 * math.pi)
    ph = random.uniform(-1.2, 1.2)
    ln = random.uniform(0.08, 0.32)
    n = 6
    line = []
    for k in range(n + 1):
        t = th + ln * k / n
        line.append(Vector((math.cos(ph) * math.cos(t) * r, math.cos(ph) * math.sin(t) * r, math.sin(ph) * r)))
    strips.append(line)
    if random.random() < 0.45:   # 짝을 이루는 두 번째 줄 (칸처럼 보이게)
        strips.append([v * 1.025 for v in line])
curve_obj("frag_strips", strips, 0.0035, M_FRAG, frag)

# 먼지
dust = [Vector((random.gauss(0, 0.9), random.gauss(0, 0.9), random.gauss(0, 0.9))) for _ in range(160)]
spheres("dust", dust, [random.uniform(0.003, 0.007) for _ in dust], M_DUST, root, 1)

# ───────── 움직임 (240프레임에서 딱 맞게 돈다)
def spin(ob, axis, turns):
    ob.rotation_mode = "XYZ"
    base = list(ob.rotation_euler)
    ob.keyframe_insert("rotation_euler", frame=1)
    v = base[:]
    v[axis] += 2 * math.pi * turns
    ob.rotation_euler = v
    ob.keyframe_insert("rotation_euler", frame=LOOP + 1)
    for fc in (ob.animation_data.action.fcurves if hasattr(ob.animation_data.action, "fcurves") else []):
        for kp in fc.keyframe_points:
            kp.interpolation = "LINEAR"

def linear_all():
    for ob in scn.objects:
        ad = ob.animation_data
        if not ad or not ad.action:
            continue
        try:
            curves = ad.action.fcurves
        except AttributeError:
            curves = [fc for layer in ad.action.layers for strip in layer.strips for bag in strip.channelbags for fc in bag.fcurves]
        for fc in curves:
            for kp in fc.keyframe_points:
                kp.interpolation = "LINEAR"

spin(shell, 2, 1)
spin(inner, 2, -2)
spin(frag, 2, 1)
spin(spinners[0], 2, 1)
spin(spinners[1], 2, -1)
spin(spinners[2], 2, 2)
linear_all()

# 핵 맥박 (두 번 숨 쉰다)
core_em = M_CORE.node_tree.nodes["Emission"].inputs["Strength"]
for f in range(1, LOOP + 2, 10):
    core_em.default_value = 18 + 6 * math.sin(2 * math.pi * 2 * (f - 1) / LOOP)
    core_em.keyframe_insert("default_value", frame=f)

# ───────── 카메라
cam_data = bpy.data.cameras.new("cam")
cam_data.lens = 60
cam = bpy.data.objects.new("cam", cam_data)
scn.collection.objects.link(cam)
cam.location = (0.0, -6.2, 1.1)
cam.rotation_euler = (math.radians(80), 0, 0)
scn.camera = cam
root.rotation_euler = (math.radians(8), math.radians(-6), 0)

# ───────── 블룸 (Blender 5: 합성 노드 그룹)
scn.render.use_compositing = True
ng = bpy.data.node_groups.new("glow", "CompositorNodeTree")
scn.compositing_node_group = ng
rl = ng.nodes.new("CompositorNodeRLayers")
gl = ng.nodes.new("CompositorNodeGlare")
gl.inputs["Type"].default_value = "Bloom"
try:
    gl.inputs["Threshold"].default_value = 1.0
    gl.inputs["Strength"].default_value = 0.75
    gl.inputs["Size"].default_value = 0.8
except Exception as e:
    print("glare opts:", e)
outn = ng.nodes.new("NodeGroupOutput")
ng.interface.new_socket("Image", in_out="OUTPUT", socket_type="NodeSocketColor")
ng.links.new(rl.outputs["Image"], gl.inputs["Image"])
ng.links.new(gl.outputs["Image"], outn.inputs[0])

if arg("--save"):
    bpy.ops.wm.save_as_mainfile(filepath=arg("--save"))
if arg("--still"):
    scn.frame_set(int(arg("--frame", "60")))
    scn.render.filepath = arg("--still")
    bpy.ops.render.render(write_still=True)
    print("WROTE", arg("--still"))
if arg("--anim"):
    scn.render.filepath = arg("--anim")
    scn.render.image_settings.file_format = "PNG"
    if "--alpha" in argv:
        scn.render.image_settings.color_mode = "RGBA"
    bpy.ops.render.render(animation=True)
    print("WROTE ANIM", arg("--anim"))
