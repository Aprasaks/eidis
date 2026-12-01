"""
EIDIS 끝없는 거대 구조 (2026-12-02) — 바닥·천장·양옆이 모두 건물인 끝없는 통로.
위쪽 건물은 거꾸로 매달려 있고, 모든 것이 소실점의 주황빛으로 모인다. 창문 불빛 수만 개, 연기와 불티.
(사용자 개인 앱 배경용)

정지 시험:  blender -b --factory-startup -P eidis_megacity.py -- --still out.png [--half] [--cycles --samples 64]
"""
import bpy, bmesh, math, random, sys
from mathutils import Matrix, Vector

argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
def arg(name, default):
    return argv[argv.index(name) + 1] if name in argv else default
OUT = arg("--still", "/tmp/eidis_megacity.png")
HALF = "--half" in argv
CYCLES = "--cycles" in argv
SAMPLES = int(arg("--samples", "64"))
random.seed(int(arg("--seed", "5")))

bpy.ops.wm.read_factory_settings(use_empty=True)
scn = bpy.context.scene
scn.render.resolution_x, scn.render.resolution_y = (960, 540) if HALF else (1920, 1080)
scn.view_settings.view_transform = "AgX"
scn.view_settings.look = "AgX - High Contrast"
if CYCLES:
    scn.render.engine = "CYCLES"
    scn.cycles.samples = SAMPLES
    scn.cycles.use_denoising = True
    scn.cycles.volume_step_rate = 8.0
    try:
        prefs = bpy.context.preferences.addons["cycles"].preferences
        prefs.compute_device_type = "METAL"; prefs.get_devices()
        for d in prefs.devices: d.use = True
        scn.cycles.device = "GPU"
    except Exception as e:
        print("GPU setup skipped:", e)
else:
    for eng in ("BLENDER_EEVEE", "BLENDER_EEVEE_NEXT"):
        try:
            scn.render.engine = eng; break
        except TypeError:
            pass
    ee = scn.eevee
    for attr, val in (("taa_render_samples", 64), ("volumetric_end", 2200.0), ("volumetric_tile_size", "4"),
                      ("volumetric_samples", 96), ("use_shadows", True), ("use_raytracing", True)):
        try:
            setattr(ee, attr, val)
        except Exception as e:
            print("eevee", attr, e)

# ---------- 재질: 어두운 건물 + 창문 불빛 (위치 격자마다 무작위로 켜짐) ----------
import os
ASSETS = os.path.expanduser("~/.jarvis-lab/assets/polyhaven")

def pbr(nt, p, tex, tile=8.0, dark=0.35):
    """Poly Haven 2K 재질을 상자 투영으로 입힌다 (UV 없이). dark: 밤 장면이라 색을 눌러 둔다."""
    N = nt.nodes; Lk = nt.links
    if not tex or not os.path.isdir(os.path.join(ASSETS, tex)):
        return
    geo = N.new("ShaderNodeNewGeometry")
    sc = N.new("ShaderNodeVectorMath"); sc.operation = "SCALE"; sc.inputs["Scale"].default_value = 1.0 / tile
    Lk.new(geo.outputs["Position"], sc.inputs[0])
    def img(name, color=True):
        n = N.new("ShaderNodeTexImage")
        n.image = bpy.data.images.load(os.path.join(ASSETS, tex, name + ".jpg"), check_existing=True)
        if not color:
            n.image.colorspace_settings.name = "Non-Color"
        n.projection = "BOX"; n.projection_blend = 0.25
        Lk.new(sc.outputs["Vector"], n.inputs["Vector"])
        return n
    d = img("diff")
    mul = N.new("ShaderNodeMix"); mul.data_type = "RGBA"; mul.blend_type = "MULTIPLY"
    mul.inputs["Factor"].default_value = 1.0
    Lk.new(d.outputs["Color"], mul.inputs["A"]); mul.inputs["B"].default_value = (dark, dark * 0.9, dark * 0.85, 1)
    Lk.new(mul.outputs["Result"], p.inputs["Base Color"])
    Lk.new(img("rough", False).outputs["Color"], p.inputs["Roughness"])
    nm = N.new("ShaderNodeNormalMap"); nm.inputs["Strength"].default_value = 1.2
    Lk.new(img("nor", False).outputs["Color"], nm.inputs["Color"])
    Lk.new(nm.outputs["Normal"], p.inputs["Normal"])

