"""
EIDIS 코어 – Blender 5.x 절차적 장면 (2026-12-17)

DECHIVE: "점하고 선이 너무 돋보인다. 진짜 뭔가 코어 같은 느낌이어야 한다."
→ 점·선 그래프 대신 '살아 있는 원자로 심장'.
  - 핵: 끓는 플라스마 공 두 겹 (서로 반대로 돌며 무늬가 섞인다)
  - 핵 둘레를 감는 빛 줄기 (빠르게 도는 짧은 호들)
  - 보호막 세 겹: 구 표면을 나눈 곡면 판들 (일부 빠짐), 판 안은 유리처럼 희미하고 테두리만 은은히 빛남
  - 적도 띠: 칸이 새겨진 두꺼운 고리
  - 안개: 핵 빛이 공기 중에 번지는 부피 빛
나중에 누르면 이 껍질이 열리고 안에서 지식 지도가 펼쳐진다 (앱에서).
10초(240프레임 @24fps) 끊김 없는 반복: 모든 회전이 정수 바퀴.

사용법:
  blender -b -P eidis_core.py -- --still out.png [--frame 60] [--alpha] [--size 1080]
  blender -b -P eidis_core.py -- --anim /dir/f_ [--alpha]
"""
import bpy, bmesh, math, random, sys
from mathutils import Vector, Matrix

argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
def arg(name, default=None):
    return argv[argv.index(name) + 1] if name in argv else default

FPS, LOOP = 24, 240
SIZE = int(arg("--size", "1080"))
GOLD = (1.0, 0.52, 0.10, 1)
AMBER = (1.0, 0.30, 0.03, 1)
HOT = (1.0, 0.80, 0.50, 1)
random.seed(23)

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
for k, v in (("taa_render_samples", 48), ("volumetric_tile_size", "4"), ("volumetric_samples", 64), ("volumetric_end", 20.0)):
    try:
        setattr(scn.eevee, k, v)
    except Exception:
        pass
scn.view_settings.view_transform = "Standard"
scn.view_settings.look = "None"
scn.render.film_transparent = "--alpha" in argv
if not scn.world:
    scn.world = bpy.data.worlds.new("w")
scn.world.use_nodes = True
bgn = scn.world.node_tree.nodes.get("Background")
bgn.inputs[0].default_value = (0.003, 0.004, 0.008, 1)

# ───────── 재료 도우미
def mat(name):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    for n in list(nt.nodes):
        nt.nodes.remove(n)
    return m, nt, nt.nodes.new("ShaderNodeOutputMaterial")

def blended(m):
    try:
        m.surface_render_method = "BLENDED"
    except Exception:
        m.blend_method = "BLEND"
    try:
        m.use_backface_culling = False
    except Exception:
        pass

def plasma(name, scale, strength, alpha_cut=None):
    """끓는 무늬: 물체 좌표 노이즈 → 색 띠 → 빛. 물체가 돌면 무늬가 따라 돈다 (반복 끊김 없음)."""
    m, nt, out = mat(name)
    tc = nt.nodes.new("ShaderNodeTexCoord")
    nz = nt.nodes.new("ShaderNodeTexNoise")
    nz.inputs["Scale"].default_value = scale
    nz.inputs["Detail"].default_value = 10
    nz.inputs["Roughness"].default_value = 0.62
    try:
        nz.inputs["Distortion"].default_value = 0.6
    except Exception:
        pass
    nt.links.new(tc.outputs["Object"], nz.inputs["Vector"])
    ramp = nt.nodes.new("ShaderNodeValToRGB")
    cr = ramp.color_ramp
    cr.elements[0].position, cr.elements[0].color = 0.32, (0.35, 0.05, 0.0, 1)
    cr.elements[1].position, cr.elements[1].color = 0.72, HOT
    mid = cr.elements.new(0.52); mid.color = GOLD
    nt.links.new(nz.outputs["Fac"], ramp.inputs["Fac"])
    fr = nt.nodes.new("ShaderNodeFresnel"); fr.inputs["IOR"].default_value = 1.35
    mul = nt.nodes.new("ShaderNodeMath"); mul.operation = "MULTIPLY_ADD"
    nt.links.new(fr.outputs[0], mul.inputs[0]); mul.inputs[1].default_value = -0.6; mul.inputs[2].default_value = 1.0
    st = nt.nodes.new("ShaderNodeMath"); st.operation = "MULTIPLY"
    nt.links.new(mul.outputs[0], st.inputs[0]); st.inputs[1].default_value = strength
    em = nt.nodes.new("ShaderNodeEmission")
    nt.links.new(ramp.outputs["Color"], em.inputs["Color"]); nt.links.new(st.outputs[0], em.inputs["Strength"])
    if alpha_cut is None:
        nt.links.new(em.outputs[0], out.inputs[0])
        return m
    # 바깥 겹: 노이즈 밝은 곳만 남긴다 (불꽃이 겉으로 일렁이는 느낌)
    mr = nt.nodes.new("ShaderNodeMapRange")
    mr.inputs["From Min"].default_value = alpha_cut; mr.inputs["From Max"].default_value = alpha_cut + 0.18
    nt.links.new(nz.outputs["Fac"], mr.inputs["Value"])
    tr = nt.nodes.new("ShaderNodeBsdfTransparent")
    mix = nt.nodes.new("ShaderNodeMixShader")
    nt.links.new(mr.outputs[0], mix.inputs[0]); nt.links.new(tr.outputs[0], mix.inputs[1]); nt.links.new(em.outputs[0], mix.inputs[2])
    nt.links.new(mix.outputs[0], out.inputs[0])
    blended(m)
    return m

