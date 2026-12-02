"""
EIDIS의 방 — 블렌더 판 (2026-12-02). GPT 시안(하얀 곡선 건축·책장·덩굴·둥근 소파·대리석 책상·노을 도시)을 3D로.
하늘은 블렌더 물리 하늘이 서울의 실제 해 위치로 그리고, 창밖 도시는 GPT 그림에서 잘라 낸 배경판.

  blender -b --factory-startup -P eidis_home.py -- --still out.png [--time 2026-12-02T16:50] [--half] [--samples 128]
"""
import bpy, bmesh, math, random, sys, os, datetime as dt
from mathutils import Matrix, Vector

argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
def arg(n, d): return argv[argv.index(n) + 1] if n in argv else d
OUT = arg("--still", "/tmp/eidis_home.png")
SAMPLES = int(arg("--samples", "128"))
HALF = "--half" in argv
WHEN = dt.datetime.fromisoformat(arg("--time", "2026-12-02T16:50")).replace(tzinfo=dt.timezone(dt.timedelta(hours=9)))
WIN_AZ = 225.0                     # 창(카메라 정면 +Y)이 바라보는 방위: 남서
ASSETS = os.path.expanduser("~/.jarvis-lab/assets")
random.seed(5)

# ---------- 해 위치 (suncalc 방식) ----------
R = math.pi / 180; E = R * 23.4397
def sun_altaz(t, lat=37.5665, lng=126.978):
    d = t.timestamp() / 86400 - 0.5 + 2440588 - 2451545
    M = R * (357.5291 + 0.98560028 * d)
    L = M + R * (1.9148 * math.sin(M) + 0.02 * math.sin(2 * M) + 0.0003 * math.sin(3 * M)) + R * 102.9372 + math.pi
    dec = math.asin(math.sin(E) * math.sin(L)); ra = math.atan2(math.sin(L) * math.cos(E), math.cos(L))
    H = R * (280.16 + 360.9856235 * d) - R * -lng - ra; phi = R * lat
    az = math.atan2(math.sin(H), math.cos(H) * math.sin(phi) - math.tan(dec) * math.cos(phi))
    alt = math.asin(math.sin(phi) * math.sin(dec) + math.cos(phi) * math.cos(dec) * math.cos(H))
    return alt / R, (az / R + 180) % 360
S_ALT, S_AZ = sun_altaz(WHEN)
print(f"SUN {WHEN:%H:%M} alt {S_ALT:.1f} az {S_AZ:.1f}")
REL = math.radians(S_AZ - WIN_AZ)
SUN_DIR = Vector((math.sin(REL) * math.cos(math.radians(S_ALT)), math.cos(REL) * math.cos(math.radians(S_ALT)), math.sin(math.radians(S_ALT))))

# ---------- 장면 ----------
bpy.ops.wm.read_factory_settings(use_empty=True)
scn = bpy.context.scene
scn.render.engine = "CYCLES"
scn.cycles.samples = SAMPLES
scn.cycles.use_denoising = True
scn.cycles.max_bounces = 8
scn.cycles.glossy_bounces = 4
scn.cycles.transparent_max_bounces = 16
scn.render.resolution_x, scn.render.resolution_y = (960, 540) if HALF else (1920, 1080)
scn.view_settings.view_transform = "AgX"
scn.view_settings.look = arg("--look", "AgX - Punchy")
scn.view_settings.exposure = float(arg("--exposure", "-0.6"))
try:
    prefs = bpy.context.preferences.addons["cycles"].preferences
    prefs.compute_device_type = "METAL"; prefs.get_devices()
    for d in prefs.devices: d.use = True
    scn.cycles.device = "GPU"
except Exception as e:
    print("GPU setup skipped:", e)

def link(ob): scn.collection.objects.link(ob); return ob
def principled(name, color, rough=0.5, metal=0.0, emit=None, strength=0.0, coat=0.0, trans=0.0, sheen=0.0, ior=1.45, alpha=1.0):
    m = bpy.data.materials.new(name); nt = m.node_tree; p = nt.nodes["Principled BSDF"]
    p.inputs["Base Color"].default_value = (*color, 1); p.inputs["Roughness"].default_value = rough
    p.inputs["Metallic"].default_value = metal; p.inputs["Coat Weight"].default_value = coat
    p.inputs["Transmission Weight"].default_value = trans; p.inputs["IOR"].default_value = ior
    p.inputs["Sheen Weight"].default_value = sheen; p.inputs["Alpha"].default_value = alpha
    if emit:
        p.inputs["Emission Color"].default_value = (*emit, 1); p.inputs["Emission Strength"].default_value = strength
    return m