def plain_material(name, tex, tile, dark):
    m = bpy.data.materials.new(name); m.use_nodes = True
    p = m.node_tree.nodes["Principled BSDF"]
    p.inputs["Base Color"].default_value = (0.03, 0.025, 0.02, 1)
    pbr(m.node_tree, p, tex, tile, dark)
    return m

def building_material(tex="concrete_tile_facade", name="building", dark=0.6):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree; N = nt.nodes; Lk = nt.links
    p = N["Principled BSDF"]
    p.inputs["Base Color"].default_value = (0.035, 0.028, 0.026, 1)
    p.inputs["Roughness"].default_value = 0.42
    pbr(nt, p, tex, 10.0, dark)
    geo = N.new("ShaderNodeNewGeometry")
    scale = N.new("ShaderNodeVectorMath"); scale.operation = "MULTIPLY"
    scale.inputs[1].default_value = (0.45, 0.45, 1.25)
    Lk.new(geo.outputs["Position"], scale.inputs[0])
    flo = N.new("ShaderNodeVectorMath"); flo.operation = "FLOOR"
    Lk.new(scale.outputs["Vector"], flo.inputs[0])
    frac = N.new("ShaderNodeVectorMath"); frac.operation = "FRACTION"
    Lk.new(scale.outputs["Vector"], frac.inputs[0])
    wn = N.new("ShaderNodeTexWhiteNoise"); wn.noise_dimensions = "3D"
    Lk.new(flo.outputs["Vector"], wn.inputs["Vector"])
    lit = N.new("ShaderNodeMath"); lit.operation = "GREATER_THAN"; lit.inputs[1].default_value = 0.92
    Lk.new(wn.outputs["Value"], lit.inputs[0])
    # 창문 모양: 칸 안쪽 일부만 (틀 사이 간격)
    sep = N.new("ShaderNodeSeparateXYZ"); Lk.new(frac.outputs["Vector"], sep.inputs[0])
    def band(src, lo, hi):
        a = N.new("ShaderNodeMath"); a.operation = "GREATER_THAN"; a.inputs[1].default_value = lo
        b = N.new("ShaderNodeMath"); b.operation = "LESS_THAN"; b.inputs[1].default_value = hi
        Lk.new(src, a.inputs[0]); Lk.new(src, b.inputs[0])
        m2 = N.new("ShaderNodeMath"); m2.operation = "MULTIPLY"
        Lk.new(a.outputs[0], m2.inputs[0]); Lk.new(b.outputs[0], m2.inputs[1])
        return m2.outputs[0]
    bz = band(sep.outputs["Z"], 0.32, 0.72)
    bx = band(sep.outputs["X"], 0.06, 0.94)
    by = band(sep.outputs["Y"], 0.06, 0.94)
    mx = N.new("ShaderNodeMath"); mx.operation = "MAXIMUM"
    Lk.new(bx, mx.inputs[0]); Lk.new(by, mx.inputs[1])
    shape = N.new("ShaderNodeMath"); shape.operation = "MULTIPLY"
    Lk.new(bz, shape.inputs[0]); Lk.new(mx.outputs[0], shape.inputs[1])
    on = N.new("ShaderNodeMath"); on.operation = "MULTIPLY"
    Lk.new(lit.outputs[0], on.inputs[0]); Lk.new(shape.outputs[0], on.inputs[1])
    # 밝기 차이 (두 번째 잡음)
    wn2 = N.new("ShaderNodeTexWhiteNoise"); wn2.noise_dimensions = "3D"
    off = N.new("ShaderNodeVectorMath"); off.operation = "ADD"; off.inputs[1].default_value = (17.3, 3.1, 9.7)
    Lk.new(flo.outputs["Vector"], off.inputs[0]); Lk.new(off.outputs["Vector"], wn2.inputs["Vector"])
    strength = N.new("ShaderNodeMath"); strength.operation = "MULTIPLY"
    Lk.new(on.outputs[0], strength.inputs[0])
    sc = N.new("ShaderNodeMath"); sc.operation = "MULTIPLY_ADD"; sc.inputs[1].default_value = 5.0; sc.inputs[2].default_value = 0.8
    Lk.new(wn2.outputs["Value"], sc.inputs[0]); Lk.new(sc.outputs[0], strength.inputs[1])
    ramp = N.new("ShaderNodeValToRGB")
    ramp.color_ramp.elements[0].color = (1.0, 0.36, 0.08, 1)
    ramp.color_ramp.elements[1].color = (1.0, 0.78, 0.45, 1)
    Lk.new(wn2.outputs["Value"], ramp.inputs["Fac"])
    Lk.new(ramp.outputs["Color"], p.inputs["Emission Color"])
    Lk.new(strength.outputs[0], p.inputs["Emission Strength"])
    return m

