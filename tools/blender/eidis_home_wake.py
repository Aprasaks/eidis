"""
EIDIS 방 — "Hey EIDIS" 3D 연출 (2026-12-02). eidis_home.py로 방을 짓고,
부르면 별이 깨어나고 → 시선(카메라)이 창으로 다가가며 방은 흐려지고 → 별이 듣고 → 창유리에 날씨 보드가 맺힌다.

  blender -b --factory-startup -P eidis_home_wake.py -- --out DIR/ --panel panel.png [--frames 1-264] [--samples 32] [--time ...]
"""
import bpy, math, os, sys
from mathutils import Vector
argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
def arg(n, d): return argv[argv.index(n) + 1] if n in argv else d
HERE = os.path.dirname(os.path.abspath(__file__))
sys.argv = [sys.argv[0], "--"] + argv + ["--build-only"]
exec(compile(open(os.path.join(HERE, "eidis_home.py")).read(), "eidis_home.py", "exec"))

FPS = 24
def F(sec): return int(round(sec * FPS)) + 1
scn.render.fps = FPS
scn.frame_start, scn.frame_end = 1, F(11.0)
fr = arg("--frames", "")
if fr: a_, b_ = fr.split("-"); scn.frame_start, scn.frame_end = int(a_), int(b_)
scn.render.resolution_x, scn.render.resolution_y = 1280, 720
scn.cycles.samples = int(arg("--samples", "32"))
scn.render.use_persistent_data = True
scn.render.image_settings.file_format = "PNG"
scn.render.filepath = arg("--out", "/tmp/eidis_wake/")

def key(sock_or_obj, path, pts, interp="BEZIER"):
    for t, v in pts:
        setattr(sock_or_obj, path, v) if not isinstance(v, (tuple, list)) or path != "default_value" else None
        if path == "default_value":
            sock_or_obj.default_value = v
        sock_or_obj.keyframe_insert(path, frame=F(t))

# ---- 카메라: 책상 앞 → 창 쪽으로 ----
cam = scn.camera
p0, p1 = Vector(cam.location), Vector((0.9, 3.0, 1.42))
r0, r1 = Vector(cam.rotation_euler), Vector((math.radians(94), 0, math.radians(-8)))
for t, k in ((0, 0), (1.3, 0), (3.1, 1), (11.0, 1)):
    cam.location = p0.lerp(p1, k); cam.rotation_euler = r0.lerp(r1, k)
    cam.keyframe_insert("location", frame=F(t)); cam.keyframe_insert("rotation_euler", frame=F(t))
# 천천히 계속 다가가는 숨
cam.location = p1 + Vector((0.12, 0.35, 0.02)); cam.keyframe_insert("location", frame=F(11.0))
cd = cam.data
for t, fd, fs in ((0, 6.0, 5.6), (1.3, 6.0, 5.6), (3.1, 4.85, 2.0), (11.0, 4.5, 2.0)):
    cd.dof.focus_distance = fd; cd.dof.aperture_fstop = fs
    cd.dof.keyframe_insert("focus_distance", frame=F(t)); cd.dof.keyframe_insert("aperture_fstop", frame=F(t))

# ---- 방이 한 걸음 물러난다 (빛을 낮춘다) ----
def mat_emit(name): return bpy.data.materials[name].node_tree.nodes["Principled BSDF"].inputs["Emission Strength"]
for name, base in (("led", 20), ("led_soft", 5), ("orb_glow", 18)):
    s_ = mat_emit(name)
    key(s_, "default_value", [(0, base), (1.3, base), (3.1, base * 0.45), (10.3, base * 0.45), (11.0, base * 0.7)])
for ob in scn.objects:
    if ob.type == "LIGHT" and ob.data.type in ("AREA", "POINT"):
        e = ob.data.energy
        for t, k in ((0, 1), (1.3, 1), (3.1, 0.5), (10.3, 0.5), (11.0, 0.7)):
            ob.data.energy = e * k; ob.data.keyframe_insert("energy", frame=F(t))

# ---- 별: 부르면 번쩍, 듣는 동안 숨, 대답할 때 한 번 더 ----
star_s = mat_emit("eidis_star")
pts = [(0, 400), (0.95, 400), (1.12, 9000), (1.7, 1200)]
t = 2.0
while t < 4.7:
    pts += [(t, 1900), (t + 0.42, 900)]; t += 0.84
pts += [(4.85, 900), (5.05, 7000), (5.6, 1000), (10.3, 800), (11.0, 400)]
key(star_s, "default_value", pts)
orbit_s = mat_emit("orbit_line")
key(orbit_s, "default_value", [(0, 30), (0.95, 30), (1.2, 160), (2.0, 70), (4.7, 70), (5.05, 150), (5.8, 55), (10.3, 55), (11.0, 30)])

