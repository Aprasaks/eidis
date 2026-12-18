"""
DECHIVE 칩 – Blender 5.x, Cycles (2026-12-18)

DECHIVE: "중간에 DECHIVE라는 칩을 두고 빛나는 걸 움직이는 3D로."
  - 어두운 회로판 위 가운데 칩 (윗면에 DECHIVE 글자가 빛남, 사방에 다리)
  - 칩 다리에서 회로선이 사방으로 뻗음 (곧게 → 45° 꺾임 → 곧게, 끝에 패드)
  - 빛 알갱이가 칩에서 바깥으로 회로선을 타고 흐름 (10초 끊김 없는 반복)
반사용 조명: Poly Haven studio_small_09 (CC0), ~/Desktop/eidis-brand/concepts/core/assets/

사용법:
  blender -b -P dechive_chip.py -- --still out.png [--size 1080] [--samples 96] [--frame 1]
  blender -b -P dechive_chip.py -- --anim /dir/f_ [--size 1080] [--samples 48]
"""
import bpy, math, os, random, sys

argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
def arg(name, default=None):
    return argv[argv.index(name) + 1] if name in argv else default

ASSETS = os.path.expanduser(arg("--assets", "~/Desktop/eidis-brand/concepts/core/assets"))
SIZE = int(arg("--size", "1080"))
FPS, LOOP = 24, 240
CYAN = (0.10, 0.85, 1.0, 1)
random.seed(7)
bpy.context.preferences.edit.keyframe_new_interpolation_type = "LINEAR"

for ob in list(bpy.data.objects):
    bpy.data.objects.remove(ob, do_unlink=True)
for coll in (bpy.data.meshes, bpy.data.materials, bpy.data.curves, bpy.data.lights, bpy.data.cameras, bpy.data.worlds):
    for d in list(coll):
        coll.remove(d)
scn = bpy.context.scene
scn.frame_start, scn.frame_end = 1, LOOP
scn.render.fps = FPS
scn.render.resolution_x = int(arg("--w", SIZE)); scn.render.resolution_y = int(arg("--h", SIZE))
PLATE = "--plate" in argv
HERO = arg("--style", "") == "hero"   # 2026-12-18 칩 광고 같은 장면: 금속 뚜껑 칩 + 유리 회로 구조물 + 파란 안개  # 빛 알갱이 없는 바탕 그림 (앱이 빛을 직접 그림)
scn.render.engine = "CYCLES"
try:
    pr = bpy.context.preferences.addons["cycles"].preferences
    pr.compute_device_type = "METAL"; pr.get_devices()
    for d in pr.devices:
        d.use = True
    scn.cycles.device = "GPU"
except Exception as e:
    print("gpu:", e)
scn.cycles.samples = int(arg("--samples", "96"))
scn.cycles.use_denoising = True
scn.view_settings.view_transform = "AgX"

# ───────── 세상: 카메라엔 어둠, 반사엔 스튜디오
w = bpy.data.worlds.new("w"); scn.world = w; w.use_nodes = True
nt = w.node_tree; nt.nodes.clear()
env = nt.nodes.new("ShaderNodeTexEnvironment")
env.image = bpy.data.images.load(os.path.join(ASSETS, "studio_small_09_2k.hdr"), check_existing=True)
bh = nt.nodes.new("ShaderNodeBackground"); bh.inputs["Strength"].default_value = 0.5
bd = nt.nodes.new("ShaderNodeBackground"); bd.inputs["Color"].default_value = (0.002, 0.006, 0.01, 1)
lp = nt.nodes.new("ShaderNodeLightPath"); mx = nt.nodes.new("ShaderNodeMixShader"); wo = nt.nodes.new("ShaderNodeOutputWorld")
nt.links.new(env.outputs["Color"], bh.inputs["Color"]); nt.links.new(lp.outputs["Is Camera Ray"], mx.inputs[0])
nt.links.new(bh.outputs[0], mx.inputs[1]); nt.links.new(bd.outputs[0], mx.inputs[2]); nt.links.new(mx.outputs[0], wo.inputs["Surface"])

# ───────── 재질
def principled(name, color, metal=0.0, rough=0.5, coat=0.0):
    m = bpy.data.materials.new(name); m.use_nodes = True
    b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = color; b.inputs["Metallic"].default_value = metal
    b.inputs["Roughness"].default_value = rough; b.inputs["Coat Weight"].default_value = coat
    return m

def emit(name, color, strength):
    m = bpy.data.materials.new(name); m.use_nodes = True
    n = m.node_tree; n.nodes.clear()
    e = n.nodes.new("ShaderNodeEmission"); e.inputs["Color"].default_value = color; e.inputs["Strength"].default_value = strength
    o = n.nodes.new("ShaderNodeOutputMaterial"); n.links.new(e.outputs[0], o.inputs["Surface"])
    return m

