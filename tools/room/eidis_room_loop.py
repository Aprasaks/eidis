"""
EIDIS 방 — 한 장의 그림을 끊김 없이 반복되는 살아 있는 영상으로 (2026-12-02).
구름이 흐르고, 강물이 반짝이고, 도시 불빛이 깜빡이고, 찻잔 김이 오르고, 잎이 흔들리고,
궤도 별(EIDIS 신호)이 숨 쉬며 궤도를 따라 빛이 돈다. 모든 움직임은 루프 길이의 정수배 주기라 끝과 처음이 이어진다.

  ~/.jarvis-lab/venv-anim/bin/python eidis_room_loop.py SRC.png OUT.mp4 [--frames 360] [--fps 30]
        [--cup 398,640] [--star 1127,234] [--preview 0,90,180] [--debug-masks masks.png]
"""
import argparse, math, subprocess
import numpy as np
from PIL import Image
from scipy import ndimage as ndi

ap = argparse.ArgumentParser()
ap.add_argument("src"); ap.add_argument("out")
ap.add_argument("--frames", type=int, default=360)
ap.add_argument("--fps", type=int, default=30)
ap.add_argument("--cup", default="398,640")
ap.add_argument("--star", default="1127,234")
ap.add_argument("--night", action="store_true", help="밤: 도시 불빛 더 강하게, 구름 더 느리게")
ap.add_argument("--preview", default="")
ap.add_argument("--debug-masks", default="")
a = ap.parse_args()

img = np.asarray(Image.open(a.src).convert("RGB"), np.float32) / 255.0
H, W = img.shape[0] // 2 * 2, img.shape[1] // 2 * 2
img = np.ascontiguousarray(img[:H, :W])
sx, sy = W / 1672.0, H / 941.0          # 좌표는 1672x941 기준으로 적었다
def P(x, y): return x * sx, y * sy
yy, xx = np.mgrid[0:H, 0:W].astype(np.float32)
lum = img @ np.array([0.299, 0.587, 0.114], np.float32)
hp = lum - ndi.gaussian_filter(lum, 4)
img_blur = np.stack([ndi.gaussian_filter(img[..., c], 3) for c in range(3)], -1)
hp_rgb = np.clip(img - img_blur, 0, None)
TAU = 2 * math.pi

def soft_rect(x0, y0, x1, y1, f=8.0):
    x0, y0 = P(x0, y0); x1, y1 = P(x1, y1)
    return (np.clip((xx - x0) / f, 0, 1) * np.clip((x1 - xx) / f, 0, 1) *
            np.clip((yy - y0) / f, 0, 1) * np.clip((y1 - yy) / f, 0, 1)).astype(np.float32)

def bbox(m, pad=12):
    ys, xs = np.nonzero(m > 0.001)
    if len(ys) == 0: return None
    return (max(0, ys.min() - pad), min(H, ys.max() + pad + 1), max(0, xs.min() - pad), min(W, xs.max() + pad + 1))

def warp(region, dy, dx):
    """region(h,w,c)을 (dy,dx)만큼 당겨 온 값 (선형 보간)."""
    h, w = region.shape[:2]
    gy, gx = np.mgrid[0:h, 0:w].astype(np.float32)
    cy, cx = gy - dy, gx - dx
    out = np.empty_like(region)
    for c in range(region.shape[2]):
        out[..., c] = ndi.map_coordinates(region[..., c], [cy, cx], order=1, mode="nearest")
    return out

# ---------- 하늘 (구름 흐름) ----------
sky = soft_rect(690, 150, 1508, 440, 30) + soft_rect(1532, 140, 1672, 370, 20)
arch = 120 + 55 * ((xx / sx - 1100) / 420) ** 2          # 창 위쪽 아치 아래로만
sky *= np.clip((yy / sy - arch) / 14, 0, 1)
sky *= 1 - soft_rect(1345, 360, 1400, 470, 6)           # 첨탑
static = ndi.binary_dilation((hp > 0.035) | (lum > 0.9), iterations=3).astype(np.float32)
static = ndi.gaussian_filter(static, 2)
sky_w = np.clip(sky, 0, 1) * (1 - np.clip(static * 1.4, 0, 1))
SKY = bbox(sky_w)

