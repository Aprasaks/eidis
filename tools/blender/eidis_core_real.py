"""
EIDIS 코어 (실사판) – Blender 5.x, Cycles (2026-12-18)

DECHIVE: "블렌더로 선 점선 이런거 말고 실제처럼 에셋을 넣어서"
→ 진짜 조명(HDRI)과 진짜 금속 재질(텍스처)로 만든 '기계 안의 빛'.
  - 가운데: 유리 돔 안에서 끓는 빛 덩어리
  - 둘레: 구리선을 감은 코일 10칸, 칸 사이 틈으로 빛이 샌다
  - 바깥: 긁힌 금속판 하우징 + 볼트, 크롬 테두리
에셋 (전부 Poly Haven, CC0):
  studio_small_09_2k.hdr, metal_plate_02 2k (diff/nor_gl/rough/metal)
  위치: ~/Desktop/eidis-brand/concepts/core/assets/

사용법:
  blender -b -P eidis_core_real.py -- --still out.png [--size 1080] [--samples 128] [--frame 1]
  blender -b -P eidis_core_real.py -- --anim /dir/f_
"""
import bpy, math, os, sys

argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
def arg(name, default=None):
    return argv[argv.index(name) + 1] if name in argv else default

ASSETS = os.path.expanduser(arg("--assets", "~/Desktop/eidis-brand/concepts/core/assets"))
SIZE = int(arg("--size", "1080"))
FPS, LOOP = 24, 240
GOLD = (1.0, 0.55, 0.14, 1)
HOT = (1.0, 0.82, 0.55, 1)

for ob in list(bpy.data.objects):
    bpy.data.objects.remove(ob, do_unlink=True)
for coll in (bpy.data.meshes, bpy.data.materials, bpy.data.lights, bpy.data.cameras, bpy.data.worlds):
    for d in list(coll):
        coll.remove(d)
scn = bpy.context.scene
scn.frame_start, scn.frame_end = 1, LOOP
scn.render.fps = FPS
scn.render.resolution_x = scn.render.resolution_y = SIZE

# ───────── 렌더: Cycles + GPU
scn.render.engine = "CYCLES"
try:
    pr = bpy.context.preferences.addons["cycles"].preferences
    pr.compute_device_type = "METAL"
    pr.get_devices()
    for d in pr.devices:
        d.use = True
    scn.cycles.device = "GPU"
except Exception as e:
    print("gpu:", e)
scn.cycles.samples = int(arg("--samples", "128"))
scn.cycles.use_denoising = True
scn.view_settings.view_transform = "AgX"
scn.view_settings.look = "AgX - Punchy" if "AgX - Punchy" in [i.identifier for i in scn.view_settings.bl_rna.properties["look"].enum_items] else "None"

def img(name, noncolor=False):
    im = bpy.data.images.load(os.path.join(ASSETS, name), check_existing=True)
    if noncolor:
        im.colorspace_settings.name = "Non-Color"
    return im

# ───────── 세상: 카메라에는 어둠, 반사에는 진짜 스튜디오
w = bpy.data.worlds.new("w"); scn.world = w; w.use_nodes = True
nt = w.node_tree; nt.nodes.clear()
env = nt.nodes.new("ShaderNodeTexEnvironment"); env.image = img("studio_small_09_2k.hdr")
bg_h = nt.nodes.new("ShaderNodeBackground"); bg_h.inputs["Strength"].default_value = 0.9
bg_d = nt.nodes.new("ShaderNodeBackground"); bg_d.inputs["Color"].default_value = (0.004, 0.004, 0.006, 1)
lp = nt.nodes.new("ShaderNodeLightPath"); mix = nt.nodes.new("ShaderNodeMixShader")
out = nt.nodes.new("ShaderNodeOutputWorld")
nt.links.new(env.outputs["Color"], bg_h.inputs["Color"])
nt.links.new(lp.outputs["Is Camera Ray"], mix.inputs[0])
nt.links.new(bg_h.outputs[0], mix.inputs[1]); nt.links.new(bg_d.outputs[0], mix.inputs[2])
nt.links.new(mix.outputs[0], out.inputs["Surface"])

# ───────── 재질
def principled(name):
    m = bpy.data.materials.new(name); m.use_nodes = True
    n = m.node_tree; b = n.nodes["Principled BSDF"]
    return m, n, b