def tex_mat(name, folder, scale=1.0, rough_mul=1.0, tint=(1, 1, 1), coat=0.0, whiten=0.0):
    m = bpy.data.materials.new(name); nt = m.node_tree; p = nt.nodes["Principled BSDF"]
    tc = nt.nodes.new("ShaderNodeTexCoord"); mp = nt.nodes.new("ShaderNodeMapping")
    mp.inputs["Scale"].default_value = (scale, scale, scale); nt.links.new(tc.outputs["Object"], mp.inputs["Vector"])
    files = os.listdir(folder)
    def img(key, non_color=False):
        f = [x for x in files if key in x][0]
        n = nt.nodes.new("ShaderNodeTexImage"); n.image = bpy.data.images.load(os.path.join(folder, f))
        n.projection = "BOX"; n.projection_blend = 0.2
        if non_color: n.image.colorspace_settings.name = "Non-Color"
        nt.links.new(mp.outputs["Vector"], n.inputs["Vector"]); return n
    d = img("diff"); mix = nt.nodes.new("ShaderNodeMix"); mix.data_type = "RGBA"; mix.blend_type = "MULTIPLY"
    mix.inputs["Factor"].default_value = 1.0; nt.links.new(d.outputs["Color"], mix.inputs["A"]); mix.inputs["B"].default_value = (*tint, 1)
    wm = nt.nodes.new("ShaderNodeMix"); wm.data_type = "RGBA"; wm.inputs["Factor"].default_value = whiten
    nt.links.new(mix.outputs["Result"], wm.inputs["A"]); wm.inputs["B"].default_value = (0.92, 0.91, 0.89, 1)
    nt.links.new(wm.outputs["Result"], p.inputs["Base Color"])
    r = img("rough", True); mth = nt.nodes.new("ShaderNodeMath"); mth.operation = "MULTIPLY"; mth.inputs[1].default_value = rough_mul
    nt.links.new(r.outputs["Color"], mth.inputs[0]); nt.links.new(mth.outputs[0], p.inputs["Roughness"])
    nm = img("nor_gl", True); nn = nt.nodes.new("ShaderNodeNormalMap"); nn.inputs["Strength"].default_value = 0.4
    nt.links.new(nm.outputs["Color"], nn.inputs["Color"]); nt.links.new(nn.outputs["Normal"], p.inputs["Normal"])
    p.inputs["Coat Weight"].default_value = coat
    return m

M_WHITE = principled("white_shell", (0.86, 0.84, 0.81), rough=0.32, coat=0.3)
M_WHITE_M = principled("white_matte", (0.82, 0.8, 0.77), rough=0.6)
M_LED = principled("led", (1, 0.8, 0.55), emit=(1.0, 0.7, 0.42), strength=20)
M_LED_SOFT = principled("led_soft", (1, 0.8, 0.55), emit=(1.0, 0.75, 0.5), strength=5)
M_MARBLE = tex_mat("marble", f"{ASSETS}/polyhaven/models/marble_01/textures", scale=0.35, rough_mul=0.25, tint=(1.0, 0.98, 0.95), coat=0.6, whiten=0.5)
M_FLOOR = tex_mat("marble_floor", f"{ASSETS}/polyhaven/models/marble_01/textures", scale=0.12, rough_mul=0.18, tint=(0.95, 0.93, 0.9), coat=0.8, whiten=0.65)
M_METAL = principled("champagne_metal", (0.85, 0.78, 0.66), rough=0.25, metal=1.0)
M_SILVER = principled("laptop_silver", (0.8, 0.8, 0.8), rough=0.3, metal=1.0)
M_FABRIC = principled("fabric_cream", (0.88, 0.84, 0.77), rough=0.85, sheen=0.6)
M_GLASS = principled("glass", (1, 1, 1), rough=0.0, trans=1.0, ior=1.45)
M_CERAMIC = principled("white_ceramic", (0.9, 0.88, 0.85), rough=0.18, coat=0.6)
M_ORB = principled("orb_glow", (1, 0.8, 0.55), emit=(1.0, 0.68, 0.38), strength=18)
M_LEAF = principled("vine_leaf", (0.22, 0.42, 0.08), rough=0.45, trans=0.0)
nt = M_LEAF.node_tree; p = nt.nodes["Principled BSDF"]; p.inputs["Subsurface Weight"].default_value = 0.0
tl = nt.nodes.new("ShaderNodeBsdfTranslucent"); tl.inputs["Color"].default_value = (0.45, 0.65, 0.1, 1)
mx = nt.nodes.new("ShaderNodeMixShader"); mx.inputs["Fac"].default_value = 0.35
nt.links.new(p.outputs[0], mx.inputs[1]); nt.links.new(tl.outputs[0], mx.inputs[2])
nt.links.new(mx.outputs[0], nt.nodes["Material Output"].inputs["Surface"])
BOOK_COLS = [(0.35, 0.28, 0.22), (0.25, 0.3, 0.33), (0.5, 0.42, 0.3), (0.86, 0.82, 0.74), (0.78, 0.72, 0.62), (0.9, 0.88, 0.84), (0.62, 0.55, 0.46), (0.7, 0.64, 0.55), (0.82, 0.78, 0.7), (0.45, 0.4, 0.34)]
M_BOOKS = [principled(f"book{i}", c, rough=0.6) for i, c in enumerate(BOOK_COLS)]

def mesh_obj(name, bm, mats):
    me = bpy.data.meshes.new(name); bm.to_mesh(me); bm.free()
    for m in mats: me.materials.append(m)
    return link(bpy.data.objects.new(name, me))
def cube(bm, size, loc, mi=0, rot=None):
    m = Matrix.Translation(Vector(loc))
    if rot is not None: m = m @ rot
    m = m @ Matrix.Diagonal((*size, 1.0))
    res = bmesh.ops.create_cube(bm, size=1.0, matrix=m)
    for f in {f for v in res["verts"] for f in v.link_faces}: f.material_index = mi