# ---------- 강물 ----------
water = soft_rect(880, 552, 1275, 612, 8) * np.clip((lum - 0.35) * 3, 0, 1)
WAT = bbox(water)

# ---------- 도시 불빛 ----------
city = np.maximum(soft_rect(720, 505, 1520, 528, 4), soft_rect(720, 528, 1160, 615, 6))
lights = (hp > (0.045 if a.night else 0.06)) & (lum > 0.45) & (city > 0.5)
lab, n = ndi.label(lights)
sizes = ndi.sum(np.ones_like(lab), lab, index=np.arange(n + 1))
lights &= (sizes[lab] <= 30) & (lab > 0)
lab, n = ndi.label(lights)
rng = np.random.default_rng(7)
phase = rng.uniform(0, TAU, n + 1).astype(np.float32)
freq = rng.integers(1, 4, n + 1).astype(np.float32)
active = (rng.random(n + 1) < (0.55 if a.night else 0.35)).astype(np.float32); active[0] = 0
lab_d = ndi.grey_dilation(lab, size=3)
CIT = bbox(city)

# ---------- 궤도 별 + 궤도 빛 ----------
stx, sty = P(*map(float, a.star.split(",")))
ob = soft_rect(785, 185, 1390, 405, 2) > 0.5
rstar = np.hypot(xx - stx, yy - sty)
line = ob & (hp > 0.03) & (rstar > 22) & (sky > 0.05)
ll, ln = ndi.label(ndi.binary_dilation(line, iterations=2))
lsz = ndi.sum(np.ones_like(ll), ll, index=np.arange(ln + 1)); lsz[0] = 0
main = (ll == int(np.argmax(lsz))) & line                   # 가장 긴 조각 = 궤도 선
# 궤도 선에 타원을 맞춘다: A x² + B xy + C y² + D x + E y = 1
fy, fx = np.nonzero(main)
mx, my = fx.mean(), fy.mean()
X, Y = fx - mx, fy - my
M = np.stack([X * X, X * Y, Y * Y, X, Y], 1)
A_, B_, C_, D_, E_ = np.linalg.lstsq(M, np.ones(len(X)), rcond=None)[0]
c0 = np.linalg.solve([[2 * A_, B_], [B_, 2 * C_]], [-D_, -E_])
ocx, ocy = c0[0] + mx, c0[1] + my
rot = 0.5 * math.atan2(B_, A_ - C_)
def ell(px, py):
    u, v = px - ocx, py - ocy
    cr, sr = math.cos(rot), math.sin(rot)
    return u * cr + v * sr, -u * sr + v * cr
U, V = ell(fx.astype(np.float64), fy.astype(np.float64))
ea = np.percentile(np.abs(U), 99.5); eb = max(4.0, np.percentile(np.abs(V), 99.5))
Uf, Vf = ell(xx, yy)
rho = np.sqrt((Uf / ea) ** 2 + (Vf / eb) ** 2)
on_ell = np.abs(rho - 1) * min(ea, eb) < 7                  # 타원에서 7px 안
line &= on_ell
cl, cn = ndi.label(ndi.binary_dilation(line, iterations=1))
csz = ndi.sum(np.ones_like(cl), cl, index=np.arange(cn + 1)); csz[0] = 0
line &= csz[cl] > 60                                        # 선 근처의 외딴 별 하나하나는 뺀다
ang = np.arctan2(Vf / eb, Uf / ea).astype(np.float32)
k = ea / eb
line_glow = ndi.gaussian_filter(ndi.binary_dilation(line, iterations=1).astype(np.float32), 1.6)
su, sv = ell(stx, sty)
star_ang = math.atan2(sv / eb, su / ea)

# ---------- 찻잔 김 ----------
cx_, cy_ = P(*map(float, a.cup.split(",")))

