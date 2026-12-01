"""
EIDIS 끝없는 성 (2026-12-02) — 전통 일본 건축(나무 복도·장지문·다다미방·종이 등불·붉은 기둥)이
위아래·사방으로 방향 없이 끝없이 쌓인 공간. 가운데 세로 공동을 내려다본다.
(특정 작품의 장면·인물은 쓰지 않고 건축 양식만 쓴다)

정지 시험:  blender -b --factory-startup -P eidis_castle.py -- --still out.png [--samples 64] [--half] [--seed 11]
"""
import bpy, bmesh, math, random, sys
from mathutils import Matrix, Vector

argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
def arg(name, default):
    return argv[argv.index(name) + 1] if name in argv else default
OUT = arg("--still", "/tmp/eidis_castle.png")
SAMPLES = int(arg("--samples", "64"))
HALF = "--half" in argv
random.seed(int(arg("--seed", "11")))

bpy.ops.wm.read_factory_settings(use_empty=True)
scn = bpy.context.scene
scn.render.engine = "CYCLES"
scn.cycles.samples = SAMPLES
scn.cycles.use_denoising = True
scn.cycles.volume_step_rate = 4.0
scn.cycles.max_bounces = 5
scn.render.resolution_x, scn.render.resolution_y = (960, 540) if HALF else (1920, 1080)
scn.view_settings.view_transform = "AgX"
scn.view_settings.look = "AgX - High Contrast"
try:
    prefs = bpy.context.preferences.addons["cycles"].preferences
    prefs.compute_device_type = "METAL"
    prefs.get_devices()
    for d in prefs.devices:
        d.use = True
    scn.cycles.device = "GPU"
except Exception as e:
    print("GPU setup skipped:", e)

def mat(name, color, rough=0.6, metal=0.0, emit=None, strength=0.0, noise=0.0, trans=0.0):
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
    if noise > 0:
        tex = nt.nodes.new("ShaderNodeTexWave")
        tex.inputs["Scale"].default_value = 3.0
        tex.inputs["Distortion"].default_value = 6.0
        b = nt.nodes.new("ShaderNodeBump")
        b.inputs["Strength"].default_value = noise
        nt.links.new(tex.outputs["Fac"], b.inputs["Height"])
        nt.links.new(b.outputs["Normal"], p.inputs["Normal"])
    return m

MATS = [
    mat("dark_wood", (0.07, 0.03, 0.015), rough=0.45, noise=0.15),           # 0 기둥·들보
    mat("red_lacquer", (0.32, 0.035, 0.02), rough=0.3),                       # 1 붉은 칠
    mat("tatami", (0.36, 0.32, 0.17), rough=0.9, noise=0.08),                 # 2 다다미
    mat("shoji_paper", (0.9, 0.85, 0.72), emit=(1.0, 0.72, 0.42), strength=1.6),  # 3 장지문 종이 (안쪽 불빛)
    mat("lantern", (1, 0.6, 0.3), emit=(1.0, 0.5, 0.18), strength=22),        # 4 종이 등불
    mat("floor_wood", (0.11, 0.055, 0.025), rough=0.25, noise=0.1),           # 5 윤이 나는 마루
    mat("tatami_edge", (0.03, 0.03, 0.03), rough=0.6),                        # 6 다다미 테두리
    mat("gold", (0.85, 0.6, 0.25), rough=0.3, metal=1.0),                     # 7 금장식
]

C = 10.0   # 칸 크기

def cube(bm, size, loc, mi, rot=None):
    m = Matrix.Translation(Vector(loc))
    if rot is not None:
        m = m @ rot
    m = m @ Matrix.Diagonal((*size, 1.0))
    res = bmesh.ops.create_cube(bm, size=1.0, matrix=m)
    for v in res["verts"]:
        for f in v.link_faces:
            f.material_index = mi

