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
def building_material():
    m = bpy.data.materials.new("building")
    m.use_nodes = True
    nt = m.node_tree; N = nt.nodes; Lk = nt.links
    p = N["Principled BSDF"]
    p.inputs["Base Color"].default_value = (0.035, 0.028, 0.026, 1)
    p.inputs["Roughness"].default_value = 0.42
    geo = N.new("ShaderNodeNewGeometry")
    scale = N.new("ShaderNodeVectorMath"); scale.operation = "MULTIPLY"
    scale.inputs[1].default_value = (0.9, 0.9, 1.3)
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
    bz = band(sep.outputs["Z"], 0.25, 0.75)
    bx = band(sep.outputs["X"], 0.2, 0.8)
    by = band(sep.outputs["Y"], 0.2, 0.8)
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
LENGTH = float(arg("--length", "1600"))
HALF_W, HALF_H = 95.0, 70.0          # 통로 단면 (가운데 비어 있는 '하늘 길')
CLEAR = 0.58                          # 가운데 비워 둘 비율

def skyline(side):
    """side: floor / ceil / left / right. 면에서 통로 안쪽으로 솟은 건물들."""
    bm = bmesh.new()
    span = HALF_W if side in ("floor", "ceil") else HALF_H
    depth_max = (HALF_H if side in ("floor", "ceil") else HALF_W) * (1 - CLEAR)
    y = 0.0
    while y < LENGTH:
        dy = random.uniform(6, 18)
        u = -span
        while u < span:
            du = random.uniform(5, 16)
            # 가장자리에 가까울수록(모서리) 키가 큼, 가운데 줄은 낮게
            edge = abs(u + du / 2) / span
            h = random.lognormvariate(math.log(depth_max * (0.25 + 0.6 * edge)), 0.45)
            h = min(h, depth_max * 1.05)
            if random.random() < 0.07:
                h *= 1.8                            # 가끔 솟은 탑
            c = u + du / 2
            yy = y + dy / 2
            if side == "floor":
                cube(bm, (du * 0.92, dy * 0.92, h), (c, yy, -HALF_H + h / 2))
                if random.random() < 0.3:          # 층층이 얹힌 작은 블록
                    cube(bm, (du * 0.5, dy * 0.5, h * 0.25), (c, yy, -HALF_H + h + h * 0.125))
            elif side == "ceil":
                cube(bm, (du * 0.92, dy * 0.92, h), (c, yy, HALF_H - h / 2))
            elif side == "left":
                cube(bm, (h, dy * 0.92, du * 0.92), (-HALF_W + h / 2, yy, c))
            else:
                cube(bm, (h, dy * 0.92, du * 0.92), (HALF_W - h / 2, yy, c))
            u += du
        y += dy
    me = bpy.data.meshes.new(f"skyline_{side}")
    bm.to_mesh(me); bm.free()
    me.materials.append(M_B)
    ob = bpy.data.objects.new(me.name, me)
    scn.collection.objects.link(ob)
    return ob

for s in ("floor", "ceil", "left", "right"):
    skyline(s)

# ---------- 소실점의 주황빛 ----------
bpy.ops.mesh.primitive_uv_sphere_add(radius=60, location=(0, LENGTH + 120, 0))
core = bpy.context.object; core.data.materials.append(M_CORE)
for k in range(4):
    bpy.ops.object.light_add(type="POINT", location=(random.uniform(-30, 30), LENGTH * (0.45 + 0.15 * k), random.uniform(-20, 20)))
    l = bpy.context.object; l.data.energy = 3.0e6; l.data.color = (1.0, 0.45, 0.15); l.data.shadow_soft_size = 20

# ---------- 가운데 빛의 길: 바닥·천장 한가운데로 소실점까지 이어지는 주황 띠 ----------
M_AVE = bpy.data.materials.new("avenue"); M_AVE.use_nodes = True
pa = M_AVE.node_tree.nodes["Principled BSDF"]
pa.inputs["Emission Color"].default_value = (1.0, 0.5, 0.15, 1); pa.inputs["Emission Strength"].default_value = 6
bm = bmesh.new()
for zc in (-HALF_H * 0.42, HALF_H * 0.42):
    y = 0.0
    while y < LENGTH:
        seg = random.uniform(8, 30)
        cube(bm, (random.uniform(1.0, 2.5), seg, 0.3), (random.uniform(-6, 6), y + seg / 2, zc))
        y += seg + random.uniform(2, 20)
me = bpy.data.meshes.new("avenue"); bm.to_mesh(me); bm.free(); me.materials.append(M_AVE)
scn.collection.objects.link(bpy.data.objects.new("avenue", me))
# 소실점 쪽에서 통로를 비추는 넓은 빛 (건물 윤곽이 보이게)
bpy.ops.object.light_add(type="AREA", location=(0, LENGTH * 0.7, 0))
fill = bpy.context.object; fill.data.energy = 7.0e6; fill.data.size = 120; fill.data.color = (1.0, 0.5, 0.2)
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
wn.nodes["Background"].inputs["Color"].default_value = (0.003, 0.0015, 0.001, 1)
vol = wn.nodes.new("ShaderNodeVolumePrincipled")
vol.inputs["Density"].default_value = float(arg("--fog", "0.006"))
vol.inputs["Color"].default_value = (1.0, 0.6, 0.35, 1)
wn.links.new(vol.outputs["Volume"], wn.nodes["World Output"].inputs["Volume"])

# ---------- 카메라: 통로 한가운데에서 소실점을 본다 ----------
cam_data = bpy.data.cameras.new("eye"); cam_data.lens = 16; cam_data.clip_end = LENGTH + 600
cam = bpy.data.objects.new("eye", cam_data); scn.collection.objects.link(cam)
cam.location = (0, -10, 4)
cam.rotation_euler = (math.radians(90), 0, 0)
scn.camera = cam

# ---------- 빛 번짐 (합성) ----------
if "--glow" in argv:
  try:
      tree = bpy.data.node_groups.new("glow", "CompositorNodeTree")
      rl = tree.nodes.new("CompositorNodeRLayers")
      gl = tree.nodes.new("CompositorNodeGlare")
      try:
          gl.glare_type = "FOG_GLOW"; gl.quality = "HIGH"; gl.threshold = 2.5
      except Exception:
          pass
      out = tree.nodes.new("NodeGroupOutput")
      tree.interface.new_socket("Image", in_out="OUTPUT", socket_type="NodeSocketColor")
      tree.links.new(rl.outputs["Image"], gl.inputs[0])
      tree.links.new(gl.outputs[0], out.inputs[0])
      scn.compositing_node_group = tree
      scn.render.use_compositing = True
  except Exception as e:
      print("compositor glow skipped:", e)

scn.render.filepath = OUT
bpy.ops.render.render(write_still=True)
print("WROTE", OUT)