def panel_mat(name, body, edge, strength, line_n=7):
    """곡면 판: UV 테두리는 빛나고, 안은 희미한 유리 + 가는 결."""
    m, nt, out = mat(name)
    uv = nt.nodes.new("ShaderNodeUVMap")
    sep = nt.nodes.new("ShaderNodeSeparateXYZ")
    nt.links.new(uv.outputs[0], sep.inputs[0])
    def edge_of(sock):
        a = nt.nodes.new("ShaderNodeMath"); a.operation = "SUBTRACT"; nt.links.new(sock, a.inputs[0]); a.inputs[1].default_value = 0.5
        b = nt.nodes.new("ShaderNodeMath"); b.operation = "ABSOLUTE"; nt.links.new(a.outputs[0], b.inputs[0])
        return b.outputs[0]
    mx = nt.nodes.new("ShaderNodeMath"); mx.operation = "MAXIMUM"
    nt.links.new(edge_of(sep.outputs[0]), mx.inputs[0]); nt.links.new(edge_of(sep.outputs[1]), mx.inputs[1])
    e = nt.nodes.new("ShaderNodeMapRange"); e.inputs["From Min"].default_value = 0.43; e.inputs["From Max"].default_value = 0.5
    nt.links.new(mx.outputs[0], e.inputs["Value"])
    # 가는 결 (판 안쪽 가로줄)
    wv = nt.nodes.new("ShaderNodeMath"); wv.operation = "MULTIPLY"; nt.links.new(sep.outputs[1], wv.inputs[0]); wv.inputs[1].default_value = line_n * math.pi * 2
    sn = nt.nodes.new("ShaderNodeMath"); sn.operation = "SINE"; nt.links.new(wv.outputs[0], sn.inputs[0])
    ln = nt.nodes.new("ShaderNodeMapRange"); ln.inputs["From Min"].default_value = 0.9; ln.inputs["From Max"].default_value = 1.0
    nt.links.new(sn.outputs[0], ln.inputs["Value"])
    lsc = nt.nodes.new("ShaderNodeMath"); lsc.operation = "MULTIPLY"; nt.links.new(ln.outputs[0], lsc.inputs[0]); lsc.inputs[1].default_value = 0.35
    amt = nt.nodes.new("ShaderNodeMath"); amt.operation = "MAXIMUM"; nt.links.new(e.outputs[0], amt.inputs[0]); nt.links.new(lsc.outputs[0], amt.inputs[1])
    a2 = nt.nodes.new("ShaderNodeMath"); a2.operation = "ADD"; nt.links.new(amt.outputs[0], a2.inputs[0]); a2.inputs[1].default_value = body
    cl = nt.nodes.new("ShaderNodeMath"); cl.operation = "MINIMUM"; nt.links.new(a2.outputs[0], cl.inputs[0]); cl.inputs[1].default_value = 1.0
    em = nt.nodes.new("ShaderNodeEmission"); em.inputs["Color"].default_value = edge; em.inputs["Strength"].default_value = strength
    tr = nt.nodes.new("ShaderNodeBsdfTransparent")
    mix = nt.nodes.new("ShaderNodeMixShader")
    nt.links.new(cl.outputs[0], mix.inputs[0]); nt.links.new(tr.outputs[0], mix.inputs[1]); nt.links.new(em.outputs[0], mix.inputs[2])
    nt.links.new(mix.outputs[0], out.inputs[0])
    blended(m)
    return m