M_B = building_material()
M_CEDAR = building_material("japanese_cedar_planks", "building_cedar", 0.5)
M_METAL = plain_material("ledge_metal", "rusty_metal_sheet", 4.0, 0.45)
M_ROOF = plain_material("eave_roof", "grey_roof_tiles", 3.0, 0.5)
MATS = [M_B, M_CEDAR, M_METAL, M_ROOF]   # 재질 번호: 0 콘크리트 몸체, 1 삼나무 몸체, 2 금속 턱, 3 기와 처마
M_EMBER = bpy.data.materials.new("ember"); M_EMBER.use_nodes = True
pe = M_EMBER.node_tree.nodes["Principled BSDF"]
pe.inputs["Emission Color"].default_value = (1.0, 0.45, 0.12, 1); pe.inputs["Emission Strength"].default_value = 10
M_CORE = bpy.data.materials.new("core_glow"); M_CORE.use_nodes = True
pc = M_CORE.node_tree.nodes["Principled BSDF"]
pc.inputs["Base Color"].default_value = (0, 0, 0, 1)
pc.inputs["Emission Color"].default_value = (1.0, 0.42, 0.1, 1); pc.inputs["Emission Strength"].default_value = 140

def cube(bm, size, loc):
    m = Matrix.Translation(Vector(loc)) @ Matrix.Diagonal((*size, 1.0))
    bmesh.ops.create_cube(bm, size=1.0, matrix=m)

# ---------- 네 면의 건물 숲 ----------
LENGTH = float(arg("--length", "2400"))
HALF_W, HALF_H = 95.0, 70.0          # 통로 단면 (가운데 비어 있는 '하늘 길')
CLEAR = 0.58                          # 가운데 비워 둘 비율

def cube_m(bm, size, loc, frame, mi=0):
    """frame(로컬 좌표 → 월드) 행렬로 놓는 상자. mi = 재질 번호."""
    m = frame @ Matrix.Translation(Vector(loc)) @ Matrix.Diagonal((*size, 1.0))
    res = bmesh.ops.create_cube(bm, size=1.0, matrix=m)
    if mi:
        for v in res["verts"]:
            for f in v.link_faces:
                f.material_index = mi

def tower(bm, frame, w, d, h):
    """층층이 줄어드는 탑 + 층마다 튀어나온 턱 + 가끔 처마와 꼭대기 구조물. 로컬 위쪽 = +Z."""
    tiers = random.choice([1, 2, 2, 3, 3, 4])
    body = 1 if random.random() < 0.3 else 0
    z = 0.0
    fw, fd = w, d
    shares = [random.uniform(0.6, 1.0) for _ in range(tiers)]
    total = sum(shares)
    for t in range(tiers):
        th = h * shares[t] / total
        cube_m(bm, (fw, fd, th), (0, 0, z + th / 2), frame, body)
        # 턱 (몇 층마다 둘러진 띠)
        if random.random() < 0.55:
            step = random.uniform(4.5, 8.0)
            k = z + step
            while k < z + th - 1:
                cube_m(bm, (fw * 1.06, fd * 1.06, 0.35), (0, 0, k), frame, 2)
                k += step
        z += th
        if random.random() < 0.28:        # 처마: 넓게 뻗은 지붕판 두 겹
            cube_m(bm, (fw * 1.35, fd * 1.35, 0.5), (0, 0, z + 0.25), frame, 3)
            cube_m(bm, (fw * 1.15, fd * 1.15, 0.4), (0, 0, z + 0.75), frame, 3)
            z += 1.0
        fw *= random.uniform(0.68, 0.9)
        fd *= random.uniform(0.68, 0.9)
    r = random.random()
    if r < 0.25:                          # 안테나·기둥
        cube_m(bm, (0.3, 0.3, random.uniform(3, 10)), (random.uniform(-fw/3, fw/3), random.uniform(-fd/3, fd/3), z + 3), frame)
    elif r < 0.4:                         # 옥상 상자들
        for _ in range(random.randint(1, 3)):
            bw = random.uniform(1, fw * 0.5)
            cube_m(bm, (bw, bw, random.uniform(0.8, 2.5)), (random.uniform(-fw/3, fw/3), random.uniform(-fd/3, fd/3), z + 0.8), frame)

