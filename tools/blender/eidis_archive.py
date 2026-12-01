"""
EIDIS 무한 아카이브 (2026-12-02) — "Everywhere yet nowhere — now here."
끝없이 이어지는 건축 아카이브: 층·계단·기둥·서가가 위아래 방향 없이 이어지고, 안개 속으로 사라진다.
지식 하나하나는 서가의 작은 불빛. (특정 작품의 공간을 베끼지 않고 DECHIVE 건축 아카이브로 만든다)

정지 시험 렌더:
  blender -b --factory-startup -P eidis_archive.py -- --still out.png [--samples 96] [--seed 7]
"""
import bpy, math, random, sys
from mathutils import Vector

argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
def arg(name, default):
    return argv[argv.index(name) + 1] if name in argv else default
OUT = arg("--still", "/tmp/eidis_archive.png")
SAMPLES = int(arg("--samples", "96"))
SEED = int(arg("--seed", "7"))
random.seed(SEED)

# ---------- 장면 초기화 ----------
bpy.ops.wm.read_factory_settings(use_empty=True)
scn = bpy.context.scene
scn.render.engine = "CYCLES"
scn.cycles.samples = SAMPLES
scn.cycles.use_denoising = True
scn.render.resolution_x, scn.render.resolution_y = 1920, 1080
scn.render.film_transparent = False
scn.view_settings.view_transform = "AgX"
scn.view_settings.look = "AgX - Medium High Contrast"
scn.cycles.max_bounces = 6
scn.cycles.volume_bounces = 1
try:
    prefs = bpy.context.preferences.addons["cycles"].preferences
    prefs.compute_device_type = "METAL"
    prefs.get_devices()
    for d in prefs.devices:
        d.use = True
    scn.cycles.device = "GPU"
except Exception as e:
    print("GPU setup skipped:", e)

# ---------- 재질 ----------
def principled(name, color, rough=0.6, metal=0.0, emit=None, strength=0.0, bump=0.0):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    p = nt.nodes["Principled BSDF"]
    p.inputs["Base Color"].default_value = (*color, 1)
    p.inputs["Roughness"].default_value = rough
    p.inputs["Metallic"].default_value = metal
    if emit:
        p.inputs["Emission Color"].default_value = (*emit, 1)
        p.inputs["Emission Strength"].default_value = strength
    if bump > 0:
        tex = nt.nodes.new("ShaderNodeTexNoise")
        tex.inputs["Scale"].default_value = 18.0
        tex.inputs["Detail"].default_value = 12.0
        b = nt.nodes.new("ShaderNodeBump")
        b.inputs["Strength"].default_value = bump
        nt.links.new(tex.outputs["Fac"], b.inputs["Height"])
        nt.links.new(b.outputs["Normal"], p.inputs["Normal"])
        # 콘크리트 얼룩
        mix = nt.nodes.new("ShaderNodeMix"); mix.data_type = "RGBA"
        mix.inputs["Factor"].default_value = 0.25
        nt.links.new(tex.outputs["Fac"], mix.inputs["Factor"])
        mix.inputs["A"].default_value = (*color, 1)
        mix.inputs["B"].default_value = (color[0] * 0.6, color[1] * 0.6, color[2] * 0.62, 1)
        nt.links.new(mix.outputs["Result"], p.inputs["Base Color"])
    return m

M_CONCRETE = principled("concrete", (0.34, 0.33, 0.32), rough=0.85, bump=0.25)
M_DARK = principled("dark_stone", (0.06, 0.06, 0.07), rough=0.55, bump=0.15)
M_WOOD = principled("archive_wood", (0.09, 0.05, 0.03), rough=0.5)
M_BRASS = principled("brass", (0.8, 0.6, 0.32), rough=0.28, metal=1.0)
M_GLOW = principled("knowledge_light", (1, 0.8, 0.55), emit=(1.0, 0.72, 0.42), strength=18)
M_CYAN = principled("eidis_line", (0.4, 0.9, 1), emit=(0.35, 0.85, 1.0), strength=10)

# ---------- 모듈 ----------
def box(name, size, loc, mat, rot=(0, 0, 0), parent=None):
    bpy.ops.mesh.primitive_cube_add(size=1, location=loc, rotation=rot)
    o = bpy.context.object
    o.name = name

    o.scale = size
    o.data.materials.append(mat)
    if parent:
        o.parent = parent
    return o

def empty(name, loc, rot):
    e = bpy.data.objects.new(name, None)
    bpy.context.collection.objects.link(e)
    e.location = loc
    e.rotation_euler = rot
    return e

CELL = 8.0

def module_floor(p):
    box("slab", (CELL, CELL, 0.35), (0, 0, -CELL / 2), M_CONCRETE, parent=p)
    for sx in (-1, 1):
        box("rail", (0.06, CELL, 0.05), (sx * (CELL / 2 - 0.3), 0, -CELL / 2 + 0.2), M_BRASS, parent=p)