# ---------- 잎 ----------
g, r, b = img[..., 1], img[..., 0], img[..., 2]
tex = np.sqrt(np.clip(ndi.uniform_filter(lum ** 2, 7) - ndi.uniform_filter(lum, 7) ** 2, 0, None))
leaf = (tex > 0.03) & (lum > 0.04) & (lum < 0.8) & (b < g * 0.5) & (r < g * 1.6)   # 노을빛에서도 잎은 파랑이 거의 없다
regions = [(soft_rect(0, 0, 790, 140, 20) + soft_rect(160, 0, 560, 560, 20) * 0 + soft_rect(0, 0, 790, 560, 20), 2.4, True), (soft_rect(600, 420, 800, 615, 8), 1.6, False),
           (soft_rect(1530, 380, 1672, 540, 8), 1.8, False), (soft_rect(1170, 775, 1672, 941, 12), 4.0, False)]
leaf_amp = np.zeros((H, W), np.float32)
for m, amp, hang in regions:
    leaf_amp = np.maximum(leaf_amp, m * amp * (np.clip(yy / (420 * sy), 0.15, 1) if hang else 1))
leaf_f = ndi.gaussian_filter(leaf.astype(np.float32), 1.0) * (leaf_amp > 0)
LEF = bbox(leaf_f * leaf_amp)

# ---------- 구체 조명 ----------
lamps = np.zeros((H, W), np.float32)
for (x, y, rr) in [(368, 446, 40), (1612, 688, 56)]:
    X, Y = P(x, y)
    lamps += np.clip(1 - np.hypot(xx - X, yy - Y) / (rr * sx), 0, 1)
lamps = np.clip(lamps, 0, 1) * np.clip((lum - 0.4) * 2, 0, 1)

if a.debug_masks:
    dbg = img.copy()
    dbg[..., 2] = np.clip(dbg[..., 2] + sky_w * 0.6, 0, 1)
    dbg[..., 0] = np.clip(dbg[..., 0] + water * 0.6 + line_glow, 0, 1)
    dbg[..., 1] = np.clip(dbg[..., 1] + leaf_f * (leaf_amp > 0) * 0.6, 0, 1)
    dbg[lights] = (1, 0, 1)
    Image.fromarray((dbg * 255).astype(np.uint8)).save(a.debug_masks)
    print("lights", n, "orbit center", ocx, ocy, "k", k)

def screen(base, add):
    return 1 - (1 - base) * (1 - np.clip(add, 0, 1))