def board_mat():
    """회로판: 짙은 청록 + 아주 옅은 격자 (판 무늬) + 코팅 광택."""
    m = principled("board", (0.006, 0.02, 0.028, 1), 0.0, 0.45, 0.6)
    n = m.node_tree; b = n.nodes["Principled BSDF"]
    tc = n.nodes.new("ShaderNodeTexCoord")
    br = n.nodes.new("ShaderNodeTexBrick"); br.inputs["Scale"].default_value = 1.6
    br.inputs["Mortar Size"].default_value = 0.004; br.inputs["Color1"].default_value = (0.006, 0.02, 0.028, 1)
    br.inputs["Color2"].default_value = (0.008, 0.024, 0.032, 1); br.inputs["Mortar"].default_value = (0.012, 0.04, 0.05, 1)
    br.inputs["Brick Width"].default_value = 0.5; br.inputs["Row Height"].default_value = 0.5; br.offset = 0.0
    n.links.new(tc.outputs["Object"], br.inputs["Vector"]); n.links.new(br.outputs["Color"], b.inputs["Base Color"])
    return m

def trace_mat():
    """회로선: 흐린 청록 바탕 + 칩에서 바깥으로 흐르는 빛 알갱이.
    U = 선을 따라 0→1. 머리 = fract(2t + 랜덤), 머리 뒤로 꼬리가 짧게 남음."""
    m = bpy.data.materials.new("trace"); m.use_nodes = True
    n = m.node_tree; n.nodes.clear()
    L = lambda a, b: n.links.new(a, b)
    def math_(op, a=None, b=None):
        x = n.nodes.new("ShaderNodeMath"); x.operation = op
        if a is not None:
            (L(a, x.inputs[0]) if not isinstance(a, (int, float)) else x.inputs[0].__setattr__("default_value", a))
        if b is not None:
            (L(b, x.inputs[1]) if not isinstance(b, (int, float)) else x.inputs[1].__setattr__("default_value", b))
        return x.outputs[0]
    tc = n.nodes.new("ShaderNodeTexCoord"); sep = n.nodes.new("ShaderNodeSeparateXYZ")
    L(tc.outputs["UV"], sep.inputs[0]); u = sep.outputs["X"]
    oi = n.nodes.new("ShaderNodeObjectInfo")
    tv = n.nodes.new("ShaderNodeValue"); tv.label = "time"
    tv.outputs[0].default_value = 0.0; tv.outputs[0].keyframe_insert("default_value", frame=1)
    tv.outputs[0].default_value = 1.0; tv.outputs[0].keyframe_insert("default_value", frame=LOOP + 1)
    # 선마다 속도 2바퀴 또는 3바퀴 (정수 → 반복 끊김 없음)
    spd = math_("ADD", math_("FLOOR", math_("MULTIPLY", oi.outputs["Random"], 2.0)), 2.0)
    head = math_("FRACT", math_("ADD", math_("MULTIPLY", tv.outputs[0], spd), math_("MULTIPLY", oi.outputs["Random"], 7.0)))
    d = math_("FRACT", math_("SUBTRACT", head, u))          # 머리에서 뒤로 잰 거리
    tail = math_("POWER", math_("MAXIMUM", math_("SUBTRACT", 1.0, math_("DIVIDE", d, 0.16)), 0.0), 2.0)
    # 2026-12-18 DECHIVE "선이 너무 단색": 칩 광고처럼 — 칩 곁은 하얗게 타는 청록 → 파랑 → 끝은 보라로 번짐,
    # 칩에 가까울수록 밝고, 관(tube) 가운데가 더 빛나 입체로 보인다
    ramp = n.nodes.new("ShaderNodeValToRGB"); cr = ramp.color_ramp; cr.interpolation = "EASE"
    cr.elements[0].position = 0.0; cr.elements[0].color = (0.75, 0.97, 1.0, 1)
    cr.elements[1].position = 1.0; cr.elements[1].color = (0.62, 0.22, 1.0, 1)
    if HERO:
        cr.elements[1].color = (0.08, 0.22, 1.0, 1)
    for pos, col in (((0.2, (0.2, 0.75, 1.0, 1)), (0.6, (0.1, 0.42, 1.0, 1))) if HERO else ((0.18, (0.12, 0.85, 1.0, 1)), (0.55, (0.16, 0.38, 1.0, 1)))):
        el = cr.elements.new(pos); el.color = col
    L(u, ramp.inputs["Fac"])
    near = math_("ADD", math_("MULTIPLY", math_("POWER", math_("SUBTRACT", 1.0, u), 2.0), 2.4), 0.45)
    lw = n.nodes.new("ShaderNodeLayerWeight"); lw.inputs["Blend"].default_value = 0.45
    core = math_("ADD", math_("SUBTRACT", 1.0, lw.outputs["Facing"]), 0.35)
    base = math_("MULTIPLY", near, core)
    strength = math_("ADD", math_("MULTIPLY", tail, 0.0 if PLATE else 30.0), base)
    e = n.nodes.new("ShaderNodeEmission"); L(ramp.outputs["Color"], e.inputs["Color"])
    L(strength, e.inputs["Strength"])
    # 바탕은 살짝 금속 동선처럼 (빛 없을 때 반사)
    b = n.nodes.new("ShaderNodeBsdfPrincipled"); b.inputs["Base Color"].default_value = (0.1, 0.2, 0.35, 1)
    b.inputs["Metallic"].default_value = 1.0; b.inputs["Roughness"].default_value = 0.3
    ad = n.nodes.new("ShaderNodeAddShader"); L(b.outputs[0], ad.inputs[0]); L(e.outputs[0], ad.inputs[1])
    o = n.nodes.new("ShaderNodeOutputMaterial"); L(ad.outputs[0], o.inputs["Surface"])
    return m