def bevel(ob, w=0.02, seg=3):
    md = ob.modifiers.new("bevel", "BEVEL"); md.width = w; md.segments = seg; md.limit_method = "ANGLE"
    ob.modifiers.new("ws", "WEIGHTED_NORMAL"); 
    for f in ob.data.polygons: f.use_smooth = True
def smooth(ob):
    for f in ob.data.polygons: f.use_smooth = True

# ---------- 바닥·천장 ----------
bm = bmesh.new(); cube(bm, (18, 16, 0.2), (2, 3, -0.1)); link_floor = mesh_obj("floor", bm, [M_FLOOR])
bm = bmesh.new(); cube(bm, (18, 16, 0.3), (2, 3, 4.35)); mesh_obj("ceiling", bm, [M_WHITE_M])
# 천장 원형 채광 (별빛 유리) + 빛 고리
bpy.ops.mesh.primitive_circle_add(vertices=96, radius=1.7, fill_type="NGON", location=(1.4, 3.6, 4.19))
sky_disc = bpy.context.object
m = principled("skylight", (0.1, 0.1, 0.15), emit=(0.55, 0.6, 0.8), strength=0.6); sky_disc.data.materials.append(m)
for r, z, mat in ((1.72, 4.17, M_LED), (2.25, 4.19, M_LED_SOFT)):
    bpy.ops.mesh.primitive_torus_add(major_radius=r, minor_radius=0.025, major_segments=128, location=(1.4, 3.6, z))
    bpy.context.object.data.materials.append(mat)
# 채광창 둘레의 둥근 턱 (하얀 곡면)
bpy.ops.mesh.primitive_torus_add(major_radius=2.0, minor_radius=0.22, major_segments=128, minor_segments=24, location=(1.4, 3.6, 4.2))
bpy.context.object.scale = (1, 1, 0.45); bpy.context.object.data.materials.append(M_WHITE); smooth(bpy.context.object)

# ---------- 창이 뚫린 앞벽 (위는 타원 아치, 아래는 창턱) ----------
WY = 7.6; CX, CZ, A, B, SILL = 2.25, 1.55, 4.25, 2.55, 0.42
def opening(t):
    x = CX + A * math.cos(t); z = CZ + B * math.sin(t)
    return x, max(z, SILL)
bm = bmesh.new()
N = 160
inner = []; outer = []
for i in range(N):
    t = 2 * math.pi * i / N
    x, z = opening(t)
    inner.append(bm.verts.new((x, 0, z)))
    ox = CX + 12.0 * math.cos(t); oz = CZ + 6.0 * math.sin(t)
    ox = min(max(ox, -6), 14); oz = min(max(oz, 0), 4.3)
    outer.append(bm.verts.new((ox, 0, oz)))
for i in range(N):
    j = (i + 1) % N
    bm.faces.new((inner[i], inner[j], outer[j], outer[i]))
wall = mesh_obj("front_wall", bm, [M_WHITE])
wall.location = (0, WY, 0)
sol = wall.modifiers.new("thick", "SOLIDIFY"); sol.thickness = 0.45; sol.offset = 1
wall.modifiers.new("sub", "SUBSURF").levels = 1
smooth(wall)
# 아치 안쪽 빛줄기
cu = bpy.data.curves.new("arch_led", "CURVE"); cu.dimensions = "3D"; cu.bevel_depth = 0.018
sp = cu.splines.new("POLY"); pts = [opening(math.pi * i / 80) for i in range(81)]
sp.points.add(len(pts) - 1)
for k, (x, z) in enumerate(pts): sp.points[k].co = (x, WY - 0.06, z - 0.05, 1)
ob = link(bpy.data.objects.new("arch_led", cu)); ob.data.materials.append(M_LED)
# 창틀 기둥 2개 + 유리
bm = bmesh.new()
for x in (-0.15, 4.85):
    cube(bm, (0.07, 0.07, 4.0), (x, WY + 0.2, 2.0))
cube(bm, (8.8, 0.12, 0.08), (CX, WY + 0.2, SILL + 0.02))
mesh_obj("mullions", bm, [M_METAL])
bm = bmesh.new(); cube(bm, (9.0, 0.01, 4.0), (CX, WY + 0.25, 2.3)); glass = mesh_obj("window_glass", bm, [principled("win_glass", (1, 1, 1), rough=0.0, trans=1.0, ior=1.02)])
glass.visible_shadow = False

# ---------- 왼쪽 책장 벽 ----------
SX = -3.2
bm = bmesh.new()
cube(bm, (0.25, 6.6, 4.4), (SX - 0.15, 3.6, 2.2), 0)                  # 뒤판
for z in (0.95, 1.55, 2.15, 2.75, 3.35, 3.95):
    cube(bm, (0.45, 6.4, 0.05), (SX + 0.1, 3.6, z), 0)                  # 선반
    cube(bm, (0.02, 6.3, 0.012), (SX + 0.31, 3.6, z - 0.035), 1)        # 선반 아래 빛줄기
for y in (0.45, 2.6, 4.75, 6.85):
    cube(bm, (0.45, 0.05, 3.1), (SX + 0.1, y, 2.5), 0)                  # 칸막이