def side_frame(side, u, y):
    """면 위의 한 지점에서 통로 안쪽을 '위'로 보는 좌표계."""
    if side == "floor":
        return Matrix.Translation((u, y, -HALF_H))
    if side == "ceil":
        return Matrix.Translation((u, y, HALF_H)) @ Matrix.Rotation(math.pi, 4, "X")
    if side == "left":
        return Matrix.Translation((-HALF_W, y, u)) @ Matrix.Rotation(math.pi / 2, 4, "Y")
    return Matrix.Translation((HALF_W, y, u)) @ Matrix.Rotation(-math.pi / 2, 4, "Y")

def skyline(side):
    """side: floor / ceil / left / right. 면에서 통로 안쪽으로 솟은 건물들."""
    bm = bmesh.new()
    span = HALF_W if side in ("floor", "ceil") else HALF_H
    depth_max = (HALF_H if side in ("floor", "ceil") else HALF_W) * (1 - CLEAR)
    y = 0.0
    while y < LENGTH:
        dy = random.uniform(7, 18)
        u = -span
        while u < span:
            du = random.uniform(6, 16)
            edge = abs(u + du / 2) / span
            h = random.lognormvariate(math.log(depth_max * (0.25 + 0.6 * edge)), 0.45)
            h = min(h, depth_max * 1.05)
            if random.random() < 0.07:
                h *= 1.6
            tower(bm, side_frame(side, u + du / 2, y + dy / 2), du * 0.86, dy * 0.86, h)
            u += du
        y += dy
    me = bpy.data.meshes.new(f"skyline_{side}")
    bm.to_mesh(me); bm.free()
    for mm in MATS:
        me.materials.append(mm)
    ob = bpy.data.objects.new(me.name, me)
    scn.collection.objects.link(ob)
    return ob

for s in ("floor", "ceil", "left", "right"):
    skyline(s)

# ---------- 소실점의 주황빛 ----------
bpy.ops.mesh.primitive_uv_sphere_add(radius=60, location=(0, 1150, 0))
core = bpy.context.object; core.data.materials.append(M_CORE)
FOLLOW = [core]   # 카메라와 함께 움직여 소실점이 늘 멀리 있게 한다
for k in range(4):
    bpy.ops.object.light_add(type="POINT", location=(random.uniform(-30, 30), 450 + 160 * k, random.uniform(-20, 20)))
    l = bpy.context.object; FOLLOW.append(l); l.data.energy = 1.1e6; l.data.color = (1.0, 0.45, 0.15); l.data.shadow_soft_size = 20

# ---------- 가운데 빛의 길: 바닥·천장 한가운데로 소실점까지 이어지는 주황 띠 ----------
M_AVE = bpy.data.materials.new("avenue"); M_AVE.use_nodes = True
pa = M_AVE.node_tree.nodes["Principled BSDF"]
pa.inputs["Emission Color"].default_value = (1.0, 0.5, 0.15, 1); pa.inputs["Emission Strength"].default_value = 2.5
bm = bmesh.new()
for zc in (-HALF_H * 0.62, HALF_H * 0.62):   # 카메라 길(|z|<=22)을 피한다
    y = 0.0
    while y < LENGTH:
        seg = random.uniform(8, 30)
        cube(bm, (random.uniform(1.0, 2.5), seg, 0.3), (random.uniform(-6, 6), y + seg / 2, zc))
        y += seg + random.uniform(2, 20)