M_BOARD = board_mat()
M_BOARD.node_tree.nodes["Principled BSDF"].inputs["Coat Weight"].default_value = 0.25
M_TRACE = trace_mat()
M_CHIP = principled("chip", (0.012, 0.014, 0.018, 1), 0.2, 0.25, 1.0)
M_CHIP_TOP = principled("chip_top", (0.02, 0.025, 0.03, 1), 0.6, 0.38, 0.4)
M_PIN = principled("pin", (0.85, 0.88, 0.9, 1), 1.0, 0.18)
M_PAD = principled("pad", (0.75, 0.8, 0.82, 1), 1.0, 0.25)
M_PADGLOW = emit("pad_glow", CYAN, 4.0)
M_EDGE = emit("edge", CYAN, 6.0)
M_TEXT = emit("text", (0.75, 0.97, 1.0, 1), 9.0)

def put(ob, mat, bevel=0.0):
    if mat:
        ob.data.materials.append(mat)
    if bevel:
        bv = ob.modifiers.new("bv", "BEVEL"); bv.width = bevel; bv.segments = 3; bv.limit_method = "ANGLE"
    return ob

def box(loc, size, mat, bevel=0.0, rot=0.0):
    bpy.ops.mesh.primitive_cube_add(size=1, location=loc, rotation=(0, 0, rot))
    ob = bpy.context.object; ob.scale = size; bpy.ops.object.transform_apply(scale=True)
    return put(ob, mat, bevel)

def disc(loc, r, depth, mat, verts=48):
    bpy.ops.mesh.primitive_cylinder_add(vertices=verts, radius=r, depth=depth, location=loc)
    return put(bpy.context.object, mat)

# ───────── 판
FUTURE = arg("--style", "") in ("future", "hero")   # 2026-12-18 DECHIVE "배경을 미래 지향적으로"
HORIZON = "--horizon" in argv

def future_floor():
    """검은 유리 바닥 + 빛나는 격자 두 겹(잔·굵은) — 칩에서 멀어질수록 사그라듦."""
    m = principled("floor", (0.003, 0.005, 0.009, 1), 0.2, 0.32, 0.5)
    n = m.node_tree; b = n.nodes["Principled BSDF"]; L = n.links.new
    tc = n.nodes.new("ShaderNodeTexCoord")
    def grid(scale, mortar):
        br = n.nodes.new("ShaderNodeTexBrick"); br.offset = 0.0; br.squash_frequency = 1
        br.inputs["Scale"].default_value = scale; br.inputs["Mortar Size"].default_value = mortar
        br.inputs["Brick Width"].default_value = 0.5; br.inputs["Row Height"].default_value = 0.5
        br.inputs["Color1"].default_value = (0, 0, 0, 1); br.inputs["Color2"].default_value = (0, 0, 0, 1)
        br.inputs["Mortar"].default_value = (1, 1, 1, 1); br.inputs["Mortar Smooth"].default_value = 0.3
        L(tc.outputs["Object"], br.inputs["Vector"]); return br.outputs["Color"]
    fine, major = grid(0.9, 0.006), grid(0.225, 0.004)
    mx = n.nodes.new("ShaderNodeMix"); mx.data_type = "RGBA"; mx.blend_type = "ADD"; mx.inputs["Factor"].default_value = 1
    mul = n.nodes.new("ShaderNodeMix"); mul.data_type = "RGBA"; mul.blend_type = "MULTIPLY"; mul.inputs["Factor"].default_value = 1
    mul.inputs["B"].default_value = (0.3, 0.3, 0.3, 1)
    L(fine, mul.inputs["A"]); L(mul.outputs["Result"], mx.inputs["A"]); L(major, mx.inputs["B"])
    ln = n.nodes.new("ShaderNodeVectorMath"); ln.operation = "LENGTH"; L(tc.outputs["Object"], ln.inputs[0])
    fd = n.nodes.new("ShaderNodeMapRange"); fd.inputs["From Min"].default_value = 1.5; fd.inputs["From Max"].default_value = 11
    fd.inputs["To Min"].default_value = 1.0; fd.inputs["To Max"].default_value = 0.0; L(ln.outputs["Value"], fd.inputs["Value"])
    sep = n.nodes.new("ShaderNodeSeparateColor"); L(mx.outputs["Result"], sep.inputs[0])
    st = n.nodes.new("ShaderNodeMath"); st.operation = "MULTIPLY"; L(sep.outputs[0], st.inputs[0]); L(fd.outputs["Result"], st.inputs[1])
    st2 = n.nodes.new("ShaderNodeMath"); st2.operation = "MULTIPLY"; st2.inputs[1].default_value = 0.12 if HERO else 0.28; L(st.outputs[0], st2.inputs[0])
    b.inputs["Emission Color"].default_value = (0.08, 0.45, 0.9, 1); L(st2.outputs[0], b.inputs["Emission Strength"])
    return m