cube(bm, (1.5, 5.8, 0.85), (SX + 0.55, 4.2, 0.425), 0)                  # 아래 낮은 수납장
cube(bm, (0.02, 5.8, 0.015), (SX + 1.31, 4.2, 0.83), 1)                # 수납장 윗선 빛
shelf = mesh_obj("shelves", bm, [M_WHITE, M_LED])
bevel(shelf, 0.012, 2)
# 책
bm = bmesh.new()
for z in (1.55, 2.15, 2.75, 3.35, 3.95):
    y = 0.55
    while y < 6.75:
        if random.random() < 0.05:
            y += random.uniform(0.25, 0.6); continue
        if random.random() < 0.08:                                   # 눕혀 쌓은 책
            for k in range(random.randint(2, 4)):
                cube(bm, (0.26, 0.2, 0.04), (SX + 0.12, y + 0.1, z + 0.045 + k * 0.042), random.randrange(len(M_BOOKS)))
            y += 0.26; continue
        th = random.uniform(0.025, 0.05); h = random.uniform(0.2, 0.34)
        tilt = Matrix.Rotation(math.radians(random.uniform(-8, 8)), 4, "X") if random.random() < 0.1 else None
        cube(bm, (random.uniform(0.18, 0.26), th, h), (SX + 0.1, y + th / 2, z + 0.025 + h / 2), random.randrange(len(M_BOOKS)), tilt)
        y += th + random.uniform(0.002, 0.012)
mesh_obj("books", bm, M_BOOKS)

# ---------- 덩굴 (천장·책장 위에서 늘어진다) ----------
def leaf_shape(bm, base, direction, size, mi=0):
    up = Vector((0, 0, 1)); side = direction.cross(up)
    if side.length < 1e-3: side = Vector((1, 0, 0))
    side.normalize(); n = side.cross(direction).normalized()
    tw = Matrix.Rotation(random.uniform(-0.9, 0.9), 3, direction)
    side = tw @ side
    pts = [base, base + direction * size * 0.35 + side * size * 0.32, base + direction * size,
           base + direction * size * 0.35 - side * size * 0.32]
    vs = [bm.verts.new(p) for p in pts]
    mid = bm.verts.new(base + direction * size * 0.45 + n * size * 0.08)
    for a_, b_ in ((0, 1), (1, 2), (2, 3), (3, 0)):
        bm.faces.new((vs[a_], vs[b_], mid))
STEMS = []
bm = bmesh.new()
anchors = [(random.uniform(-3.0, 0.6), random.uniform(0.2, 4.2), 4.18) for _ in range(90)] + [(random.uniform(-2.2, 0.2), random.uniform(0.6, 2.2), 4.18) for _ in range(45)]
anchors += [(SX + 0.3, random.uniform(0.6, 6.5), 3.98) for _ in range(45)]
for ax, ay, az in anchors:
    length = random.uniform(0.6, 2.6)
    p = Vector((ax, ay, az)); sway = Vector((random.uniform(-0.15, 0.15), random.uniform(-0.15, 0.15), 0))
    steps = int(length / 0.06)
    stem = [p.copy()]
    for s in range(steps):
        p = p + Vector((0, 0, -0.06)) + sway * 0.06 + Vector((random.uniform(-0.01, 0.01), random.uniform(-0.01, 0.01), 0))
        if random.random() < 0.75:
            d = Vector((random.uniform(-1, 1), random.uniform(-1, 1), random.uniform(-1.2, 0.2))).normalized()
            leaf_shape(bm, p, d, random.uniform(0.08, 0.14) * (1.15 - 0.4 * s / steps))
        stem.append(p.copy())
    STEMS.append(stem)
# 책장 위·천장 가장자리의 덩굴 덩어리
for _ in range(4200):
    base = Vector((random.uniform(-3.1, 0.4), random.uniform(0.2, 4.5), random.uniform(3.9, 4.18)))
    d = Vector((random.uniform(-1, 1), random.uniform(-1, 1), random.uniform(-1, 0.3))).normalized()
    leaf_shape(bm, base, d, random.uniform(0.08, 0.16))
vines = mesh_obj("vines", bm, [M_LEAF])
cu = bpy.data.curves.new("vine_stems", "CURVE"); cu.dimensions = "3D"; cu.bevel_depth = 0.004
for st in STEMS:
    sp = cu.splines.new("POLY"); sp.points.add(len(st) - 1)
    for k, q in enumerate(st): sp.points[k].co = (*q, 1)
so = link(bpy.data.objects.new("vine_stems", cu)); so.data.materials.append(principled("stem", (0.18, 0.25, 0.08), rough=0.6))
leafy2 = principled("vine_leaf_light", (0.42, 0.6, 0.12), rough=0.45)
vines.data.materials.append(leafy2)
for f in vines.data.polygons:
    f.material_index = 1 if random.random() < 0.35 else 0

# ---------- 앞쪽 대리석 책상 (곡선) ----------
bm = bmesh.new()
pts = []
for i in range(72):
    t = 2 * math.pi * i / 72
    pts.append((-0.85 + 1.25 * math.cos(t), 1.35 + 0.62 * math.sin(t)))
vs_top = [bm.verts.new((x, y, 0.8)) for x, y in pts]
vs_bot = [bm.verts.new((x, y, 0.74)) for x, y in pts]
bm.faces.new(vs_top); bm.faces.new(list(reversed(vs_bot)))
for i in range(len(pts)):
    k = (i + 1) % len(pts)
    bm.faces.new((vs_top[i], vs_top[k], vs_bot[k], vs_bot[i]))