def emit(name, color, strength, alpha=1.0):
    m, nt, out = mat(name)
    em = nt.nodes.new("ShaderNodeEmission"); em.inputs["Color"].default_value = color; em.inputs["Strength"].default_value = strength
    if alpha >= 1:
        nt.links.new(em.outputs[0], out.inputs[0]); return m
    tr = nt.nodes.new("ShaderNodeBsdfTransparent"); mix = nt.nodes.new("ShaderNodeMixShader"); mix.inputs[0].default_value = alpha
    nt.links.new(tr.outputs[0], mix.inputs[1]); nt.links.new(em.outputs[0], mix.inputs[2]); nt.links.new(mix.outputs[0], out.inputs[0])
    blended(m); return m

def haze(name, density, strength):
    m, nt, out = mat(name)
    v = nt.nodes.new("ShaderNodeVolumePrincipled")
    v.inputs["Color"].default_value = (1, 0.5, 0.15, 1)
    v.inputs["Emission Color"].default_value = GOLD
    # 가운데일수록 진하게: 물체 좌표 길이로 감쇠
    tc = nt.nodes.new("ShaderNodeTexCoord"); ln = nt.nodes.new("ShaderNodeVectorMath"); ln.operation = "LENGTH"
    nt.links.new(tc.outputs["Object"], ln.inputs[0])
    mr = nt.nodes.new("ShaderNodeMapRange"); mr.inputs["From Min"].default_value = 0.25; mr.inputs["From Max"].default_value = 1.0
    mr.inputs["To Min"].default_value = 1.0; mr.inputs["To Max"].default_value = 0.0
    nt.links.new(ln.outputs["Value"], mr.inputs["Value"])
    pw = nt.nodes.new("ShaderNodeMath"); pw.operation = "POWER"; nt.links.new(mr.outputs[0], pw.inputs[0]); pw.inputs[1].default_value = 2.2
    md = nt.nodes.new("ShaderNodeMath"); md.operation = "MULTIPLY"; nt.links.new(pw.outputs[0], md.inputs[0]); md.inputs[1].default_value = density
    nt.links.new(md.outputs[0], v.inputs["Density"])
    me = nt.nodes.new("ShaderNodeMath"); me.operation = "MULTIPLY"; nt.links.new(pw.outputs[0], me.inputs[0]); me.inputs[1].default_value = strength
    nt.links.new(me.outputs[0], v.inputs["Emission Strength"])
    nt.links.new(v.outputs[0], out.inputs["Volume"])
    return m

# ───────── 물체 도우미
def link(ob, parent=None):
    scn.collection.objects.link(ob)
    if parent:
        ob.parent = parent
    return ob

def empty(name, parent=None):
    return link(bpy.data.objects.new(name, None), parent)

def sphere(name, r, m, parent=None, sub=5):
    bm = bmesh.new(); bmesh.ops.create_icosphere(bm, subdivisions=sub, radius=r)
    me = bpy.data.meshes.new(name); bm.to_mesh(me); bm.free()
    for p in me.polygons:
        p.use_smooth = True
    ob = link(bpy.data.objects.new(name, me), parent); me.materials.append(m)
    return ob

def shell_panels(name, r, lat_n, lon_n, keep, m, parent, gap=0.035, thick=0.012, lat_lim=1.35):
    """구 표면을 위도·경도 칸으로 나눈 곡면 판들 (일부만 남김). 판마다 UV 0~1."""
    bm = bmesh.new(); uvl = bm.loops.layers.uv.new("UVMap")
    sub = 5
    for i in range(lat_n):
        p0 = -lat_lim + 2 * lat_lim * i / lat_n + gap
        p1 = -lat_lim + 2 * lat_lim * (i + 1) / lat_n - gap
        cm = max(0.25, math.cos((p0 + p1) / 2))
        cols = max(3, int(lon_n * cm))
        for j in range(cols):
            if random.random() > keep:
                continue
            t0 = 2 * math.pi * j / cols + gap / cm
            t1 = 2 * math.pi * (j + 1) / cols - gap / cm
            grid = [[None] * (sub + 1) for _ in range(sub + 1)]
            for a in range(sub + 1):
                for b in range(sub + 1):
                    ph = p0 + (p1 - p0) * a / sub; th = t0 + (t1 - t0) * b / sub
                    grid[a][b] = bm.verts.new((math.cos(ph) * math.cos(th) * r, math.cos(ph) * math.sin(th) * r, math.sin(ph) * r))
            for a in range(sub):
                for b in range(sub):
                    f = bm.faces.new((grid[a][b], grid[a][b + 1], grid[a + 1][b + 1], grid[a + 1][b]))
                    for lp, (aa, bb) in zip(f.loops, ((a, b), (a, b + 1), (a + 1, b + 1), (a + 1, b))):
                        lp[uvl].uv = (bb / sub, aa / sub)
    me = bpy.data.meshes.new(name); bm.to_mesh(me); bm.free()
    for p in me.polygons:
        p.use_smooth = True
    ob = link(bpy.data.objects.new(name, me), parent); me.materials.append(m)
    if thick:
        sd = ob.modifiers.new("solid", "SOLIDIFY"); sd.thickness = thick; sd.offset = 0
    return ob