def tower_mat():
    """먼 데이터 탑: 어두운 몸체 + 층마다 창 불빛 (탑마다 켜진 정도가 다름) + 멀수록 안개에 잠김."""
    m = bpy.data.materials.new("tower"); m.use_nodes = True; n = m.node_tree; n.nodes.clear(); L = n.links.new
    tc = n.nodes.new("ShaderNodeTexCoord"); oi = n.nodes.new("ShaderNodeObjectInfo"); geo = n.nodes.new("ShaderNodeNewGeometry")
    sep = n.nodes.new("ShaderNodeSeparateXYZ"); L(tc.outputs["Object"], sep.inputs[0])
    def bands(src, scale, lo, hi):
        mm = n.nodes.new("ShaderNodeMath"); mm.operation = "MULTIPLY"; mm.inputs[1].default_value = scale; L(src, mm.inputs[0])
        fr = n.nodes.new("ShaderNodeMath"); fr.operation = "FRACT"; L(mm.outputs[0], fr.inputs[0])
        r = n.nodes.new("ShaderNodeMapRange"); r.interpolation_type = "STEPPED"; r.inputs["Steps"].default_value = 1
        r.inputs["From Min"].default_value = lo; r.inputs["From Max"].default_value = hi; L(fr.outputs[0], r.inputs["Value"])
        return r.outputs["Result"]
    rows = bands(sep.outputs["Z"], 7.0, 0.55, 0.9)
    cols = bands(sep.outputs["X"], 5.0, 0.3, 0.75)
    w = n.nodes.new("ShaderNodeMath"); w.operation = "MULTIPLY"; L(rows, w.inputs[0]); L(cols, w.inputs[1])
    nz = n.nodes.new("ShaderNodeTexWhiteNoise"); nz.noise_dimensions = "3D"
    fl = n.nodes.new("ShaderNodeVectorMath"); fl.operation = "SNAP"; fl.inputs[1].default_value = (0.2, 0.2, 0.143)
    L(tc.outputs["Object"], fl.inputs[0]); L(fl.outputs[0], nz.inputs["Vector"])
    on = n.nodes.new("ShaderNodeMath"); on.operation = "LESS_THAN"; L(nz.outputs["Value"], on.inputs[0]); L(oi.outputs["Random"], on.inputs[1])
    lit = n.nodes.new("ShaderNodeMath"); lit.operation = "MULTIPLY"; L(w.outputs[0], lit.inputs[0]); L(on.outputs[0], lit.inputs[1])
    k = n.nodes.new("ShaderNodeMath"); k.operation = "MULTIPLY"; k.inputs[1].default_value = 2.2; L(lit.outputs[0], k.inputs[0])
    win = n.nodes.new("ShaderNodeEmission"); win.inputs["Color"].default_value = (0.3, 0.8, 1.0, 1); L(k.outputs[0], win.inputs["Strength"])
    body = n.nodes.new("ShaderNodeBsdfPrincipled"); body.inputs["Base Color"].default_value = (0.004, 0.007, 0.012, 1)
    body.inputs["Metallic"].default_value = 0.7; body.inputs["Roughness"].default_value = 0.35
    ad = n.nodes.new("ShaderNodeAddShader"); L(body.outputs[0], ad.inputs[0]); L(win.outputs[0], ad.inputs[1])
    # 안개: 카메라에서 멀수록 어두운 청록 빛 속으로
    ln = n.nodes.new("ShaderNodeVectorMath"); ln.operation = "LENGTH"; L(geo.outputs["Position"], ln.inputs[0])
    fd = n.nodes.new("ShaderNodeMapRange"); fd.inputs["From Min"].default_value = 18; fd.inputs["From Max"].default_value = 48
    fd.inputs["To Min"].default_value = 0.25; fd.inputs["To Max"].default_value = 0.92; L(ln.outputs["Value"], fd.inputs["Value"])
    fog = n.nodes.new("ShaderNodeEmission"); fog.inputs["Color"].default_value = (0.02, 0.09, 0.14, 1); fog.inputs["Strength"].default_value = 1.0
    mx = n.nodes.new("ShaderNodeMixShader"); L(fd.outputs["Result"], mx.inputs[0]); L(ad.outputs[0], mx.inputs[1]); L(fog.outputs[0], mx.inputs[2])
    o = n.nodes.new("ShaderNodeOutputMaterial"); L(mx.outputs[0], o.inputs["Surface"])
    return m

bpy.ops.mesh.primitive_plane_add(size=80 if FUTURE else 60, location=(0, 0, 0))
put(bpy.context.object, future_floor() if FUTURE else M_BOARD)
if FUTURE:
    bd.inputs["Color"].default_value = (0.0006, 0.0018, 0.0045, 1); bh.inputs["Strength"].default_value = 0.12
    # 칩 둘레 바닥 고리 (HUD처럼)
    for R, w_ in ((2.9, 0.008), (3.2, 0.003), (4.6, 0.004)):
        bpy.ops.mesh.primitive_torus_add(major_radius=R, minor_radius=w_, major_segments=256, minor_segments=8, location=(0, 0, 0.003))
        put(bpy.context.object, emit("ring", (0.2, 0.8, 1.0, 1), 1.2))