me = bpy.data.meshes.new("avenue"); bm.to_mesh(me); bm.free(); me.materials.append(M_AVE)
scn.collection.objects.link(bpy.data.objects.new("avenue", me))
# 소실점 쪽에서 통로를 비추는 넓은 빛 (건물 윤곽이 보이게)
bpy.ops.object.light_add(type="AREA", location=(0, 800, 0))
fill = bpy.context.object; FOLLOW.append(fill); fill.data.energy = 2.2e6; fill.data.size = 120; fill.data.color = (1.0, 0.5, 0.2)
fill.rotation_euler = (math.radians(90), 0, math.radians(180))

# ---------- 불티 ----------
bm = bmesh.new()
for _ in range(260):
    y = random.uniform(10, LENGTH)
    cube(bm, (0.25, 0.25, 0.25), (random.uniform(-HALF_W * 0.6, HALF_W * 0.6), y, random.uniform(-HALF_H * 0.6, HALF_H * 0.6)))
me = bpy.data.meshes.new("embers"); bm.to_mesh(me); bm.free(); me.materials.append(M_EMBER)
scn.collection.objects.link(bpy.data.objects.new("embers", me))

# ---------- 연기 (주황빛 안개) ----------
world = bpy.data.worlds.new("void"); scn.world = world; world.use_nodes = True
wn = world.node_tree
hdr = os.path.join(ASSETS, "shanghai_bund_2k.hdr")
if os.path.exists(hdr):
    env = wn.nodes.new("ShaderNodeTexEnvironment"); env.image = bpy.data.images.load(hdr)
    wn.links.new(env.outputs["Color"], wn.nodes["Background"].inputs["Color"])
    wn.nodes["Background"].inputs["Strength"].default_value = float(arg("--hdri", "0.3"))
else:
    wn.nodes["Background"].inputs["Color"].default_value = (0.003, 0.0015, 0.001, 1)
vol = wn.nodes.new("ShaderNodeVolumePrincipled")
vol.inputs["Density"].default_value = float(arg("--fog", "0.0045"))
vol.inputs["Color"].default_value = (1.0, 0.6, 0.35, 1)
wn.links.new(vol.outputs["Volume"], wn.nodes["World Output"].inputs["Volume"])

# ---------- 카메라: 통로 한가운데에서 소실점을 본다 ----------
cam_data = bpy.data.cameras.new("eye"); cam_data.lens = 16; cam_data.clip_end = LENGTH + 600
cam = bpy.data.objects.new("eye", cam_data); scn.collection.objects.link(cam)
cam.location = (0, -10, 4)
cam.rotation_euler = (math.radians(90), 0, 0)
scn.camera = cam
for ob in FOLLOW:                      # 카메라 앞 일정 거리를 유지 (y만 따라감)
    c = ob.constraints.new("COPY_LOCATION")
    c.target = cam; c.use_x = False; c.use_z = False; c.use_y = True; c.use_offset = True

# ---------- 빛 번짐 (합성): 창문·소실점 빛이 공기 중으로 번진다 ----------
# Blender 5.x: 글레어 설정은 입력 소켓이다 (Type 기본값이 Streaks라 예전에 십자 빛줄기가 났다)
if "--no-glow" not in argv:
    try:
        tree = bpy.data.node_groups.new("glow", "CompositorNodeTree")
        rl = tree.nodes.new("CompositorNodeRLayers")
        gl = tree.nodes.new("CompositorNodeGlare")
        for k, v in (("Type", "Bloom"), ("Quality", "High"), ("Threshold", 0.9), ("Strength", 0.9), ("Size", 0.85), ("Saturation", 1.1)):
            try:
                gl.inputs[k].default_value = v
            except Exception as e:
                print("glare", k, e)
        out = tree.nodes.new("NodeGroupOutput")
        tree.interface.new_socket("Image", in_out="OUTPUT", socket_type="NodeSocketColor")
        tree.links.new(rl.outputs["Image"], gl.inputs["Image"])
        tree.links.new(gl.outputs[0], out.inputs[0])
        scn.compositing_node_group = tree
        scn.render.use_compositing = True
    except Exception as e:
        print("compositor glow skipped:", e)

# ---------- 모션 블러 + 피사계 심도: 실제 카메라로 찍은 느낌 ----------
scn.render.use_motion_blur = True
scn.render.motion_blur_shutter = 0.6
try:
    scn.eevee.motion_blur_steps = 2
except Exception as e:
    print("mb steps", e)
