"""
EIDIS의 방 (2026-12-02) — 미래형 아카이브. 콘크리트·유리·청록 빛줄기, 모니터가 가득한 방.
통유리창 너머로 끝없는 거대 구조 도시. 모니터에는 실제 EIDIS 화면과 렌더를 띄운다
(~/.jarvis-lab/assets/eidis-room-screens/*.png, 이 맥 안에서만 쓰는 캡처).

정지 시험:  blender -b --factory-startup -P eidis_room.py -- --still out.png [--half] [--samples 96]
"""
import bpy, bmesh, math, os, random, sys
from mathutils import Matrix, Vector

argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
def arg(name, default):
    return argv[argv.index(name) + 1] if name in argv else default
OUT = arg("--still", "/tmp/eidis_room.png")
HALF = "--half" in argv
SAMPLES = int(arg("--samples", "96"))
random.seed(int(arg("--seed", "4")))
SCREENS = os.path.expanduser("~/.jarvis-lab/assets/eidis-room-screens")
PH = os.path.expanduser("~/.jarvis-lab/assets/polyhaven")

bpy.ops.wm.read_factory_settings(use_empty=True)
scn = bpy.context.scene
scn.render.engine = "CYCLES"
scn.cycles.samples = SAMPLES
scn.cycles.use_denoising = True
scn.cycles.max_bounces = 6
scn.render.resolution_x, scn.render.resolution_y = (960, 540) if HALF else (1920, 1080)
scn.view_settings.view_transform = "AgX"
scn.view_settings.look = "AgX - Medium High Contrast"
try:
    prefs = bpy.context.preferences.addons["cycles"].preferences
    prefs.compute_device_type = "METAL"; prefs.get_devices()
    for d in prefs.devices: d.use = True
    scn.cycles.device = "GPU"
except Exception as e:
    print("GPU setup skipped:", e)

# ---------- 재질 ----------
def principled(name, color, rough=0.5, metal=0.0, emit=None, strength=0.0, trans=0.0, ior=1.45):
    m = bpy.data.materials.new(name); m.use_nodes = True
    p = m.node_tree.nodes["Principled BSDF"]
    p.inputs["Base Color"].default_value = (*color, 1)
    p.inputs["Roughness"].default_value = rough
    p.inputs["Metallic"].default_value = metal
    if trans:
        p.inputs["Transmission Weight"].default_value = trans
        p.inputs["IOR"].default_value = ior
    if emit:
        p.inputs["Emission Color"].default_value = (*emit, 1)
        p.inputs["Emission Strength"].default_value = strength
    return m

def textured(name, tex, tile, dark=1.0, rough_mul=1.0):
    m = principled(name, (0.3, 0.3, 0.3))
    nt = m.node_tree; N = nt.nodes; L = nt.links; p = N["Principled BSDF"]
    d = os.path.join(PH, tex)
    if not os.path.isdir(d):
        return m
    geo = N.new("ShaderNodeNewGeometry")
    sc = N.new("ShaderNodeVectorMath"); sc.operation = "SCALE"; sc.inputs["Scale"].default_value = 1.0 / tile
    L.new(geo.outputs["Position"], sc.inputs[0])
    def img(n, color=True):
        t = N.new("ShaderNodeTexImage"); t.image = bpy.data.images.load(os.path.join(d, n + ".jpg"), check_existing=True)
        if not color: t.image.colorspace_settings.name = "Non-Color"
        t.projection = "BOX"; t.projection_blend = 0.2
        L.new(sc.outputs["Vector"], t.inputs["Vector"]); return t
    mix = N.new("ShaderNodeMix"); mix.data_type = "RGBA"; mix.blend_type = "MULTIPLY"; mix.inputs["Factor"].default_value = 1
    L.new(img("diff").outputs["Color"], mix.inputs["A"]); mix.inputs["B"].default_value = (dark, dark, dark, 1)
    L.new(mix.outputs["Result"], p.inputs["Base Color"])
    rm = N.new("ShaderNodeMath"); rm.operation = "MULTIPLY"; rm.inputs[1].default_value = rough_mul
    L.new(img("rough", False).outputs["Color"], rm.inputs[0]); L.new(rm.outputs[0], p.inputs["Roughness"])
    nm = N.new("ShaderNodeNormalMap"); L.new(img("nor", False).outputs["Color"], nm.inputs["Color"]); L.new(nm.outputs["Normal"], p.inputs["Normal"])
    return m

