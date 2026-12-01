"""
EIDIS 끝없는 방 (2026-12-02) — 방을 열면 또 방, 또 방. 끝없는 지식 탐구.
아카이브 방이 일렬로 이어지고(문을 열면 다음 방), 방마다 조금씩 비틀려 안개 속으로 끝없이 사라진다.
방은 모두 같은 모양이라 카메라가 방 하나 길이만큼 전진하면 처음 장면과 같아진다 → 끊김 없는 무한 전진 영상.

정지 시험:  blender -b --factory-startup -P eidis_rooms.py -- --still out.png [--samples 48] [--half]
"""
import bpy, bmesh, math, random, sys
from mathutils import Matrix, Vector

argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
def arg(name, default):
    return argv[argv.index(name) + 1] if name in argv else default
OUT = arg("--still", "/tmp/eidis_rooms.png")
SAMPLES = int(arg("--samples", "48"))
HALF = "--half" in argv
ROOMS = int(arg("--rooms", "14"))
ROLL = math.radians(float(arg("--roll", "7")))
random.seed(int(arg("--seed", "3")))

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

def mat(name, color, rough=0.6, metal=0.0, emit=None, strength=0.0, noise=0.0):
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
        tex = nt.nodes.new("ShaderNodeTexNoise")
        tex.inputs["Scale"].default_value = 9.0
        tex.inputs["Detail"].default_value = 10.0
        b = nt.nodes.new("ShaderNodeBump")
        b.inputs["Strength"].default_value = noise
        nt.links.new(tex.outputs["Fac"], b.inputs["Height"])
        nt.links.new(b.outputs["Normal"], p.inputs["Normal"])
    return m

MATS = [
    mat("floor_stone", (0.03, 0.03, 0.035), rough=0.18, noise=0.05),          # 0 윤이 나는 검은 돌 바닥
    mat("wall_plaster", (0.16, 0.15, 0.14), rough=0.85, noise=0.25),           # 1 벽
    mat("shelf_wood", (0.07, 0.04, 0.025), rough=0.45),                        # 2 서가
    mat("book_dark", (0.08, 0.07, 0.065), rough=0.6),                          # 3 책
    mat("book_light", (1, 0.8, 0.55), emit=(1.0, 0.62, 0.32), strength=3.2),       # 4 불 켜진 지식
    mat("brass", (0.85, 0.62, 0.32), rough=0.25, metal=1.0),                   # 5 놋쇠
    mat("eidis_line", (0.4, 0.9, 1), emit=(0.35, 0.85, 1.0), strength=14),     # 6 EIDIS 청록 빛줄기
    mat("book_color", (0.22, 0.08, 0.06), rough=0.55),                         # 7 붉은 책
    mat("book_color2", (0.06, 0.12, 0.10), rough=0.55),                        # 8 초록 책
    mat("door_wood", (0.05, 0.03, 0.02), rough=0.35),                          # 9 문짝
]

L, Wd, Ht = 12.0, 9.0, 8.0          # 방 길이·폭·높이
DW, DH = 3.4, 5.6                   # 문 폭·높이

def cube(bm, size, loc, mi, rot=None):
    m = Matrix.Translation(Vector(loc))
    if rot is not None:
        m = m @ rot
    m = m @ Matrix.Diagonal((*size, 1.0))
    res = bmesh.ops.create_cube(bm, size=1.0, matrix=m)
    for v in res["verts"]:
        for f in v.link_faces:
            f.material_index = mi

def end_wall(bm, y, frame=True):
    """문이 뚫린 벽 (y 위치). 문틀 + 청록 빛줄기."""
    side = (Wd - DW) / 2
    cube(bm, (side, 0.6, Ht), (-(DW / 2 + side / 2), y, Ht / 2), 1)
    cube(bm, (side, 0.6, Ht), ((DW / 2 + side / 2), y, Ht / 2), 1)
    cube(bm, (DW, 0.6, Ht - DH), (0, y, DH + (Ht - DH) / 2), 1)
    if frame:
        for sx in (-1, 1):
            cube(bm, (0.22, 0.75, DH), (sx * (DW / 2 + 0.11), y, DH / 2), 5)
            cube(bm, (0.04, 0.05, DH - 0.4), (sx * (DW / 2 - 0.02), y - 0.4, DH / 2), 6)
        cube(bm, (DW + 0.44, 0.75, 0.22), (0, y, DH + 0.11), 5)
        cube(bm, (DW - 0.2, 0.05, 0.04), (0, y - 0.4, DH - 0.06), 6)