def plate_mat(name, tint=(1, 1, 1, 1), scale=0.9):
    """Poly Haven metal_plate_02 – 박스 투영이라 UV 없이도 이음새가 안 보인다."""
    m, n, b = principled(name)
    tc = n.nodes.new("ShaderNodeTexCoord"); mp = n.nodes.new("ShaderNodeMapping")
    mp.inputs["Scale"].default_value = (scale, scale, scale)
    n.links.new(tc.outputs["Object"], mp.inputs["Vector"])
    def tex(file, nc):
        t = n.nodes.new("ShaderNodeTexImage"); t.image = img(file, nc)
        t.projection = "BOX"; t.projection_blend = 0.25
        n.links.new(mp.outputs["Vector"], t.inputs["Vector"]); return t
    d = tex("metal_plate_02_diff_2k.jpg", False)
    r = tex("metal_plate_02_rough_2k.jpg", True)
    mt = tex("metal_plate_02_metal_2k.jpg", True)
    nm = tex("metal_plate_02_nor_gl_2k.jpg", True)
    mul = n.nodes.new("ShaderNodeMix"); mul.data_type = "RGBA"; mul.blend_type = "MULTIPLY"
    mul.inputs["Factor"].default_value = 1.0; mul.inputs["B"].default_value = tint
    n.links.new(d.outputs["Color"], mul.inputs["A"]); n.links.new(mul.outputs["Result"], b.inputs["Base Color"])
    n.links.new(r.outputs["Color"], b.inputs["Roughness"])
    n.links.new(mt.outputs["Color"], b.inputs["Metallic"])
    nmap = n.nodes.new("ShaderNodeNormalMap"); nmap.inputs["Strength"].default_value = 1.0
    n.links.new(nm.outputs["Color"], nmap.inputs["Color"]); n.links.new(nmap.outputs["Normal"], b.inputs["Normal"])
    return m

def metal(name, color, rough):
    m, n, b = principled(name)
    b.inputs["Base Color"].default_value = color; b.inputs["Metallic"].default_value = 1.0
    b.inputs["Roughness"].default_value = rough
    return m

def copper_coil(name):
    """구리선 감김: 웨이브 무늬를 범프로 – 촘촘한 선이 실제로 감긴 것처럼 빛을 받는다."""
    m, n, b = principled(name)
    b.inputs["Base Color"].default_value = (0.95, 0.45, 0.22, 1); b.inputs["Metallic"].default_value = 1.0
    b.inputs["Roughness"].default_value = 0.28
    tc = n.nodes.new("ShaderNodeTexCoord")
    wv = n.nodes.new("ShaderNodeTexWave"); wv.wave_type = "BANDS"; wv.bands_direction = "X"
    wv.inputs["Scale"].default_value = 60; wv.inputs["Distortion"].default_value = 0.4
    n.links.new(tc.outputs["Object"], wv.inputs["Vector"])
    bp = n.nodes.new("ShaderNodeBump"); bp.inputs["Strength"].default_value = 0.8; bp.inputs["Distance"].default_value = 0.01
    n.links.new(wv.outputs["Fac"], bp.inputs["Height"]); n.links.new(bp.outputs["Normal"], b.inputs["Normal"])
    return m

def glass(name):
    m, n, b = principled(name)
    b.inputs["Base Color"].default_value = (1, 0.95, 0.9, 1)
    b.inputs["Transmission Weight"].default_value = 1.0
    b.inputs["Roughness"].default_value = 0.04; b.inputs["IOR"].default_value = 1.45
    return m

def emit(name, color, strength):
    m = bpy.data.materials.new(name); m.use_nodes = True
    n = m.node_tree; n.nodes.clear()
    e = n.nodes.new("ShaderNodeEmission"); e.inputs["Color"].default_value = color; e.inputs["Strength"].default_value = strength
    o = n.nodes.new("ShaderNodeOutputMaterial"); n.links.new(e.outputs[0], o.inputs["Surface"])
    return m