def shoji_wall(bm, x0, x1, y, z0, z1, axis="x"):
    """장지문 벽: 빛나는 종이 + 나무 격자(구미코)."""
    w = x1 - x0; h = z1 - z0
    cx = (x0 + x1) / 2; cz = (z0 + z1) / 2
    if axis == "x":
        cube(bm, (w, 0.04, h), (cx, y, cz), 3)
        n = max(2, int(w / 1.8))
        for i in range(n + 1):
            cube(bm, (0.09, 0.12, h), (x0 + i * w / n, y, cz), 0)
        for j in range(6):
            cube(bm, (w, 0.1, 0.05), (cx, y, z0 + j * h / 5), 0)
    else:
        cube(bm, (0.04, w, h), (y, cx, cz), 3)
        n = max(2, int(w / 1.8))
        for i in range(n + 1):
            cube(bm, (0.12, 0.09, h), (y, x0 + i * w / n, cz), 0)
        for j in range(6):
            cube(bm, (0.1, w, 0.05), (y, cx, z0 + j * h / 5), 0)

def lantern(bm, loc):
    cube(bm, (0.5, 0.5, 0.75), loc, 4)
    cube(bm, (0.6, 0.6, 0.06), (loc[0], loc[1], loc[2] + 0.4), 0)
    cube(bm, (0.6, 0.6, 0.06), (loc[0], loc[1], loc[2] - 0.4), 0)
    cube(bm, (0.03, 0.03, 1.2), (loc[0], loc[1], loc[2] + 1.0), 0)

def railing(bm, y, length=C):
    for i in range(6):
        cube(bm, (0.18, 0.18, 1.1), (-length / 2 + i * length / 5, y, 0.55), 1)
    cube(bm, (length, 0.16, 0.14), (0, y, 1.1), 1)
    cube(bm, (length, 0.1, 0.1), (0, y, 0.55), 1)

def m_corridor(bm):
    cube(bm, (C, 3.2, 0.3), (0, 0, -0.15), 5)
    for k in range(12):
        cube(bm, (0.02, 3.2, 0.01), (-C / 2 + k * C / 12, 0, 0.005), 0)
    railing(bm, -1.5)
    shoji_wall(bm, -C / 2, C / 2, 1.6, 0, 3.2)
    cube(bm, (C, 0.3, 0.3), (0, 1.6, 3.35), 0)
    for i in range(3):
        cube(bm, (0.3, 0.3, 3.4), (-C / 2 + 0.15 + i * (C - 0.3) / 2, 1.6, 1.7), 0)
    lantern(bm, (random.uniform(-3, 3), 0.2, 2.6))

def m_room(bm):
    cube(bm, (C, C, 0.3), (0, 0, -0.15), 0)
    for i in range(5):
        for j in range(2):
            x = -C / 2 + 1 + i * 2; y = -C / 2 + 2.5 + j * 5
            cube(bm, (1.9, 4.9, 0.08), (x, y, 0.04), 2)
            cube(bm, (1.98, 0.08, 0.1), (x, y + 2.45, 0.05), 6)
            cube(bm, (1.98, 0.08, 0.1), (x, y - 2.45, 0.05), 6)
    shoji_wall(bm, -C / 2, C / 2, C / 2, 0, 3.4)
    shoji_wall(bm, -C / 2, C / 2, -C / 2, 0, 3.4, axis="y")
    for sx in (-1, 1):
        for sy in (-1, 1):
            cube(bm, (0.35, 0.35, 3.8), (sx * (C / 2 - 0.2), sy * (C / 2 - 0.2), 1.9), 0)
    cube(bm, (C, 0.35, 0.4), (0, -C / 2 + 0.2, 3.7), 1)
    cube(bm, (C, 0.35, 0.4), (0, C / 2 - 0.2, 3.7), 1)
    for _ in range(random.randint(1, 3)):
        lantern(bm, (random.uniform(-3, 3), random.uniform(-3, 3), 2.8))