def screen_material(name, image, strength=3.0):
    m = bpy.data.materials.new(name); m.use_nodes = True
    nt = m.node_tree; N = nt.nodes; L = nt.links; p = N["Principled BSDF"]
    p.inputs["Base Color"].default_value = (0.01, 0.01, 0.01, 1)
    p.inputs["Roughness"].default_value = 0.08                # 유리 화면의 반사
    path = os.path.join(SCREENS, image)
    if os.path.exists(path):
        uv = N.new("ShaderNodeTexCoord")
        t = N.new("ShaderNodeTexImage"); t.image = bpy.data.images.load(path, check_existing=True)
        t.extension = "CLIP"
        L.new(uv.outputs["UV"], t.inputs["Vector"])
        L.new(t.outputs["Color"], p.inputs["Emission Color"])
    else:
        p.inputs["Emission Color"].default_value = (0.2, 0.7, 1, 1)
    p.inputs["Emission Strength"].default_value = strength
    return m

M_CONCRETE = textured("concrete", "concrete_tile_facade", 3.0, dark=0.55)
M_FLOOR = principled("floor", (0.015, 0.015, 0.017), rough=0.22)                 # 윤이 나는 검은 바닥
M_DARK = principled("dark_metal", (0.025, 0.027, 0.03), rough=0.35, metal=0.8)
M_DESK = principled("desk", (0.01, 0.01, 0.012), rough=0.45)
M_GLASS = principled("glass", (0.9, 0.95, 1.0), rough=0.02, trans=1.0)
M_CYAN = principled("cyan_line", (0.3, 0.9, 1), emit=(0.25, 0.85, 1.0), strength=12)
M_WARM = principled("warm_lamp", (1, 0.8, 0.6), emit=(1.0, 0.72, 0.45), strength=25)
M_LED = principled("rack_led", (0.3, 1, 0.9), emit=(0.2, 1.0, 0.85), strength=20)
M_LED_A = principled("rack_led_amber", (1, 0.6, 0.2), emit=(1.0, 0.55, 0.15), strength=15)

def box(name, size, loc, mat, rot=(0, 0, 0)):
    bpy.ops.mesh.primitive_cube_add(size=1, location=loc, rotation=rot)
    o = bpy.context.object; o.name = name; o.scale = size
    o.data.materials.append(mat)
    return o

def screen(name, image, w, h, loc, rot, strength=3.0, bezel=0.03):
    """모니터: 얇은 몸체 + 앞면에 이미지가 빛나는 판."""
    body = box(name + "_body", (w + bezel * 2, 0.05, h + bezel * 2), loc, M_DARK, rot)
    bpy.ops.mesh.primitive_plane_add(size=1, location=(0, 0, 0))
    pl = bpy.context.object; pl.name = name
    pl.scale = (w, h, 1)
    pl.rotation_euler = (math.radians(90), 0, 0)
    bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)
    pl.data.materials.append(screen_material(name + "_m", image, strength))
    pl.matrix_world = Matrix.Translation(Vector(loc)) @ Matrix.Rotation(rot[2], 4, "Z") @ Matrix.Rotation(rot[0], 4, "X") @ Matrix.Translation((0, -0.03, 0))
    return pl

W, D, H = 14.0, 11.0, 5.0     # 방 폭(x)·깊이(y)·높이(z). 카메라는 y<0 쪽에서 +y(창문)를 본다

# ---------- 방 껍데기 ----------
box("floor", (W, D, 0.2), (0, D / 2, -0.1), M_FLOOR)
box("ceiling", (W, D, 0.3), (0, D / 2, H + 0.15), M_CONCRETE)
box("wall_left", (0.4, D, H), (-W / 2 - 0.2, D / 2, H / 2), M_CONCRETE)
box("wall_right", (0.4, D, H), (W / 2 + 0.2, D / 2, H / 2), M_CONCRETE)
# 천장 빛줄기
for x in (-4.5, -1.5, 1.5, 4.5):
    box("ceiling_line", (0.06, D - 1, 0.04), (x, D / 2, H - 0.02), M_CYAN)

# ---------- 정면: 통유리창 (창틀 격자) ----------
win_y = D
for x in range(-7, 8, 2):
    box("mullion", (0.12, 0.25, H), (x, win_y, H / 2), M_DARK)
for z in (0.0, H * 0.5, H):
    box("transom", (W, 0.25, 0.12), (0, win_y, z), M_DARK)
box("glass", (W, 0.04, H), (0, win_y + 0.05, H / 2), M_GLASS)

# 창밖: 끝없는 거대 구조 도시 (렌더 이미지를 멀리 크게 띄움)
bpy.ops.mesh.primitive_plane_add(size=1, location=(0, win_y + 40, H / 2 + 2))
city = bpy.context.object; city.scale = (16 * 6, 9 * 6, 1); city.rotation_euler = (math.radians(90), 0, 0)
city.data.materials.append(screen_material("city_view", "megacity.png", 2.2))

# ---------- 오른쪽 벽: 모니터 벽 ----------
wall_imgs = ["overview.png", "weather.png", "stocks.png", "flight.png", "rooms.png", "castle.png",
             "core.png", "brand.png", "neurons.png", "megacity.png", "overview.png", "flight.png"]