def plasma(name):
    """빛 덩어리: 시간에 따라 끓는 노이즈 (W를 원으로 돌려 10초 반복)."""
    m = bpy.data.materials.new(name); m.use_nodes = True
    n = m.node_tree; n.nodes.clear()
    tc = n.nodes.new("ShaderNodeTexCoord")
    nz = n.nodes.new("ShaderNodeTexNoise"); nz.noise_dimensions = "4D"
    nz.inputs["Scale"].default_value = 3.5; nz.inputs["Detail"].default_value = 8; nz.inputs["Distortion"].default_value = 0.8
    n.links.new(tc.outputs["Object"], nz.inputs["Vector"])
    nz.inputs["W"].default_value = 0.0
    nz.inputs["W"].keyframe_insert("default_value", frame=1)
    nz.inputs["W"].default_value = 2.0
    nz.inputs["W"].keyframe_insert("default_value", frame=LOOP + 1)
    ramp = n.nodes.new("ShaderNodeValToRGB"); cr = ramp.color_ramp
    cr.elements[0].position = 0.38; cr.elements[0].color = (1.0, 0.22, 0.0, 1)
    cr.elements[1].position = 0.75; cr.elements[1].color = (1.0, 0.85, 0.55, 1)
    mid = cr.elements.new(0.55); mid.color = GOLD
    n.links.new(nz.outputs["Fac"], ramp.inputs["Fac"])
    e = n.nodes.new("ShaderNodeEmission")
    n.links.new(ramp.outputs["Color"], e.inputs["Color"])
    # 밝기도 노이즈를 따라: 골은 어둡고 줄기는 하얗게 탄다
    pw = n.nodes.new("ShaderNodeMath"); pw.operation = "POWER"; pw.inputs[1].default_value = 3.0
    n.links.new(nz.outputs["Fac"], pw.inputs[0])
    st = n.nodes.new("ShaderNodeMapRange"); st.inputs["To Min"].default_value = 1.5; st.inputs["To Max"].default_value = 40
    st.inputs["From Min"].default_value = 0.05; st.inputs["From Max"].default_value = 0.45
    n.links.new(pw.outputs[0], st.inputs["Value"]); n.links.new(st.outputs[0], e.inputs["Strength"])
    o = n.nodes.new("ShaderNodeOutputMaterial"); n.links.new(e.outputs[0], o.inputs["Surface"])
    return m

M_PLATE = plate_mat("plate", (0.55, 0.55, 0.6, 1))
M_PLATE_DARK = plate_mat("plate_dark", (0.22, 0.22, 0.25, 1), 1.3)
M_CHROME = metal("chrome", (0.9, 0.9, 0.92, 1), 0.08)
M_STEEL = metal("steel", (0.35, 0.35, 0.38, 1), 0.35)
M_COPPER = copper_coil("copper")
M_GLASS = glass("glass")
M_GLOW = emit("glow", (1.0, 0.30, 0.03, 1), 1.2)
M_PLASMA = plasma("plasma")

# ───────── 형태 (원판이 +Z를 향함)
root = bpy.data.objects.new("reactor", None); scn.collection.objects.link(root)

def put(ob, mat, bevel=0.0, smooth=True):
    ob.parent = root
    if mat:
        ob.data.materials.append(mat)
    if bevel:
        bv = ob.modifiers.new("bv", "BEVEL"); bv.width = bevel; bv.segments = 3; bv.limit_method = "ANGLE"
    if smooth:
        for p in ob.data.polygons:
            p.use_smooth = True
    return ob

def cyl(r, depth, z, mat, verts=128, bevel=0.01, name="cyl"):
    bpy.ops.mesh.primitive_cylinder_add(vertices=verts, radius=r, depth=depth, location=(0, 0, z))
    ob = bpy.context.object; ob.name = name; return put(ob, mat, bevel)

def ring(r_out, r_in, depth, z, mat, bevel=0.012, name="ring"):
    ob = cyl(r_out, depth, z, mat, bevel=0, name=name)
    bpy.ops.mesh.primitive_cylinder_add(vertices=128, radius=r_in, depth=depth * 3, location=(0, 0, z))
    cut = bpy.context.object
    bo = ob.modifiers.new("cut", "BOOLEAN"); bo.object = cut; bo.operation = "DIFFERENCE"
    bpy.context.view_layer.objects.active = ob; bpy.ops.object.modifier_apply(modifier="cut")
    bpy.data.objects.remove(cut, do_unlink=True)
    bv = ob.modifiers.new("bv", "BEVEL"); bv.width = bevel; bv.segments = 3; bv.limit_method = "ANGLE"
    for p in ob.data.polygons:
        p.use_smooth = True
    return ob

def torus(R, r, z, mat, name="torus"):
    bpy.ops.mesh.primitive_torus_add(major_radius=R, minor_radius=r, major_segments=160, minor_segments=24, location=(0, 0, z))
    ob = bpy.context.object; ob.name = name; return put(ob, mat)

# 뒷판 + 하우징
cyl(1.55, 0.22, -0.32, M_PLATE_DARK, bevel=0.02, name="backplate")
ring(1.48, 1.08, 0.38, 0.0, M_PLATE, bevel=0.02, name="housing")
ring(1.08, 0.98, 0.20, -0.06, M_STEEL, name="inner_wall")
torus(1.50, 0.028, 0.17, M_CHROME, "rim_out")
torus(1.08, 0.022, 0.19, M_CHROME, "rim_in")