desk = mesh_obj("desk", bm, [M_MARBLE]); bevel(desk, 0.015, 3)
cu = bpy.data.curves.new("desk_led", "CURVE"); cu.dimensions = "3D"; cu.bevel_depth = 0.008
sp = cu.splines.new("POLY"); sp.points.add(len(pts) - 1); sp.use_cyclic_u = True
for k, (x, y) in enumerate(pts): sp.points[k].co = (-0.85 + (x + 0.85) * 0.97, 1.35 + (y - 1.35) * 0.95, 0.725, 1)
o = link(bpy.data.objects.new("desk_led", cu)); o.data.materials.append(M_LED)
bpy.ops.mesh.primitive_cylinder_add(vertices=48, radius=0.18, depth=0.74, location=(-0.85, 1.4, 0.37))
bpy.context.object.data.materials.append(M_WHITE); smooth(bpy.context.object)
# 노트북 (닫힘) + 고리 로고
bm = bmesh.new(); cube(bm, (0.34, 0.24, 0.016), (0, 0, 0)); lap = mesh_obj("laptop", bm, [M_SILVER]); bevel(lap, 0.006, 3)
lap.location = (-0.45, 1.2, 0.81); lap.rotation_euler = (0, 0, math.radians(12))
bpy.ops.mesh.primitive_torus_add(major_radius=0.035, minor_radius=0.0025, location=(-0.45, 1.2, 0.819))
bpy.context.object.data.materials.append(principled("eidis_ring", (1, 0.95, 0.85), emit=(1, 0.9, 0.75), strength=6))

# ---------- 소품 (Poly Haven CC0) ----------
def import_model(aid, loc, rot=0.0, scale=1.0, pick=None):
    before = set(bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=f"{ASSETS}/polyhaven/models/{aid}/{aid}.gltf")
    new = [o for o in bpy.data.objects if o not in before]
    meshes = [o for o in new if o.type == "MESH"]
    if pick is not None:                         # 여러 그루가 한 파일에 → 이름 끝(_a, _b …)으로 한 그루만
        keep = [o for o in meshes if o.name.split(".")[0].endswith(pick)]
        for o in meshes:
            if o not in keep: bpy.data.objects.remove(o)
        for o in keep: o.location.x = 0; o.location.y = 0
        new = keep
    for o in new:
        if o.name in bpy.data.objects and o.type == "MESH" and o.name.split(".")[0].endswith("_pot"):
            o.data.materials.clear(); o.data.materials.append(M_CERAMIC)
    roots = [o for o in new if o.name in bpy.data.objects and o.parent is None]
    piv = bpy.data.objects.new(aid + "_root", None); link(piv)
    for o in roots: o.parent = piv
    piv.location = loc; piv.rotation_euler = (0, 0, math.radians(rot)); piv.scale = (scale,) * 3
    return piv
import_model("tea_set_01", (-0.2, 1.85, 0.8), rot=-35, scale=0.6)
vase = import_model("ceramic_vase_01", (-1.0, 1.7, 0.8), scale=1.0)
for o in vase.children_recursive:
    if o.type == "MESH": o.data.materials.clear(); o.data.materials.append(M_GLASS)
# 흰 꽃 다발 (꽃병에서 퍼져 나온다)
FL_W = principled("petal", (0.97, 0.96, 0.93), rough=0.5, sheen=0.4)
nt = FL_W.node_tree; p_ = nt.nodes["Principled BSDF"]; p_.inputs["Subsurface Weight"].default_value = 0.3
FL_C = principled("flower_core", (0.95, 0.8, 0.35), rough=0.6)
bm = bmesh.new(); stems = []
for k in range(48):
    base = Vector((-1.0, 1.7, 1.1))
    d = Vector((random.uniform(-1, 1), random.uniform(-1, 1), random.uniform(0.6, 1.3))).normalized()
    L_ = random.uniform(0.16, 0.34)
    top = base + d * L_ + Vector((0, 0, -0.08 * L_))
    stems.append([base, base + d * L_ * 0.5, top])
    face = (d + Vector((random.uniform(-0.5, 0.5), random.uniform(-0.5, 0.5), 0.3))).normalized()
    up = Vector((0, 0, 1)) if abs(face.z) < 0.9 else Vector((1, 0, 0))
    u = face.cross(up).normalized(); v = face.cross(u).normalized()
    r = random.uniform(0.05, 0.08)
    c = bm.verts.new(top + face * 0.004)
    for i in range(5):
        a0 = 2 * math.pi * i / 5 + random.uniform(-0.2, 0.2)
        pa = top + (u * math.cos(a0 - 0.45) + v * math.sin(a0 - 0.45)) * r * 0.55
        pb = top + (u * math.cos(a0) + v * math.sin(a0)) * r - face * r * 0.15
        pc = top + (u * math.cos(a0 + 0.45) + v * math.sin(a0 + 0.45)) * r * 0.55
        f = bm.faces.new((bm.verts.new(top), bm.verts.new(pa), bm.verts.new(pb), bm.verts.new(pc))); f.material_index = 0
    ico = bmesh.ops.create_icosphere(bm, subdivisions=1, radius=r * 0.2, matrix=Matrix.Translation(top + face * 0.005))
    for vv in ico["verts"]:
        for ff in vv.link_faces: ff.material_index = 1