k = 0
for row in range(3):
    for col in range(4):
        y = 2.2 + col * 1.85
        z = 1.1 + row * 1.15
        screen(f"wall_screen_{row}_{col}", wall_imgs[k % len(wall_imgs)], 1.7, 0.96,
               (W / 2 - 0.12, y, z), (0, 0, math.radians(-90)), strength=2.2)
        k += 1
box("monitor_wall_back", (0.1, 7.8, 3.8), (W / 2 - 0.05, 5.0, 2.25), M_DARK)

# ---------- 왼쪽 벽: 서버 랙 + 데이터 아카이브 서랍 ----------
for i in range(6):
    y = 1.6 + i * 1.3
    box("rack", (0.9, 1.0, 3.2), (-W / 2 + 0.55, y, 1.6), M_DARK)
    for u in range(28):
        z = 0.3 + u * 0.1
        if random.random() < 0.7:
            box("led", (0.02, 0.03, 0.015), (-W / 2 + 1.01, y + random.uniform(-0.4, 0.4), z),
                M_LED if random.random() < 0.8 else M_LED_A)
    box("rack_line", (0.02, 0.9, 0.02), (-W / 2 + 1.02, y, 3.18), M_CYAN)

# ---------- 가운데: 책상 + 곡면 모니터 3대 ----------
box("desk_top", (3.6, 1.3, 0.06), (0, 5.2, 0.76), M_DESK)
box("desk_leg_l", (0.08, 1.1, 0.74), (-1.65, 5.2, 0.37), M_DARK)
box("desk_leg_r", (0.08, 1.1, 0.74), (1.65, 5.2, 0.37), M_DARK)
box("desk_glow", (3.5, 0.02, 0.02), (0, 4.56, 0.74), M_CYAN)
for i, (img, ang) in enumerate([("weather.png", -28), ("overview.png", 0), ("core.png", 28)]):
    a = math.radians(ang)
    cx = math.sin(a) * 1.15
    cy = 5.55 + (1 - math.cos(a)) * 0.6
    screen(f"desk_screen_{i}", img, 1.05, 0.6, (cx, cy, 1.25), (0, 0, -a), strength=3.0)
    box("stand", (0.05, 0.05, 0.4), (cx, cy + 0.05, 0.98), M_DARK)
box("keyboard", (0.9, 0.3, 0.02), (0, 4.95, 0.8), M_DARK)
box("keyboard_glow", (0.88, 0.28, 0.005), (0, 4.95, 0.812), principled("kb_glow", (0.2, 0.6, 1), emit=(0.2, 0.6, 1), strength=1.5))
# 스탠드 조명
box("lamp_arm", (0.03, 0.03, 0.7), (1.5, 5.6, 1.15), M_DARK)
box("lamp_head", (0.35, 0.12, 0.06), (1.35, 5.45, 1.5), M_WARM)
bpy.ops.object.light_add(type="SPOT", location=(1.35, 5.45, 1.45))
spot = bpy.context.object; spot.data.energy = 120; spot.data.color = (1, 0.75, 0.5); spot.data.spot_size = math.radians(70)
spot.rotation_euler = (math.radians(15), 0, 0)
# 의자
box("chair_seat", (0.6, 0.6, 0.08), (0, 4.3, 0.5), M_DARK)
box("chair_back", (0.6, 0.08, 0.8), (0, 4.0, 0.95), M_DARK)
box("chair_post", (0.06, 0.06, 0.45), (0, 4.3, 0.23), M_DARK)

# ---------- 공기 + 조명 ----------
world = bpy.data.worlds.new("w"); scn.world = world; world.use_nodes = True
wn = world.node_tree
wn.nodes["Background"].inputs["Color"].default_value = (0.002, 0.003, 0.006, 1)
vol = wn.nodes.new("ShaderNodeVolumePrincipled")
vol.inputs["Density"].default_value = 0.008
wn.links.new(vol.outputs["Volume"], wn.nodes["World Output"].inputs["Volume"])
# 창밖 도시빛이 방 안으로 들어오는 넓은 빛
bpy.ops.object.light_add(type="AREA", location=(0, D - 0.5, H / 2))
a = bpy.context.object; a.data.energy = 350; a.data.size = 12; a.data.size_y = 4; a.data.shape = "RECTANGLE"
a.data.color = (1.0, 0.55, 0.25); a.rotation_euler = (math.radians(-90), 0, 0)

# ---------- 카메라 ----------
cam_data = bpy.data.cameras.new("eye"); cam_data.lens = 16
cam_data.dof.use_dof = True; cam_data.dof.focus_distance = 6.0; cam_data.dof.aperture_fstop = 2.8
cam = bpy.data.objects.new("eye", cam_data); scn.collection.objects.link(cam)
cam.location = (0.6, 0.3, 1.7)
cam.rotation_euler = (math.radians(86), 0, math.radians(8))
scn.camera = cam

scn.render.filepath = OUT
bpy.ops.render.render(write_still=True)
print("WROTE", OUT)