# 볼트 (육각)
for i in range(16):
    a = 2 * math.pi * i / 16 + math.pi / 16
    bpy.ops.mesh.primitive_cylinder_add(vertices=6, radius=0.045, depth=0.05,
                                        location=(1.28 * math.cos(a), 1.28 * math.sin(a), 0.205), rotation=(0, 0, a))
    put(bpy.context.object, M_STEEL, bevel=0.006, smooth=False)

# 코일 10칸: 틈 사이로 빛이 샌다
cyl(1.0, 0.03, -0.19, M_GLOW, name="glow_floor")
for i in range(10):
    a = 2 * math.pi * i / 10
    bpy.ops.mesh.primitive_cube_add(size=1, location=(0.80 * math.cos(a), 0.80 * math.sin(a), -0.02), rotation=(0, 0, a))
    ob = bpy.context.object; ob.scale = (0.30, 0.20, 0.26)
    bpy.ops.object.transform_apply(scale=True)
    put(ob, M_COPPER, bevel=0.03)
    bpy.ops.mesh.primitive_cube_add(size=1, location=(0.80 * math.cos(a), 0.80 * math.sin(a), 0.125), rotation=(0, 0, a))
    cap = bpy.context.object; cap.scale = (0.33, 0.07, 0.04)
    bpy.ops.object.transform_apply(scale=True)
    put(cap, M_STEEL, bevel=0.01)

# 가운데: 크롬 베젤 + 유리 돔 + 빛 덩어리
torus(0.60, 0.05, 0.10, M_CHROME, "bezel")
ring(0.64, 0.56, 0.16, 0.0, M_STEEL, name="bezel_base")
bpy.ops.mesh.primitive_uv_sphere_add(segments=96, ring_count=48, radius=0.55, location=(0, 0, 0.0))
dome = put(bpy.context.object, M_GLASS); dome.name = "dome"
bpy.ops.mesh.primitive_uv_sphere_add(segments=96, ring_count=48, radius=0.34, location=(0, 0, 0.02))
core = put(bpy.context.object, M_PLASMA); core.name = "core"
torus(0.42, 0.012, 0.02, M_GLOW, "halo")

# 안쪽 빛 (코일과 하우징을 실제로 비춤)
ld = bpy.data.lights.new("core_light", "POINT"); ld.energy = 25; ld.color = GOLD[:3]; ld.shadow_soft_size = 0.3
li = bpy.data.objects.new("core_light", ld); li.parent = root; li.location = (0, 0, 0.05); scn.collection.objects.link(li)

# 천천히 돎 (코어 둘레만, 정수 바퀴)
root.rotation_euler = (0, 0, 0)
root.keyframe_insert("rotation_euler", index=2, frame=1)
root.rotation_euler[2] = math.radians(36)  # 코일 한 칸 = 36° → 끊김 없이 반복
root.keyframe_insert("rotation_euler", index=2, frame=LOOP + 1)
for fc in (root.animation_data.action.fcurves if hasattr(root.animation_data.action, "fcurves") else []):
    for k in fc.keyframe_points:
        k.interpolation = "LINEAR"

# ───────── 카메라 (살짝 비스듬히 – 두께가 보이게)
cd = bpy.data.cameras.new("cam"); cd.lens = 55
cam = bpy.data.objects.new("cam", cd); scn.collection.objects.link(cam)
cam.location = (1.4, -2.6, 5.2)
tgt = bpy.data.objects.new("tgt", None); scn.collection.objects.link(tgt); tgt.location = (0, 0, -0.05)
tr = cam.constraints.new("TRACK_TO"); tr.target = tgt; tr.track_axis = "TRACK_NEGATIVE_Z"; tr.up_axis = "UP_Y"
scn.camera = cam
cd.dof.use_dof = True; cd.dof.focus_object = tgt; cd.dof.aperture_fstop = 5.6

# ───────── 블룸
scn.render.use_compositing = True
ng = bpy.data.node_groups.new("glow", "CompositorNodeTree"); scn.compositing_node_group = ng
rl = ng.nodes.new("CompositorNodeRLayers"); gl = ng.nodes.new("CompositorNodeGlare")
gl.inputs["Type"].default_value = "Bloom"
try:
    gl.inputs["Threshold"].default_value = 2.5; gl.inputs["Strength"].default_value = 0.25; gl.inputs["Size"].default_value = 0.8
except Exception as e:
    print("glare opts:", e)
outn = ng.nodes.new("NodeGroupOutput"); ng.interface.new_socket("Image", in_out="OUTPUT", socket_type="NodeSocketColor")
ng.links.new(rl.outputs["Image"], gl.inputs["Image"]); ng.links.new(gl.outputs["Image"], outn.inputs[0])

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