if FUTURE and HORIZON:
    random.seed(11); TM = tower_mat()
    for i in range(140):
        x = random.uniform(-40, 40); y = random.uniform(20, 42); h = random.uniform(1.0, 9.0) * (1.4 if abs(x) < 10 else 1)
        w2 = random.uniform(0.6, 1.4)
        box((x, y, h / 2), (w2, w2 * random.uniform(.6, 1.4), h), TM)
    # 지평선 빛 (먼 하늘이 낮게 빛남)
    bpy.ops.mesh.primitive_plane_add(size=1, location=(0, 46, 6), rotation=(math.radians(90), 0, 0))
    sky = bpy.context.object; sky.scale = (160, 16, 1)
    sm = bpy.data.materials.new("sky"); sm.use_nodes = True; sn = sm.node_tree; sn.nodes.clear()
    tcs = sn.nodes.new("ShaderNodeTexCoord"); gr = sn.nodes.new("ShaderNodeValToRGB")
    sp = sn.nodes.new("ShaderNodeSeparateXYZ"); sn.links.new(tcs.outputs["Generated"], sp.inputs[0]); sn.links.new(sp.outputs["Y"], gr.inputs["Fac"])
    gr.color_ramp.elements[0].color = (0.05, 0.35, 0.55, 1); gr.color_ramp.elements[1].position = 0.5; gr.color_ramp.elements[1].color = (0, 0, 0, 1)
    es = sn.nodes.new("ShaderNodeEmission"); es.inputs["Strength"].default_value = 1.2; sn.links.new(gr.outputs["Color"], es.inputs["Color"])
    so = sn.nodes.new("ShaderNodeOutputMaterial"); sn.links.new(es.outputs[0], so.inputs["Surface"]); sky.data.materials.append(sm)

# ───────── 칩
H = 0.9  # 칩 반너비
def label(text, size, loc, mat, extrude=0.006, space=1.08):
    fc = bpy.data.curves.new("label", "FONT"); fc.body = text
    fc.align_x = "CENTER"; fc.align_y = "CENTER"; fc.size = size; fc.extrude = extrude
    for f in ("/System/Library/Fonts/Avenir Next.ttc", "/System/Library/Fonts/Supplemental/Arial Bold.ttf"):
        try:
            fc.font = bpy.data.fonts.load(f, check_existing=True); break
        except Exception as e:
            print("font:", e)
    fc.space_character = space
    ob = bpy.data.objects.new("label", fc); scn.collection.objects.link(ob); ob.location = loc
    ob.data.materials.append(mat); return ob