def module_stairs(p):
    steps = 16
    for i in range(steps):
        box("step", (3.0, 0.5, 0.35), (0, -CELL / 2 + i * 0.5 + 0.25, -CELL / 2 + i * 0.45), M_CONCRETE, parent=p)
    box("stringer", (0.12, CELL, 0.2), (1.56, 0, -CELL / 2 + 3.4), M_DARK, rot=(math.atan2(0.45, 0.5), 0, 0), parent=p)

def module_shelf(p):
    # 서가 벽: 칸마다 작은 지식 불빛
    box("shelf_back", (CELL, 0.3, CELL), (0, 0, 0), M_WOOD, parent=p)
    rows, cols = 9, 10
    for r in range(rows):
        z = -CELL / 2 + 0.5 + r * (CELL - 1) / (rows - 1)
        box("board", (CELL, 0.9, 0.06), (0, -0.45, z), M_WOOD, parent=p)
        for c in range(cols):
            if random.random() < 0.55:
                x = -CELL / 2 + 0.4 + c * (CELL - 0.8) / (cols - 1)
                h = random.uniform(0.35, 0.62)
                mat = M_GLOW if random.random() < 0.18 else M_DARK
                box("volume", (random.uniform(0.12, 0.3), 0.55, h), (x, -0.5, z + h / 2 + 0.03), mat, parent=p)

def module_columns(p):
    for sx in (-1, 1):
        for sy in (-1, 1):
            box("column", (0.7, 0.7, CELL), (sx * 2.6, sy * 2.6, 0), M_CONCRETE, parent=p)
            box("cap", (1.0, 1.0, 0.25), (sx * 2.6, sy * 2.6, CELL / 2 - 0.12), M_DARK, parent=p)

def module_gallery(p):
    module_floor(p)
    box("beam", (CELL, 0.4, 0.5), (0, CELL / 2 - 0.2, CELL / 2 - 0.25), M_DARK, parent=p)
    box("lamp_line", (CELL * 0.9, 0.05, 0.05), (0, CELL / 2 - 0.45, CELL / 2 - 0.55), M_CYAN, parent=p)

MODULES = [module_floor, module_stairs, module_shelf, module_shelf, module_columns, module_gallery]
ROTS = [0, math.pi / 2, math.pi, -math.pi / 2]

# ---------- 무한 격자: 위아래 방향이 섞인 건축 ----------
N = 3
count = 0
for i in range(-N, N + 1):
    for j in range(-N, N + 1):
        for k in range(-N, N + 1):
            if abs(i) <= 0 and abs(j) <= 1 and abs(k) <= 0:
                continue        # 카메라가 들어갈 빈 복도
            if random.random() < 0.38:
                continue        # 비어 있는 칸 = 깊이가 보이는 틈
            # 대부분은 바로 선 방향, 일부는 옆·거꾸로 (방향 없는 공간)
            if random.random() < 0.6:
                rot = (0, 0, random.choice(ROTS))
            else:
                rot = (random.choice(ROTS), random.choice(ROTS), random.choice(ROTS))
            p = empty(f"cell_{i}_{j}_{k}", (i * CELL, j * CELL, k * CELL), rot)
            random.choice(MODULES)(p)
            count += 1
print("cells", count)

# ---------- 대기: 안개가 무한의 깊이를 만든다 ----------
world = bpy.data.worlds.new("void")
scn.world = world
world.use_nodes = True
wn = world.node_tree
bg = wn.nodes["Background"]
bg.inputs["Color"].default_value = (0.004, 0.006, 0.012, 1)
bg.inputs["Strength"].default_value = 1.0
vol = wn.nodes.new("ShaderNodeVolumePrincipled")
vol.inputs["Density"].default_value = 0.018
vol.inputs["Color"].default_value = (0.55, 0.62, 0.75, 1)
wn.links.new(vol.outputs["Volume"], wn.nodes["World Output"].inputs["Volume"])

# 멀리서 비치는 빛 몇 줄기 (빛이 안개를 가르며 깊이를 보여 준다)
for n in range(5):
    bpy.ops.object.light_add(type="SPOT", location=(random.uniform(-20, 20), random.uniform(10, 30), random.uniform(15, 30)))
    l = bpy.context.object
    l.data.energy = random.uniform(30000, 60000)
    l.data.color = (1.0, 0.82, 0.6) if n % 2 == 0 else (0.6, 0.8, 1.0)
    l.data.spot_size = math.radians(random.uniform(18, 35))
    l.data.shadow_soft_size = 0.5
    direction = Vector((random.uniform(-6, 6), random.uniform(-12, 0), 0)) - l.location
    l.rotation_euler = direction.to_track_quat("-Z", "Y").to_euler()

# ---------- 카메라: 빈 복도 한가운데서 깊은 쪽을 본다 ----------
cam_data = bpy.data.cameras.new("eye")
cam_data.lens = 22
cam_data.clip_end = 400
cam = bpy.data.objects.new("eye", cam_data)
scn.collection.objects.link(cam)
cam.location = (0.6, -CELL * 0.9, 0.4)
cam.rotation_euler = (math.radians(96), 0, math.radians(-8))
scn.camera = cam

scn.render.filepath = OUT
bpy.ops.render.render(write_still=True)
print("WROTE", OUT)