fl = mesh_obj("flowers", bm, [FL_W, FL_C])
cu = bpy.data.curves.new("flower_stems", "CURVE"); cu.dimensions = "3D"; cu.bevel_depth = 0.0025
for st in stems:
    sp = cu.splines.new("POLY"); sp.points.add(len(st) - 1)
    for k, q in enumerate(st): sp.points[k].co = (*q, 1)
link(bpy.data.objects.new("flower_stems", cu)).data.materials.append(principled("fstem", (0.25, 0.35, 0.12), rough=0.6))
# 유리 큐브
bm = bmesh.new(); cube(bm, (0.12, 0.12, 0.12), (0, 0, 0)); gc = mesh_obj("glass_cube", bm, [M_GLASS]); bevel(gc, 0.006, 2)
gc.location = (-1.05, 1.0, 0.86); gc.rotation_euler = (0, 0, math.radians(25))
import_model("potted_plant_01", (-0.9, 6.6, 0.0), rot=20, scale=1.6)
import_model("anthurium_botany_01", (-2.45, 3.2, 0.85), rot=70, scale=1.3, pick="_a")
import_model("potted_plant_02", (0.35, 7.0, 0.42), rot=-40, scale=1.0)
import_model("potted_plant_02", (-2.6, 2.4, 0.85), rot=60, scale=0.7)
import_model("potted_plant_01", (-2.6, 6.2, 0.85), rot=-30, scale=0.9)
import_model("calathea_orbifolia_01", (1.0, 6.9, 0.0), rot=10, scale=2.0, pick="_b")
import_model("fern_02", (5.2, 6.4, 0.0), rot=30, scale=1.8, pick="_a")
import_model("pachira_aquatica_01", (2.1, 0.55, -0.5), rot=140, scale=1.2, pick="_c")   # 오른쪽 아래 흐린 앞쪽 잎
import_model("pachira_aquatica_01", (4.3, 6.6, 0), rot=10, scale=1.5, pick="_d")
import_model("calathea_orbifolia_01", (-2.6, 5.6, 0.85), rot=80, scale=1.2, pick="_a")
import_model("fern_02", (5.9, 4.6, 0.0), rot=-60, scale=1.6, pick="_b")
pil = import_model("throw_pillows_01", (3.75, 5.05, 0.5), rot=200, scale=1.1)
for o in pil.children_recursive:
    if o.type == "MESH":
        o.data.materials.clear(); o.data.materials.append(M_FABRIC)

# ---------- 둥근 소파 + 러그 ----------
bpy.ops.mesh.primitive_cylinder_add(vertices=96, radius=1.25, depth=0.42, location=(3.7, 4.6, 0.25))
sofa = bpy.context.object; sofa.data.materials.append(M_FABRIC); bevel(sofa, 0.16, 6)
bpy.ops.mesh.primitive_torus_add(major_radius=1.05, minor_radius=0.2, location=(3.7, 4.6, 0.5))
back = bpy.context.object; back.data.materials.append(M_FABRIC); smooth(back)
bm = bmesh.new()   # 등받이는 뒤쪽 반만
for v in list(back.data.vertices): pass
bpy.ops.object.mode_set(mode="OBJECT")
mod = back.modifiers.new("cut", "BOOLEAN")
bpy.ops.mesh.primitive_cube_add(size=1, location=(3.7, 3.4, 0.5)); cutter = bpy.context.object
cutter.scale = (3, 2.2, 1.5); cutter.hide_render = True; cutter.display_type = "WIRE"
mod.object = cutter
bpy.ops.mesh.primitive_circle_add(vertices=128, radius=1.75, fill_type="NGON", location=(1.7, 4.0, 0.006))
rug = bpy.context.object; rug.data.materials.append(principled("rug", (0.9, 0.87, 0.82), rough=0.95, sheen=1.0))
ps = rug.modifiers.new("fur", "PARTICLE_SYSTEM").particle_system.settings
ps.type = "HAIR"; ps.count = 60000; ps.hair_length = 0.045; ps.use_advanced_hair = True
ps.brownian_factor = 0.02; ps.root_radius = 0.6; ps.radius_scale = 0.01; ps.child_type = "INTERPOLATED"; ps.rendered_child_count = 6
ps.material = 1
# 구체 조명
for loc, r in (((4.75, 3.4, 0.24), 0.22), ((SX + 0.15, 2.0, 2.3), 0.12)):
    bpy.ops.mesh.primitive_uv_sphere_add(radius=r, segments=48, ring_count=24, location=loc)
    bpy.context.object.data.materials.append(M_GLASS); smooth(bpy.context.object)
    bpy.ops.mesh.primitive_uv_sphere_add(radius=r * 0.75, location=loc)
    bpy.context.object.data.materials.append(M_ORB)
    bpy.ops.object.light_add(type="POINT", location=loc); L = bpy.context.object.data
    L.energy = 60 if r > 0.15 else 25; L.color = (1.0, 0.7, 0.45); L.shadow_soft_size = r

# ---------- 창밖 도시 배경판 ----------
cityimg = bpy.data.images.load(f"{ASSETS}/eidis-room-city/city-{arg('--city', 'sunset')}.png")
aspect = cityimg.size[0] / cityimg.size[1]
CH = 46.0; CW = CH * aspect
horizon_frac = (490 - 110) / 490.0          # 잘라 낸 그림에서 지평선 위치(위에서부터)
bpy.ops.mesh.primitive_plane_add(size=1, location=(0, 0, 0))
city = bpy.context.object; city.scale = (CW, CH, 1); city.rotation_euler = (math.pi / 2, 0, 0)
top_z = -0.3 + horizon_frac * CH
city.location = (100 * math.tan(math.radians(14)) + 2, 100, top_z - CH / 2)
cm = bpy.data.materials.new("city"); city.data.materials.append(cm); nt = cm.node_tree
for n in list(nt.nodes):
    if n.type != "OUTPUT_MATERIAL": nt.nodes.remove(n)