def m_stairs(bm):
    steps = 18
    for i in range(steps):
        cube(bm, (2.6, 0.55, 0.12), (0, -C / 2 + 0.3 + i * 0.55, i * 0.42), 5)
        cube(bm, (2.6, 0.05, 0.42), (0, -C / 2 + 0.3 + i * 0.55 - 0.27, i * 0.42 - 0.2), 0)
    ang = math.atan2(0.42, 0.55)
    for sx in (-1, 1):
        cube(bm, (0.14, C * 1.25, 0.32), (sx * 1.37, 0, 3.4), 1, Matrix.Rotation(ang, 4, "X"))
        cube(bm, (0.1, C * 1.25, 0.1), (sx * 1.37, 0, 4.4), 1, Matrix.Rotation(ang, 4, "X"))

def m_tower(bm):
    for sx in (-1, 1):
        for sy in (-1, 1):
            cube(bm, (0.5, 0.5, C), (sx * 3, sy * 3, 0), 0)
    for z in (-C / 2 + 0.3, 0, C / 2 - 0.3):
        cube(bm, (6.5, 0.4, 0.45), (0, -3, z), 1)
        cube(bm, (6.5, 0.4, 0.45), (0, 3, z), 1)
        cube(bm, (0.4, 6.5, 0.45), (-3, 0, z), 0)
        cube(bm, (0.4, 6.5, 0.45), (3, 0, z), 0)
    # 지붕 끝 (처마)
    cube(bm, (8, 8, 0.25), (0, 0, C / 2), 0)
    cube(bm, (8.4, 0.2, 0.2), (0, 4.1, C / 2 + 0.1), 7)

MODULES = [m_corridor, m_corridor, m_room, m_room, m_stairs, m_tower]

def orient():
    r = random.random()
    yaw = Matrix.Rotation(random.choice([0, 0.5, 1, 1.5]) * math.pi, 4, "Z")
    if r < 0.55:
        return yaw                                         # 바로 선 방
    if r < 0.75:
        return Matrix.Rotation(math.pi, 4, "X") @ yaw      # 거꾸로 매달린 방
    axis = random.choice(["X", "Y"])
    return Matrix.Rotation(random.choice([0.5, -0.5]) * math.pi, 4, axis) @ yaw   # 옆으로 누운 방

count = 0
for i in range(-3, 4):
    for j in range(-3, 4):
        for k in range(-6, 4):
            if abs(i) <= 0 and abs(j) <= 0:
                continue            # 가운데 세로 공동
            if random.random() < 0.3:
                continue
            bm = bmesh.new()
            random.choice(MODULES)(bm)
            me = bpy.data.meshes.new(f"cell_{i}_{j}_{k}")
            bm.to_mesh(me); bm.free()
            for m in MATS:
                me.materials.append(m)
            ob = bpy.data.objects.new(me.name, me)
            scn.collection.objects.link(ob)
            jitter = Vector((random.uniform(-1.5, 1.5), random.uniform(-1.5, 1.5), random.uniform(-2, 2)))
            ob.matrix_world = Matrix.Translation(Vector((i * C, j * C, k * C)) + jitter) @ orient()
            count += 1
print("cells", count)

world = bpy.data.worlds.new("void")
scn.world = world
world.use_nodes = True
wn = world.node_tree
wn.nodes["Background"].inputs["Color"].default_value = (0.002, 0.0012, 0.0008, 1)
vol = wn.nodes.new("ShaderNodeVolumePrincipled")
vol.inputs["Density"].default_value = 0.012
vol.inputs["Color"].default_value = (0.9, 0.7, 0.5, 1)
wn.links.new(vol.outputs["Volume"], wn.nodes["World Output"].inputs["Volume"])

cam_data = bpy.data.cameras.new("eye")
cam_data.lens = 15
cam_data.clip_end = 800
cam = bpy.data.objects.new("eye", cam_data)
scn.collection.objects.link(cam)
cam.location = (1.5, -4.5, 22)
cam.rotation_euler = (math.radians(28), 0, math.radians(-12))   # 공동을 비스듬히 내려다본다
scn.camera = cam

scn.render.filepath = OUT
bpy.ops.render.render(write_still=True)
print("WROTE", OUT)