cam_data.dof.use_dof = True
cam_data.dof.focus_distance = 140
cam_data.dof.aperture_fstop = 0.9

# ---------- 움직임 (--anim): 앞으로 날다 → 떨어지고 → 다시 앞으로 → 솟구치며, 시점이 90°씩 뒤집힌다.
#            카메라 둘레의 건물 블록들이 덜컥 미끄러지며 재배치된다.
ANIM = "--anim" in argv
FRAMES = int(arg("--frames", "240"))
if ANIM:
    scn.frame_start, scn.frame_end = 1, FRAMES
    scn.render.fps = 30
    def key(f, loc, rot):
        cam.location = loc; cam.rotation_euler = rot
        cam.keyframe_insert("location", frame=f); cam.keyframe_insert("rotation_euler", frame=f)
    r90 = math.radians(90)
    F = FRAMES
    key(1,            (0, -10, 4),     (r90, 0, 0))
    key(int(F*0.25),  (0, 170, 4),     (r90, 0, 0))
    key(int(F*0.40),  (0, 260, -20),   (r90 - math.radians(35), r90, 0))     # 떨어지며 옆으로 뒤집힘
    key(int(F*0.60),  (0, 420, -10),   (r90, r90, 0))
    key(int(F*0.78),  (0, 520, 20),    (r90 + math.radians(30), 2 * r90, 0)) # 솟구치며 또 뒤집힘
    key(F,            (0, 680, 4),     (r90, 2 * r90, 0))
    # 재배치되는 블록: 카메라 길 주변에 따로 둔 큰 블록들이 덜컥 이동
    M = building_material() if False else M_B
    for n in range(70):
        y = random.uniform(40, 760)
        side = random.choice(["floor", "ceil", "left", "right"])
        w, d, h = random.uniform(8, 20), random.uniform(8, 20), random.uniform(15, 45)
        if side == "floor":   size, start = (w, d, h), Vector((random.uniform(-60, 60), y, -HALF_H + h / 2))
        elif side == "ceil":  size, start = (w, d, h), Vector((random.uniform(-60, 60), y, HALF_H - h / 2))
        elif side == "left":  size, start = (h, d, w), Vector((-HALF_W + h / 2, y, random.uniform(-45, 45)))
        else:                 size, start = (h, d, w), Vector((HALF_W - h / 2, y, random.uniform(-45, 45)))
        bpy.ops.mesh.primitive_cube_add(size=1, location=start)
        ob = bpy.context.object; ob.scale = size; ob.data.materials.append(M_B)
        # 이동 방향: 면을 따라 미끄러지거나 안쪽으로 솟음
        move = Vector((random.choice([-1, 1]) * random.uniform(12, 30), 0, 0)) if side in ("floor", "ceil") else Vector((0, 0, random.choice([-1, 1]) * random.uniform(12, 30)))
        if random.random() < 0.4:
            move = (Vector((0, 0, 1)) if side == "floor" else Vector((0, 0, -1)) if side == "ceil" else Vector((1, 0, 0)) if side == "left" else Vector((-1, 0, 0))) * random.uniform(10, 25)
        t = random.randint(1, max(2, F - 20))
        ob.keyframe_insert("location", frame=t)
        ob.location = start + move
        ob.keyframe_insert("location", frame=t + random.randint(8, 16))
    # 덜컥: 천천히 시작해 빠르게 멈추는 곡선
    for ob in bpy.data.objects:
        ad = ob.animation_data
        if ad and ad.action:
            try:
                fcs = ad.action.fcurves
            except AttributeError:
                fcs = [fc for layer in ad.action.layers for strip in layer.strips for bag in strip.channelbags for fc in bag.fcurves]
            for fc in fcs:
                for kp in fc.keyframe_points:
                    kp.interpolation = "BEZIER" if ob == cam else "EXPO"
                    if ob != cam:
                        kp.easing = "EASE_OUT"
    scn.frame_start = int(arg("--start", "1")); scn.frame_end = int(arg("--end", str(F)))
    scn.render.filepath = OUT
    scn.render.image_settings.file_format = "PNG"
    bpy.ops.render.render(animation=True)
    print("WROTE FRAMES", OUT)
    raise SystemExit(0)

scn.render.filepath = OUT
bpy.ops.render.render(write_still=True)
print("WROTE", OUT)