def arcs(name, items, depth, m, parent):
    cu = bpy.data.curves.new(name, "CURVE"); cu.dimensions = "3D"; cu.bevel_depth = depth; cu.bevel_resolution = 2
    for pts in items:
        sp = cu.splines.new("POLY"); sp.points.add(len(pts) - 1)
        for i, p in enumerate(pts):
            sp.points[i].co = (p[0], p[1], p[2], 1)
    ob = link(bpy.data.objects.new(name, cu), parent); cu.materials.append(m)
    return ob

def band(name, r, h, segs, m, parent):
    """적도 띠: 칸이 새겨진 낮은 원통 조각들"""
    bm = bmesh.new(); uvl = bm.loops.layers.uv.new("UVMap")
    for s in range(segs):
        if random.random() < 0.12:
            continue
        a0 = 2 * math.pi * s / segs + 0.012; a1 = 2 * math.pi * (s + 1) / segs - 0.012
        vs, n = [], 6
        for k in range(n + 1):
            a = a0 + (a1 - a0) * k / n
            vs.append((bm.verts.new((math.cos(a) * r, math.sin(a) * r, -h / 2)), bm.verts.new((math.cos(a) * r, math.sin(a) * r, h / 2))))
        for k in range(n):
            f = bm.faces.new((vs[k][0], vs[k + 1][0], vs[k + 1][1], vs[k][1]))
            for lp, uvv in zip(f.loops, ((k / n, 0), ((k + 1) / n, 0), ((k + 1) / n, 1), (k / n, 1))):
                lp[uvl].uv = uvv
    me = bpy.data.meshes.new(name); bm.to_mesh(me); bm.free()
    ob = link(bpy.data.objects.new(name, me), parent); me.materials.append(m)
    sd = ob.modifiers.new("solid", "SOLIDIFY"); sd.thickness = 0.02; sd.offset = 0
    return ob

# ───────── 장면
root = empty("EIDIS_core")
root.rotation_euler = (math.radians(14), math.radians(-10), 0)

core_in = sphere("plasma_in", 0.36, plasma("plasma_in", 3.2, 2.6), root)
core_out = sphere("plasma_out", 0.43, plasma("plasma_out", 2.4, 2.2, alpha_cut=0.5), root)
sphere("haze", 1.25, haze("haze", 0.35, 0.35), root, sub=3)

# 핵을 감는 빛 줄기
swirl = empty("swirl", root)
streaks = []
for _ in range(46):
    r = random.uniform(0.40, 0.52)
    axis = Vector((random.gauss(0, 1), random.gauss(0, 1), random.gauss(0, 1))).normalized()
    ref = Vector((0, 0, 1)) if abs(axis.z) < 0.9 else Vector((1, 0, 0))
    u = axis.cross(ref).normalized(); v = axis.cross(u)
    a0 = random.uniform(0, 2 * math.pi); ln = random.uniform(0.6, 1.8)
    streaks.append([(u * math.cos(a0 + ln * k / 16) + v * math.sin(a0 + ln * k / 16)) * r for k in range(17)])
arcs("streaks", streaks, 0.0045, emit("streak", HOT, 4.0, 0.85), swirl)

# 보호막 세 겹 (안쪽일수록 밝고 촘촘)
sh1 = empty("shell1", root); sh2 = empty("shell2", root); sh3 = empty("shell3", root)
shell_panels("shell1_p", 0.62, 4, 9, 0.8, panel_mat("p1", 0.05, GOLD, 2.0, 3), sh1, gap=0.045, thick=0.02)
shell_panels("shell2_p", 0.82, 5, 12, 0.55, panel_mat("p2", 0.035, AMBER, 1.8, 0), sh2, gap=0.035, thick=0.014, lat_lim=1.1)
shell_panels("shell3_p", 1.02, 7, 16, 0.32, panel_mat("p3", 0.02, AMBER, 1.6, 0), sh3, gap=0.03, thick=0.01, lat_lim=1.0)