ti = nt.nodes.new("ShaderNodeTexImage"); ti.image = cityimg; ti.extension = "EXTEND"
em = nt.nodes.new("ShaderNodeEmission"); em.inputs["Strength"].default_value = float(arg("--city-strength", "1.0"))
tr = nt.nodes.new("ShaderNodeBsdfTransparent"); ms = nt.nodes.new("ShaderNodeMixShader")
nt.links.new(ti.outputs["Color"], em.inputs["Color"]); nt.links.new(ti.outputs["Alpha"], ms.inputs["Fac"])
nt.links.new(tr.outputs[0], ms.inputs[1]); nt.links.new(em.outputs[0], ms.inputs[2])
nt.links.new(ms.outputs[0], nt.nodes["Material Output"].inputs["Surface"])
city.visible_diffuse = False; city.visible_shadow = False

# ---------- 하늘·해 ----------
world = bpy.data.worlds.new("sky"); scn.world = world; world.use_nodes = True
wn = world.node_tree; sky = wn.nodes.new("ShaderNodeTexSky"); sky.sky_type = "MULTIPLE_SCATTERING"
sky.sun_elevation = math.radians(max(S_ALT, -5)); sky.sun_rotation = REL
sky.sun_disc = True; sky.sun_size = math.radians(0.9); sky.sun_intensity = 0.6
sky.altitude = 120; sky.air_density = 1.0; sky.aerosol_density = 0.8; sky.ozone_density = 1.5
night = min(1, max(0, (-S_ALT - 4) / 8))
tcw = wn.nodes.new("ShaderNodeTexCoord")
vor = wn.nodes.new("ShaderNodeTexVoronoi"); vor.feature = "F1"; vor.inputs["Scale"].default_value = 300
wn.links.new(tcw.outputs["Generated"], vor.inputs["Vector"])
sr = wn.nodes.new("ShaderNodeMapRange"); sr.inputs["From Min"].default_value = 0.055; sr.inputs["From Max"].default_value = 0.0
sr.inputs["To Max"].default_value = 80.0 * night
wn.links.new(vor.outputs["Distance"], sr.inputs["Value"])
# 별마다 밝기 다르게 (Voronoi 색 하나를 밝기로)
sep = wn.nodes.new("ShaderNodeSeparateColor"); wn.links.new(vor.outputs["Color"], sep.inputs[0])
pw = wn.nodes.new("ShaderNodeMath"); pw.operation = "POWER"; pw.inputs[1].default_value = 2.5
wn.links.new(sep.outputs[0], pw.inputs[0])
ml = wn.nodes.new("ShaderNodeMath"); ml.operation = "MULTIPLY"
wn.links.new(sr.outputs[0], ml.inputs[0]); wn.links.new(pw.outputs[0], ml.inputs[1])
# 지평선 위만
sx_ = wn.nodes.new("ShaderNodeSeparateXYZ"); wn.links.new(tcw.outputs["Generated"], sx_.inputs[0])
up_ = wn.nodes.new("ShaderNodeMath"); up_.operation = "GREATER_THAN"; up_.inputs[1].default_value = 0.03
wn.links.new(sx_.outputs["Z"], up_.inputs[0])
ml2 = wn.nodes.new("ShaderNodeMath"); ml2.operation = "MULTIPLY"; wn.links.new(ml.outputs[0], ml2.inputs[0]); wn.links.new(up_.outputs[0], ml2.inputs[1])
addc = wn.nodes.new("ShaderNodeMix"); addc.data_type = "RGBA"; addc.blend_type = "ADD"; addc.inputs["Factor"].default_value = 1.0
wn.links.new(sky.outputs[0], addc.inputs["A"])
cmb = wn.nodes.new("ShaderNodeCombineColor"); [wn.links.new(ml2.outputs[0], cmb.inputs[i]) for i in range(3)]
wn.links.new(cmb.outputs[0], addc.inputs["B"])
wn.links.new(addc.outputs["Result"], wn.nodes["Background"].inputs[0])
wn.nodes["Background"].inputs["Strength"].default_value = float(arg("--sky", "0.25"))
if S_ALT > -2:
    bpy.ops.object.light_add(type="SUN"); sun = bpy.context.object
    sun.rotation_euler = SUN_DIR.to_track_quat("Z", "Y").to_euler()
    warm = min(1, max(0, S_ALT / 20))
    sun.data.color = (1.0, 0.55 + 0.4 * warm, 0.3 + 0.6 * warm); sun.data.energy = 5.0 + 2.0 * warm; sun.data.angle = math.radians(1.5)

# 구름층: 해의 높이에 따라 낮엔 흰 구름, 노을엔 분홍·주황, 밤엔 어두운 회색
bpy.ops.mesh.primitive_plane_add(size=1, location=(0, 9000, 1400))
cl = bpy.context.object; cl.scale = (40000, 20000, 1)
cm2 = bpy.data.materials.new("clouds"); cl.data.materials.append(cm2); ct = cm2.node_tree
for n in list(ct.nodes):
    if n.type != "OUTPUT_MATERIAL": ct.nodes.remove(n)