# 듣는 동안 별에서 퍼지는 빛의 고리
star = bpy.data.objects["eidis_star"]
def ripple_mat():
    m = bpy.data.materials.new("ripple"); t_ = m.node_tree
    for n in list(t_.nodes):
        if n.type != "OUTPUT_MATERIAL": t_.nodes.remove(n)
    e_ = t_.nodes.new("ShaderNodeEmission"); e_.inputs["Color"].default_value = (1.0, 0.92, 0.8, 1); e_.inputs["Strength"].default_value = 0
    tr_ = t_.nodes.new("ShaderNodeBsdfTransparent"); ad = t_.nodes.new("ShaderNodeAddShader")
    t_.links.new(tr_.outputs[0], ad.inputs[0]); t_.links.new(e_.outputs[0], ad.inputs[1])
    t_.links.new(ad.outputs[0], t_.nodes["Material Output"].inputs["Surface"])
    return m, e_.inputs["Strength"]
for k in range(3):
    bpy.ops.mesh.primitive_torus_add(major_radius=1.0, minor_radius=0.025, major_segments=128, minor_segments=6, location=star.location)
    rg = bpy.context.object; rm_, es = ripple_mat(); rg.data.materials.append(rm_)
    rg.rotation_euler = (math.radians(90 - 12), 0, 0)
    rg.visible_diffuse = False; rg.visible_shadow = False
    t = 2.0 + k * 0.28
    rg.scale = (0.5, 0.5, 0.5); rg.keyframe_insert("scale", frame=1)
    key(es, "default_value", [(0, 0), (t - 0.01, 0)])
    while t < 3.6:                      # 마지막 고리도 4.5초 전에 사라진다 (앱은 4.8초 장면에서 멈춰 듣는다)
        rg.scale = (0.5, 0.5, 0.5); rg.keyframe_insert("scale", frame=F(t))
        rg.scale = (7, 7, 7); rg.keyframe_insert("scale", frame=F(t + 0.84) - 1)
        key(es, "default_value", [(t, 60), (t + 0.84 - 1 / FPS, 0)])
        t += 0.84
    for fc in (rg.animation_data.action.fcurves if hasattr(rg.animation_data.action, "fcurves") else []):
        for kp in fc.keyframe_points: kp.interpolation = "LINEAR"

# ---- 창유리 위 날씨 보드 ----
img = bpy.data.images.load(arg("--panel", ""))
asp = img.size[1] / img.size[0]
bpy.ops.mesh.primitive_plane_add(size=1, location=(2.95, 7.8, 1.95))
pn = bpy.context.object; pn.name = "board"; pn.rotation_euler = (math.radians(90), 0, math.radians(-4))
PW = 1.7; pn.scale = (PW, PW * asp, 1)
pm = bpy.data.materials.new("board"); pn.data.materials.append(pm); nt = pm.node_tree
for n in list(nt.nodes):
    if n.type != "OUTPUT_MATERIAL": nt.nodes.remove(n)
ti = nt.nodes.new("ShaderNodeTexImage"); ti.image = img
em = nt.nodes.new("ShaderNodeEmission"); em.inputs["Strength"].default_value = 3.2
tr = nt.nodes.new("ShaderNodeBsdfTransparent"); ms = nt.nodes.new("ShaderNodeMixShader")
fade = nt.nodes.new("ShaderNodeMath"); fade.operation = "MULTIPLY"; fade.inputs[1].default_value = 0.0
nt.links.new(ti.outputs["Alpha"], fade.inputs[0]); nt.links.new(fade.outputs[0], ms.inputs["Fac"])
nt.links.new(ti.outputs["Color"], em.inputs["Color"]); nt.links.new(tr.outputs[0], ms.inputs[1]); nt.links.new(em.outputs[0], ms.inputs[2])
nt.links.new(ms.outputs[0], nt.nodes["Material Output"].inputs["Surface"])
pn.visible_diffuse = False; pn.visible_shadow = False
key(fade.inputs[1], "default_value", [(0, 0), (4.95, 0), (5.7, 1), (10.2, 1), (10.8, 0)])
for t, sc in ((0, 0.9), (4.95, 0.9), (5.7, 1.0), (10.8, 1.02)):
    pn.scale = (PW * sc, PW * asp * sc, 1); pn.keyframe_insert("scale", frame=F(t))

print("WAKE frames", scn.frame_start, scn.frame_end)
if "--debug-board" in argv:
    nt.links.new(em.outputs[0], nt.nodes["Material Output"].inputs["Surface"]); em.inputs["Color"].default_value = (1, 0, 0, 1)
    for l_ in list(nt.links):
        if l_.to_socket == em.inputs["Color"]: nt.links.remove(l_)
if "--probe" in argv:
    for f_ in (100, 150):
        scn.frame_set(f_); print("PROBE", f_, fade.inputs[1].default_value, tuple(pn.scale), pn.matrix_world.translation, img.size, img.has_data)
if "--still-frame" in argv:
    scn.frame_set(int(arg("--still-frame", "1")))
    scn.render.filepath = arg("--out", "/tmp/") + f"still_{scn.frame_current:04d}.png"
    bpy.ops.render.render(write_still=True)
else:
    bpy.ops.render.render(animation=True)
print("DONE")