if HERO:
    # 기판(청록 PCB) 위에 브러시드 알루미늄 뚜껑, 뚜껑에 새긴 DECHIVE / EIDIS CORE
    M_SUB = principled("substrate", (0.015, 0.09, 0.1, 1), 0.2, 0.35, 0.6)
    M_IHS = principled("ihs", (0.78, 0.82, 0.9, 1), 0.35, 0.28, 0.0)
    try:
        b_ = M_IHS.node_tree.nodes["Principled BSDF"]; b_.inputs["Anisotropic"].default_value = 0.7
    except Exception as e:
        print("aniso:", e)
    M_ENG = principled("engrave", (0.08, 0.1, 0.14, 1), 0.6, 0.55, 0.0)
    box((0, 0, 0.05), (2.25, 2.25, 0.09), M_SUB, bevel=0.015)
    box((0, 0, 0.115), (1.9, 1.9, 0.04), M_IHS, bevel=0.01)          # 뚜껑 받침 턱
    box((0, 0, 0.225), (1.72, 1.72, 0.2), M_IHS, bevel=0.06)
    for i in range(14):   # 뚜껑 둘레 작은 부품
        side, k = divmod(i, 7) if False else (i % 4, i // 4)
    for sx, sy, rot in ((0, -1, 0), (0, 1, 0), (-1, 0, 1.5708), (1, 0, 1.5708)):
        for j in range(-2, 3):
            cx = sx * 1.0 + (j * 0.22 if sx == 0 else 0); cy = sy * 1.0 + (j * 0.22 if sy == 0 else 0)
            box((cx, cy, 0.095), (0.09, 0.045, 0.03), M_CHIP, bevel=0.005, rot=rot)
    label("DECHIVE", 0.34, (0, 0.08, 0.326), M_ENG, extrude=0.002, space=1.04)
    label("EIDIS  CORE", 0.12, (0, -0.24, 0.326), M_ENG, extrude=0.002, space=1.25)
    # 기판 둘레 빛 띠 (칩이 빛 위에 떠 있는 느낌)
    for s in (1, -1):
        box((0, s * 1.16, 0.004), (2.4, 0.03, 0.006), M_EDGE)
        box((s * 1.16, 0, 0.004), (0.03, 2.4, 0.006), M_EDGE)
else:
    box((0, 0, 0.11), (2 * H, 2 * H, 0.2), M_CHIP, bevel=0.03)
    box((0, 0, 0.215), (2 * H - 0.3, 2 * H - 0.3, 0.02), M_CHIP_TOP, bevel=0.008)
    for s in (1, -1):   # 칩 둘레 빛 테두리 (판 위)
        box((0, s * (H + 0.32), 0.004), (2 * H + 0.66, 0.025, 0.006), M_EDGE)
        box((s * (H + 0.32), 0, 0.004), (0.025, 2 * H + 0.66, 0.006), M_EDGE)
    label("DECHIVE", 0.36, (0, 0, 0.228), M_TEXT)

# ───────── 다리 + 회로선
PINS = 9
pitch = (2 * H - 0.36) / (PINS - 1)
traces = []
for side in range(4):
    rot = side * math.pi / 2
    c, s_ = math.cos(rot), math.sin(rot)
    R = lambda x, y: (x * c - y * s_, x * s_ + y * c)
    for i in range(PINS):
        p = -H + 0.18 + i * pitch
        # 다리
        px, py = R(H + 0.09, p)
        box((px, py, 0.05), (0.18, 0.05, 0.03) if side % 2 == 0 else (0.05, 0.18, 0.03), M_PIN, bevel=0.006)
        # 경로: 곧게 → 45° 바깥쪽으로 꺾임 → 곧게
        sign = 1 if p > 1e-6 else (-1 if p < -1e-6 else random.choice((1, -1)))
        # 바깥 다리일수록 먼저·더 크게 꺾음 → 선끼리 절대 안 겹침
        x0 = H + 0.2
        x1 = x0 + 0.25 + (H - abs(p)) * 0.7
        bend = 0.25 + abs(p) * 1.5
        x2 = x1 + bend
        y2 = p + sign * bend
        x3 = x2 + 0.8 + random.random() * 2.4
        pts = [(x0, p), (x1, p), (x2, y2), (x3, y2)]
        traces.append([R(*q) for q in pts])

def make_trace(pts, idx):
    cu = bpy.data.curves.new(f"tr{idx}", "CURVE"); cu.dimensions = "3D"
    cu.bevel_depth = 0.016 if idx % 3 == 0 else 0.012; cu.bevel_resolution = 3; cu.use_fill_caps = True
    sp = cu.splines.new("POLY"); sp.points.add(len(pts) - 1)
    for k, (x, y) in enumerate(pts):
        sp.points[k].co = (x, y, 0.012, 1)
    ob = bpy.data.objects.new(f"tr{idx}", cu); scn.collection.objects.link(ob)
    cu.materials.append(M_TRACE)
    # 끝 패드: 금속 고리 + 빛
    ex, ey = pts[-1]
    disc((ex, ey, 0.01), 0.06, 0.02, M_PAD)
    disc((ex, ey, 0.021), 0.032, 0.004, M_PADGLOW)

for k, t in enumerate(traces):
    make_trace(t, k)

# ───────── 잔 회로 (장식 층): 바깥 판에 가늘고 흐린 짧은 선 + 비아 점, 칩 곁엔 작은 부품들
if "--plain" not in argv:
    random.seed(5)
    def micro_mat():
        m = bpy.data.materials.new("micro"); m.use_nodes = True; n = m.node_tree; n.nodes.clear(); L = n.links.new
        tc = n.nodes.new("ShaderNodeTexCoord"); sp = n.nodes.new("ShaderNodeSeparateXYZ"); L(tc.outputs["UV"], sp.inputs[0])
        oi = n.nodes.new("ShaderNodeObjectInfo")
        ramp = n.nodes.new("ShaderNodeValToRGB"); cr = ramp.color_ramp
        cr.elements[0].color = (0.1, 0.7, 1.0, 1); cr.elements[1].color = (0.55, 0.25, 1.0, 1); L(oi.outputs["Random"], ramp.inputs["Fac"])
        e = n.nodes.new("ShaderNodeEmission"); e.inputs["Strength"].default_value = 0.7; L(ramp.outputs["Color"], e.inputs["Color"])
        o = n.nodes.new("ShaderNodeOutputMaterial"); L(e.outputs[0], o.inputs["Surface"]); return m
    MM = micro_mat(); MV = emit("via", (0.5, 0.85, 1.0, 1), 2.0)
    def free(x, y):   # 큰 회로선·칩에서 떨어진 곳만
        if abs(x) < 2.6 and abs(y) < 2.6: return False
        for t in traces:
            for (ax, ay), (bx, by) in zip(t, t[1:]):
                dx, dy = bx - ax, by - ay; L2 = dx * dx + dy * dy or 1
                k = max(0, min(1, ((x - ax) * dx + (y - ay) * dy) / L2))
                if (ax + k * dx - x) ** 2 + (ay + k * dy - y) ** 2 < 0.12 ** 2: return False
        return True
    # 실제 기판처럼: 3~6가닥이 나란히 가다 45°로 함께 꺾이는 '버스' 묶음
    def line(pts, idx):
        cu = bpy.data.curves.new(f"mc{idx}", "CURVE"); cu.dimensions = "3D"; cu.bevel_depth = 0.0045; cu.bevel_resolution = 1
        spl = cu.splines.new("POLY"); spl.points.add(len(pts) - 1)
        for k2, (px, py) in enumerate(pts): spl.points[k2].co = (px, py, 0.006, 1)
        ob = bpy.data.objects.new(f"mc{idx}", cu); scn.collection.objects.link(ob); cu.materials.append(MM)
        disc((pts[-1][0], pts[-1][1], 0.008), 0.016, 0.006, MV, verts=12)
    made, idx = 0, 0
    for _ in range(1500):
        if made >= 46: break
        x, y = random.uniform(-9, 9), random.uniform(-5.5, 7.5)
        d0 = random.choice((0, 90, 180, 270)); turn = random.choice((45, -45))
        n_ = random.randint(3, 6); gap = 0.07
        L1, J, L2 = random.uniform(0.4, 1.3), random.uniform(0.2, 0.5), random.uniform(0.3, 1.1)
        c0, s0 = math.cos(math.radians(d0)), math.sin(math.radians(d0))
        c1, s1 = math.cos(math.radians(d0 + turn)), math.sin(math.radians(d0 + turn))
        bundle = []
        for k3 in range(n_):
            ox, oy = -s0 * gap * k3, c0 * gap * k3
            p0 = (x + ox, y + oy); p1 = (p0[0] + c0 * L1, p0[1] + s0 * L1)
            p2 = (p1[0] + c1 * J, p1[1] + s1 * J); p3 = (p2[0] + c0 * L2, p2[1] + s0 * L2)
            bundle.append([p0, p1, p2, p3])
        if not all(free(px, py) for ln_ in bundle for q in zip(ln_, ln_[1:]) for px, py in (q[0], ((q[0][0] + q[1][0]) / 2, (q[0][1] + q[1][1]) / 2), q[1])):
            continue
        for ln_ in bundle: line(ln_, idx); idx += 1
        made += 1
    # 칩 곁 작은 부품 (커패시터 모양: 검은 몸 + 금속 양끝)
    for i in range(20):
        a = 2 * math.pi * i / 20 + 0.16; r = random.uniform(1.55, 1.85) if False else 2.35
        cx, cy = r * math.cos(a), r * math.sin(a)
        if not free(cx, cy) and False: continue
        box((cx, cy, 0.03), (0.16, 0.08, 0.05), M_CHIP, bevel=0.01, rot=a)
        for sgn in (1, -1):
            box((cx + sgn * 0.09 * math.cos(a), cy + sgn * 0.09 * math.sin(a), 0.03), (0.035, 0.085, 0.055), M_PIN, bevel=0.005, rot=a)

# ───────── 광고 장면: 유리 회로 구조물 + 파란 안개 + 뒤에서 오는 빛
def near_trace(x, y, m):
    for t in traces:
        for (ax, ay), (bx, by) in zip(t, t[1:]):
            dx, dy = bx - ax, by - ay; L2 = dx * dx + dy * dy or 1
            k = max(0, min(1, ((x - ax) * dx + (y - ay) * dy) / L2))
            if (ax + k * dx - x) ** 2 + (ay + k * dy - y) ** 2 < m * m: return True
    return False
if HERO:
    random.seed(21)
    G = bpy.data.materials.new("glass"); G.use_nodes = True; gb = G.node_tree.nodes["Principled BSDF"]
    gb.inputs["Base Color"].default_value = (0.3, 0.55, 1.0, 1); gb.inputs["Transmission Weight"].default_value = 1.0
    gb.inputs["Roughness"].default_value = 0.18; gb.inputs["IOR"].default_value = 1.25
    GE = emit("glass_edge", (0.15, 0.5, 1.0, 1), 2.2); GT = emit("glass_top", (0.15, 0.5, 1.0, 1), 1.5)
    placed = 0
    for _ in range(3000):
        if placed >= 70: break
        x, y = random.uniform(-10, 10), random.uniform(-4, 14)
        if abs(x) < 2.4 and abs(y) < 2.4: continue
        w2, d2 = random.uniform(0.4, 1.5), random.uniform(0.4, 1.5)
        dist = math.hypot(x, y); h = random.uniform(0.08, 0.5) + max(0, dist - 4) * random.uniform(0.05, 0.25)
        if any(near_trace(x + ox, y + oy, 0.22) for ox in (-w2 / 2, 0, w2 / 2) for oy in (-d2 / 2, 0, d2 / 2)): continue
        ob = box((x, y, h / 2), (w2, d2, h), G)
        bpy.ops.mesh.primitive_cube_add(size=1, location=(x, y, h / 2)); wf = bpy.context.object; wf.scale = (w2, d2, h)
        bpy.ops.object.transform_apply(scale=True)
        mo = wf.modifiers.new("wf", "WIREFRAME"); mo.thickness = 0.012; wf.data.materials.append(GE)
        if random.random() < 0.5:   # 윗면에 빛 회로 한 줄
            box((x, y, h + 0.002), (w2 * 0.8, 0.012, 0.004), GT)
        placed += 1
    # 파란 안개 (빛줄기가 보이게)
    bpy.ops.mesh.primitive_cube_add(size=1, location=(0, 4, 3)); fogb = bpy.context.object; fogb.scale = (40, 40, 6.2)
    fm = bpy.data.materials.new("fog"); fm.use_nodes = True; fn = fm.node_tree; fn.nodes.clear()
    pv = fn.nodes.new("ShaderNodeVolumePrincipled"); pv.inputs["Density"].default_value = float(arg("--fog", "0.003"))
    pv.inputs["Color"].default_value = (0.35, 0.6, 1.0, 1); pv.inputs["Anisotropy"].default_value = 0.35
    fo = fn.nodes.new("ShaderNodeOutputMaterial"); fn.links.new(pv.outputs[0], fo.inputs["Volume"]); fogb.data.materials.append(fm)
    # 뒤에서 오는 큰 파란 빛 + 칩 둘레 빛 + 뚜껑 반짝임
    def light(name, kind, energy, color, loc, size=1.0, rot=None, glossy=True):
        ld_ = bpy.data.lights.new(name, kind); ld_.energy = energy; ld_.color = color
        if kind == "AREA": ld_.size = size
        else: ld_.shadow_soft_size = size
        ob_ = bpy.data.objects.new(name, ld_); scn.collection.objects.link(ob_); ob_.location = loc
        if rot: ob_.rotation_euler = rot
        ob_.visible_glossy = glossy; return ob_
    light("back", "AREA", 550, (0.15, 0.45, 1.0), (0, 8, 1.6), 3.0, (math.radians(-70), 0, 0), glossy=False)
    for cx, cy in ((1.3, 1.3), (-1.3, 1.3), (1.3, -1.3), (-1.3, -1.3)):
        light("rim", "POINT", 60, (0.3, 0.7, 1.0), (cx, cy, 0.25), 0.2, glossy=False)
    light("rimL", "AREA", 70, (0.55, 0.8, 1.0), (-2.6, 2.2, 0.9), 1.2, (math.radians(-75), math.radians(-40), 0))
    light("rimR", "AREA", 70, (0.55, 0.8, 1.0), (2.6, 2.2, 0.9), 1.2, (math.radians(-75), math.radians(40), 0))
    light("spec", "AREA", 150, (0.85, 0.93, 1.0), (-2.5, -1.5, 4.5), 2.5, (math.radians(35), math.radians(-30), 0))

# 칩 아래 빛 (판과 다리를 실제로 비춤)
ld = bpy.data.lights.new("glow", "AREA"); ld.energy = 60; ld.color = CYAN[:3]; ld.size = 2.2
li = bpy.data.objects.new("glow", ld); scn.collection.objects.link(li); li.location = (0, 0, 0.6)
li.rotation_euler = (math.pi, 0, 0)
ld2 = bpy.data.lights.new("key", "AREA"); ld2.energy = 30; ld2.size = 4
li2 = bpy.data.objects.new("key", ld2); scn.collection.objects.link(li2); li2.location = (-3, -3, 5); li2.visible_glossy = False
tk = li2.constraints.new("TRACK_TO"); tgt0 = bpy.data.objects.new("o", None); scn.collection.objects.link(tgt0); tgt0.location = tuple(float(v) for v in arg("--look", "0,0,0").split(","))
tk.target = tgt0; tk.track_axis = "TRACK_NEGATIVE_Z"; tk.up_axis = "UP_Y"

# ───────── 카메라
cd = bpy.data.cameras.new("cam"); cd.lens = float(arg("--lens", "42"))
cam = bpy.data.objects.new("cam", cd); scn.collection.objects.link(cam)
cam.location = tuple(float(v) for v in arg("--cam", "0,-5.2,6.8").split(","))
tr = cam.constraints.new("TRACK_TO"); tr.target = tgt0; tr.track_axis = "TRACK_NEGATIVE_Z"; tr.up_axis = "UP_Y"
scn.camera = cam
cd.dof.use_dof = True; cd.dof.focus_object = tgt0; cd.dof.aperture_fstop = float(arg("--fstop", "2.8"))

# ───────── 블룸
scn.render.use_compositing = True
ng = bpy.data.node_groups.new("glow", "CompositorNodeTree"); scn.compositing_node_group = ng
rl = ng.nodes.new("CompositorNodeRLayers"); gl = ng.nodes.new("CompositorNodeGlare")
gl.inputs["Type"].default_value = "Bloom"
try:
    gl.inputs["Threshold"].default_value = 1.2; gl.inputs["Strength"].default_value = 0.5; gl.inputs["Size"].default_value = 0.8
except Exception as e:
    print("glare opts:", e)
outn = ng.nodes.new("NodeGroupOutput"); ng.interface.new_socket("Image", in_out="OUTPUT", socket_type="NodeSocketColor")
ng.links.new(rl.outputs["Image"], gl.inputs["Image"]); ng.links.new(gl.outputs["Image"], outn.inputs[0])

if arg("--paths"):
    # 회로선·패드·칩을 화면 좌표(0~1, 위가 0)로 내보냄 → 앱이 그 위에 빛을 그림
    import json
    from bpy_extras.object_utils import world_to_camera_view
    from mathutils import Vector
    bpy.context.view_layer.update()
    def sc(x, y, z=0.012):
        v = world_to_camera_view(scn, cam, Vector((x, y, z)))
        return [round(v.x, 5), round(1 - v.y, 5)]
    data = {"w": scn.render.resolution_x, "h": scn.render.resolution_y,
            "chip": [sc(x, y, 0.21) for x, y in ((-H, -H), (H, -H), (H, H), (-H, H))],
            "center": sc(0, 0, 0.22),
            "traces": [{"pts": [sc(x, y) for x, y in t], "end": list(t[-1]),
                        "ang": round(math.degrees(math.atan2(t[-1][1], t[-1][0])), 2)} for t in traces]}
    with open(arg("--paths"), "w") as f:
        json.dump(data, f)
    print("PATHS", arg("--paths"))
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