def frame(i):
    t = i / a.frames
    out = img.copy()
    # 구름: 두 겹의 흐름을 엇갈려 섞으면 끊김 없이 계속 흐른다
    if SKY:
        y0, y1, x0, x1 = SKY
        reg = img[y0:y1, x0:x1]
        C, D = 2, (14.0 if a.night else 22.0) * sx
        p1 = (t * C) % 1.0; p2 = (p1 + 0.5) % 1.0
        w1 = 1 - abs(2 * p1 - 1)
        s = w1 * warp(reg, 0, D * (p1 - 0.5)) + (1 - w1) * warp(reg, 0, D * (p2 - 0.5))
        w = sky_w[y0:y1, x0:x1, None]
        out[y0:y1, x0:x1] = reg * (1 - w) + s * w
    # 강물 일렁임
    if WAT:
        y0, y1, x0, x1 = WAT
        gy, gx = yy[y0:y1, x0:x1], xx[y0:y1, x0:x1]
        dx = 1.1 * np.sin(TAU * (gy / 6.0 + 4 * t) + gx / 37.0)
        dy = 0.5 * np.sin(TAU * (gx / 53.0 - 3 * t))
        reg = out[y0:y1, x0:x1]
        s = warp(reg, dy, dx)
        w = water[y0:y1, x0:x1, None]
        sh = 1 + 0.05 * np.sin(TAU * (gx / 31.0 - 5 * t))[..., None]
        out[y0:y1, x0:x1] = reg * (1 - w) + np.clip(s * sh, 0, 1) * w
    # 도시 불빛 깜빡임
    if CIT and n:
        y0, y1, x0, x1 = CIT
        L = lab_d[y0:y1, x0:x1]
        gain = active[L] * (0.5 * np.sin(TAU * freq[L] * t + phase[L]))
        out[y0:y1, x0:x1] = np.clip(out[y0:y1, x0:x1] + hp_rgb[y0:y1, x0:x1] * gain[..., None] * 2.2, 0, 1)
    # 잎 흔들림
    if LEF:
        y0, y1, x0, x1 = LEF
        gy, gx = yy[y0:y1, x0:x1], xx[y0:y1, x0:x1]
        amp = leaf_amp[y0:y1, x0:x1]
        dx = amp * np.sin(TAU * 2 * t + gx / 150.0 + gy / 260.0)
        dy = 0.25 * amp * np.sin(TAU * 3 * t + gx / 90.0)
        reg = out[y0:y1, x0:x1]
        s = warp(np.concatenate([reg, leaf_f[y0:y1, x0:x1, None]], -1), dy, dx)
        w = np.clip(s[..., 3:4] * 1.2, 0, 1)
        out[y0:y1, x0:x1] = reg * (1 - w) + s[..., :3] * w
    # 구체 조명 숨쉬기
    out *= (1 + 0.07 * math.sin(TAU * t) * lamps)[..., None]
    # 궤도 빛: 별에서 출발해 궤도를 한 바퀴 돈다
    th = star_ang + TAU * t
    dang = np.angle(np.exp(1j * (ang - th))).astype(np.float32)
    spark = np.exp(-(dang / 0.22) ** 2) * line_glow * 1.3
    trail = np.exp(-(np.clip(dang, 0, None) / 0.9) ** 2) * line_glow * 0.35
    warm = np.array([1.0, 0.9, 0.75], np.float32)
    out = screen(out, (spark + trail)[..., None] * warm)
    # 별의 숨
    pulse = 0.5 + 0.5 * math.sin(TAU * 2 * t)
    dxs, dys = xx - stx, yy - sty
    glow = np.exp(-(dxs ** 2 + dys ** 2) / (2 * (7 * sx) ** 2)) * (0.35 + 0.45 * pulse)
    flare = (np.exp(-np.abs(dxs) / (34 * sx)) * np.exp(-dys ** 2 / 2.0) + 0.6 * np.exp(-np.abs(dys) / (18 * sx)) * np.exp(-dxs ** 2 / 2.0)) * (0.15 + 0.35 * pulse)
    halo = np.exp(-(dxs ** 2 + dys ** 2) / (2 * (28 * sx) ** 2)) * 0.12 * pulse
    out = screen(out, (glow + flare + halo)[..., None] * np.array([1.0, 0.95, 0.85], np.float32))
    # 찻잔 김
    ny = np.clip((cy_ - yy) / (95 * sy), 0, 1)
    env = np.sqrt(ny) * (1 - ny) ** 1.6 * (yy < cy_)
    steam = np.zeros((H, W), np.float32)
    for ph, off in ((0.0, -4.0), (0.37, 5.0)):
        x0s = cx_ + off * sx + (5 + 10 * ny) * sx * np.sin(TAU * (yy / (38 * sy) + 3 * t + ph))
        wd = (2.5 + 7 * ny) * sx
        steam += np.exp(-((xx - x0s) / wd) ** 2) * (0.55 + 0.45 * np.sin(TAU * (yy / (22 * sy) + 4 * t + ph)))
    out = screen(out, (steam * env * 0.16)[..., None])
    return np.clip(out, 0, 1)

if a.preview:
    for i in map(int, a.preview.split(",")):
        Image.fromarray((frame(i) * 255 + 0.5).astype(np.uint8)).save(a.out.replace(".mp4", f"_f{i:03d}.png"))
    raise SystemExit

ff = subprocess.Popen(["ffmpeg", "-loglevel", "error", "-y", "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", f"{W}x{H}",
                       "-r", str(a.fps), "-i", "-", "-c:v", "libx264", "-preset", "slow", "-crf", "17",
                       "-pix_fmt", "yuv420p", "-movflags", "+faststart", a.out], stdin=subprocess.PIPE)
for i in range(a.frames):
    ff.stdin.write((frame(i) * 255 + 0.5).astype(np.uint8).tobytes())
    if i % 60 == 0: print("frame", i, flush=True)
ff.stdin.close(); ff.wait()
print("WROTE", a.out)