tc = ct.nodes.new("ShaderNodeTexCoord"); mp = ct.nodes.new("ShaderNodeMapping"); mp.inputs["Scale"].default_value = (9, 3.5, 1)
ct.links.new(tc.outputs["Generated"], mp.inputs["Vector"])
nz = ct.nodes.new("ShaderNodeTexNoise"); nz.inputs["Scale"].default_value = 3.0; nz.inputs["Detail"].default_value = 9; nz.inputs["Roughness"].default_value = 0.62
nz.inputs["Distortion"].default_value = 0.4; ct.links.new(mp.outputs["Vector"], nz.inputs["Vector"])
rp = ct.nodes.new("ShaderNodeValToRGB"); rp.color_ramp.elements[0].position = 0.38; rp.color_ramp.elements[1].position = 0.6
ct.links.new(nz.outputs["Fac"], rp.inputs["Fac"])
sunk = min(1, max(0, S_ALT / 25)); dusk = min(1, max(0, (S_ALT + 8) / 10))
ccol_day = (0.35 + 0.65 * dusk, (0.42 + 0.5 * sunk) * dusk + 0.08, (0.62 + 0.33 * sunk) * dusk + 0.14)   # 노을 구름은 분홍·보라
ccol = tuple(dusk * a_ + (1 - dusk) * b_ for a_, b_ in zip(ccol_day, (0.1, 0.12, 0.18)))   # 밤 구름은 푸른 회색
em2 = ct.nodes.new("ShaderNodeEmission"); em2.inputs["Color"].default_value = (*ccol, 1)
em2.inputs["Strength"].default_value = float(arg("--cloud", "3.0")) * (0.06 + 0.94 * dusk)
tr2 = ct.nodes.new("ShaderNodeBsdfTransparent"); mx2 = ct.nodes.new("ShaderNodeMixShader")
ct.links.new(rp.outputs["Color"], mx2.inputs["Fac"]); ct.links.new(tr2.outputs[0], mx2.inputs[1]); ct.links.new(em2.outputs[0], mx2.inputs[2])
ct.links.new(mx2.outputs[0], ct.nodes["Material Output"].inputs["Surface"])
cl.visible_diffuse = False; cl.visible_shadow = False; cl.visible_glossy = True

# 방 안 부드러운 채움빛 (GPT 그림처럼 환한 방)
for loc, size, e in (((0.5, 2.5, 4.1), 3.0, 260), ((3.5, 5.5, 4.1), 3.0, 200)):
    bpy.ops.object.light_add(type="AREA", location=loc); L = bpy.context.object.data
    L.energy = e * float(arg("--fill", "0.6")); L.size = size; L.color = (1.0, 0.85, 0.7)

# ---------- 궤도 (EIDIS 신호) — 창밖 하늘의 빛 고리와 별 ----------
bpy.ops.mesh.primitive_torus_add(major_radius=26, minor_radius=0.07, major_segments=256, minor_segments=8, location=(9, 90, 15))
orb = bpy.context.object; orb.name = "orbit"; orb.scale = (1, 0.28, 1); orb.rotation_euler = (math.radians(78), math.radians(-14), 0)
om = principled("orbit_line", (1, 0.95, 0.85), emit=(1.0, 0.92, 0.8), strength=30); orb.data.materials.append(om)
orb.visible_diffuse = False; orb.visible_shadow = False
bpy.ops.mesh.primitive_uv_sphere_add(radius=0.5, location=(2, 89, 19.5))
star = bpy.context.object; star.name = "eidis_star"; star.data.materials.append(principled("eidis_star", (1, 1, 1), emit=(1.0, 0.95, 0.85), strength=400))
star.visible_diffuse = False; star.visible_shadow = False

# ---------- 카메라 ----------
cam_d = bpy.data.cameras.new("eye"); cam_d.lens = float(arg("--lens", "17")); cam_d.clip_end = 1000
cam_d.dof.use_dof = True; cam_d.dof.focus_distance = 6.0; cam_d.dof.aperture_fstop = 5.6
cam = link(bpy.data.objects.new("eye", cam_d))
cam.location = (0.15, -0.35, 1.32); cam.rotation_euler = (math.radians(86), 0, math.radians(-9))
scn.camera = cam

# 블룸
scn.render.use_compositing = True
ng = bpy.data.node_groups.new("glow", "CompositorNodeTree"); scn.compositing_node_group = ng
rl = ng.nodes.new("CompositorNodeRLayers"); gl = ng.nodes.new("CompositorNodeGlare")
gl.inputs["Type"].default_value = "Bloom"
try:
    gl.inputs["Threshold"].default_value = 0.9; gl.inputs["Strength"].default_value = 0.6; gl.inputs["Size"].default_value = 0.75
except Exception as e: print("glare opts:", e)
outn = ng.nodes.new("NodeGroupOutput"); ng.interface.new_socket("Image", in_out="OUTPUT", socket_type="NodeSocketColor")
ng.links.new(rl.outputs["Image"], gl.inputs["Image"]); ng.links.new(gl.outputs["Image"], outn.inputs[0])

if "--build-only" not in argv:
    scn.render.filepath = OUT
    bpy.ops.render.render(write_still=True)
    print("WROTE", OUT)