# 적도 띠 + 바깥 얇은 고리
belt = empty("belt", root)
band("belt_band", 1.14, 0.07, 36, panel_mat("belt", 0.08, GOLD, 2.2, 2), belt)
ring = []
for k in range(3):
    a0 = 2 * math.pi * k / 3 + 0.2; a1 = a0 + 2 * math.pi / 3 - 0.4
    ring.append([Vector((math.cos(a0 + (a1 - a0) * t / 60) * 1.24, math.sin(a0 + (a1 - a0) * t / 60) * 1.24, 0)) for t in range(61)])
arcs("belt_ring", ring, 0.004, emit("belt_ring", GOLD, 2.2, 0.8), belt)

# 떠도는 불티
emb = empty("embers", root)
bm = bmesh.new()
for _ in range(140):
    d = Vector((random.gauss(0, 1), random.gauss(0, 1), random.gauss(0, 1))).normalized() * random.uniform(0.7, 1.6)
    bmesh.ops.create_icosphere(bm, subdivisions=1, radius=random.uniform(0.003, 0.008), matrix=Matrix.Translation(d))
me = bpy.data.meshes.new("embers"); bm.to_mesh(me); bm.free()
link(bpy.data.objects.new("embers_m", me), emb); me.materials.append(emit("ember", GOLD, 3.0, 0.8))

# 핵 빛이 판을 비추게: 가운데 점광원
L = bpy.data.lights.new("core_light", "POINT"); L.energy = 60; L.color = GOLD[:3]; L.shadow_soft_size = 0.3
link(bpy.data.objects.new("core_light", L), root)

# ───────── 움직임: 모두 240프레임에 정수 바퀴
def spin(ob, axis, turns):
    ob.rotation_mode = "XYZ"
    base = list(ob.rotation_euler)
    ob.keyframe_insert("rotation_euler", frame=1)
    v = base[:]; v[axis] += 2 * math.pi * turns
    ob.rotation_euler = v
    ob.keyframe_insert("rotation_euler", frame=LOOP + 1)
    ob.rotation_euler = base

def tilted(ob, tilt):
    """기울기는 부모 빈 물체에, 회전은 자식에 — 기울어진 축으로 돈다"""
    holder = empty(ob.name + "_tilt", ob.parent); holder.rotation_euler = tilt
    ob.parent = holder
    return ob

spin(core_in, 2, 1); spin(core_out, 0, -1)
spin(tilted(swirl, (math.radians(30), 0, 0)), 2, 3)
spin(tilted(sh1, (math.radians(-20), math.radians(15), 0)), 2, 1)
spin(tilted(sh2, (math.radians(25), 0, math.radians(30))), 2, -1)
spin(sh3, 2, 1)
spin(tilted(belt, (math.radians(8), 0, 0)), 2, -1)
spin(emb, 2, 1)

for ob in scn.objects:
    ad = ob.animation_data
    if not ad or not ad.action:
        continue
    try:
        curves = list(ad.action.fcurves)
    except AttributeError:
        curves = [fc for layer in ad.action.layers for strip in layer.strips for bag in strip.channelbags for fc in bag.fcurves]
    for fc in curves:
        for kp in fc.keyframe_points:
            kp.interpolation = "LINEAR"

# ───────── 카메라 · 블룸
cd = bpy.data.cameras.new("cam"); cd.lens = 70
cam = link(bpy.data.objects.new("cam", cd))
cam.location = (0, -6.0, 0.9); cam.rotation_euler = (math.radians(81.5), 0, 0)
scn.camera = cam

scn.render.use_compositing = True
ng = bpy.data.node_groups.new("glow", "CompositorNodeTree"); scn.compositing_node_group = ng
rl = ng.nodes.new("CompositorNodeRLayers"); gl = ng.nodes.new("CompositorNodeGlare")
gl.inputs["Type"].default_value = "Bloom"
try:
    gl.inputs["Threshold"].default_value = 1.1; gl.inputs["Strength"].default_value = 0.6; gl.inputs["Size"].default_value = 0.85
except Exception as e:
    print("glare opts:", e)
outn = ng.nodes.new("NodeGroupOutput"); ng.interface.new_socket("Image", in_out="OUTPUT", socket_type="NodeSocketColor")
ng.links.new(rl.outputs["Image"], gl.inputs["Image"]); ng.links.new(gl.outputs["Image"], outn.inputs[0])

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