def shelves(bm, sx):
    """옆벽 서가 (sx = -1 왼쪽, +1 오른쪽)."""
    x = sx * (Wd / 2 - 0.35)
    cube(bm, (0.12, L - 1.2, Ht - 0.6), (x + sx * 0.3, L / 2, Ht / 2), 2)
    rows = 9
    for r in range(rows):
        z = 0.35 + r * (Ht - 1.0) / rows
        cube(bm, (0.7, L - 1.2, 0.05), (x, L / 2, z), 2)
        y = 0.8
        while y < L - 0.8:
            w = random.uniform(0.06, 0.16)
            h = random.uniform(0.45, (Ht - 1.0) / rows - 0.1)
            roll = random.random()
            mi = 4 if roll < 0.10 else (7 if roll < 0.2 else (8 if roll < 0.28 else 3))
            tilt = Matrix.Rotation(math.radians(random.uniform(-6, 6)), 4, "Y") if random.random() < 0.15 else None
            cube(bm, (random.uniform(0.35, 0.55), w, h), (x - sx * 0.05, y, z + h / 2 + 0.03), mi, tilt)
            y += w + random.uniform(0.005, 0.04)
            if random.random() < 0.03:
                y += random.uniform(0.3, 0.8)     # 빈 칸
    # 사다리 (놋쇠)
    lx = x - sx * 0.55
    ly = random.uniform(3, L - 3)
    for s in (-0.25, 0.25):
        cube(bm, (0.04, 0.04, Ht - 0.6), (lx, ly + s, (Ht - 0.6) / 2), 5)

def room_mesh(i):
    bm = bmesh.new()
    cube(bm, (Wd, L, 0.2), (0, L / 2, -0.1), 0)                 # 바닥
    cube(bm, (Wd, L, 0.3), (0, L / 2, Ht + 0.15), 1)            # 천장
    for b in range(4):                                         # 천장 들보 + 빛줄기
        y = 1.5 + b * (L - 3) / 3
        cube(bm, (Wd, 0.35, 0.45), (0, y, Ht - 0.22), 2)
    cube(bm, (0.05, L - 1, 0.05), (0, L / 2, Ht - 0.05), 6)
    shelves(bm, -1)
    shelves(bm, 1)
    end_wall(bm, L)                                             # 앞벽의 문 (다음 방으로)
    # 열린 문짝 두 장
    for sx in (-1, 1):
        hinge = Vector((sx * DW / 2, L - 0.3, DH / 2))
        rot = Matrix.Rotation(sx * math.radians(-105), 4, "Z")
        offset = rot @ Vector((-sx * DW / 4, 0, 0))
        cube(bm, (DW / 2, 0.12, DH - 0.1), hinge + offset, 9, rot)
    me = bpy.data.meshes.new(f"room_{i}")
    bm.to_mesh(me)
    bm.free()
    for m in MATS:
        me.materials.append(m)
    return me

for i in range(ROOMS):
    me = room_mesh(i)
    ob = bpy.data.objects.new(f"room_{i}", me)
    scn.collection.objects.link(ob)
    ob.location = (0, i * L, 0)
    # 방마다 문 중심을 축으로 조금씩 비틀린다
    ob.rotation_euler = (0, i * ROLL, 0)
    pivot = Vector((0, 0, DH / 2))
    ob.location = Vector((0, i * L, 0)) + pivot - Matrix.Rotation(i * ROLL, 3, "Y") @ pivot
    # 방마다 따뜻한 천장 조명 하나
    bpy.ops.object.light_add(type="AREA", location=ob.location + Matrix.Rotation(i * ROLL, 3, "Y") @ Vector((0, L / 2, Ht - 0.6)))
    lamp = bpy.context.object
    lamp.data.energy = 220
    lamp.data.size = 3.0
    lamp.data.color = (1.0, 0.82, 0.62)
    lamp.rotation_euler = (0, i * ROLL, 0)

# 가장 깊은 곳의 빛: 끝없는 방 너머로 새어 나오는 빛
bpy.ops.object.light_add(type="POINT", location=(0, ROOMS * L + 6, DH / 2))
far = bpy.context.object
far.data.energy = 60000
far.data.color = (0.75, 0.88, 1.0)
far.data.shadow_soft_size = 3

world = bpy.data.worlds.new("void")
scn.world = world
world.use_nodes = True
wn = world.node_tree
wn.nodes["Background"].inputs["Color"].default_value = (0.001, 0.0015, 0.003, 1)
vol = wn.nodes.new("ShaderNodeVolumePrincipled")
vol.inputs["Density"].default_value = 0.03
vol.inputs["Color"].default_value = (0.7, 0.72, 0.8, 1)
wn.links.new(vol.outputs["Volume"], wn.nodes["World Output"].inputs["Volume"])

cam_data = bpy.data.cameras.new("eye")
cam_data.lens = 24
cam_data.clip_end = 600
cam_data.dof.use_dof = True
cam_data.dof.focus_distance = 14
cam_data.dof.aperture_fstop = 4.0
cam = bpy.data.objects.new("eye", cam_data)
scn.collection.objects.link(cam)
cam.location = (0, 1.2, 2.3)
cam.rotation_euler = (math.radians(92), 0, 0)
scn.camera = cam

scn.render.filepath = OUT
bpy.ops.render.render(write_still=True)
print("WROTE", OUT)
