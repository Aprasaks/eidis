"""
EIDIS 방 — 실제 하루 (2026-12-02). 서울의 실제 해·달 위치(suncalc 방식 계산)로
창밖의 해가 움직이고, 시간대 그림(낮·노을·밤)이 해의 높이에 맞춰 서서히 섞인다. 달은 그날의 모양으로 뜬다.

  ~/.jarvis-lab/venv-anim/bin/python eidis_room_day.py ROOMDIR OUT.mp4 [--date 2026-12-02] [--seconds 30] [--fps 30]
        [--stills 8,12,16.5,17.2,17.7,22]   (시각별 정지 그림만)
"""
import argparse, math, subprocess, datetime as dt
import numpy as np
from PIL import Image, ImageDraw, ImageFont
from scipy import ndimage as ndi

ap = argparse.ArgumentParser()
ap.add_argument("roomdir"); ap.add_argument("out")
ap.add_argument("--date", default="2026-12-02")
ap.add_argument("--seconds", type=float, default=30)
ap.add_argument("--fps", type=int, default=30)
ap.add_argument("--stills", default="")
ap.add_argument("--lat", type=float, default=37.5665)
ap.add_argument("--lng", type=float, default=126.978)
a = ap.parse_args()

# ---------- 천문 계산 (suncalc 방식) ----------
R = math.pi / 180; E = R * 23.4397
def days(t):  # t: UTC datetime
    return t.timestamp() / 86400 - 0.5 + 2440588 - 2451545
def ra_(l, b): return math.atan2(math.sin(l) * math.cos(E) - math.tan(b) * math.sin(E), math.cos(l))
def dec_(l, b): return math.asin(math.sin(b) * math.cos(E) + math.cos(b) * math.sin(E) * math.sin(l))
def sidereal(d, lw): return R * (280.16 + 360.9856235 * d) - lw
def sun_coords(d):
    M = R * (357.5291 + 0.98560028 * d)
    C = R * (1.9148 * math.sin(M) + 0.02 * math.sin(2 * M) + 0.0003 * math.sin(3 * M))
    L = M + C + R * 102.9372 + math.pi
    return dec_(L, 0), ra_(L, 0)
def moon_coords(d):
    L = R * (218.316 + 13.176396 * d); M = R * (134.963 + 13.064993 * d); F = R * (93.272 + 13.229350 * d)
    l = L + R * 6.289 * math.sin(M); b = R * 5.128 * math.sin(F)
    return dec_(l, b), ra_(l, b), 385001 - 20905 * math.cos(M)
def altaz(H, phi, dec):
    az = math.atan2(math.sin(H), math.cos(H) * math.sin(phi) - math.tan(dec) * math.cos(phi))
    alt = math.asin(math.sin(phi) * math.sin(dec) + math.cos(phi) * math.cos(dec) * math.cos(H))
    return alt / R, (az / R + 180) % 360          # 나침반 방위(북 0, 동 90, 남 180, 서 270)
def sun_pos(t):
    d = days(t); dec, ra = sun_coords(d)
    return altaz(sidereal(d, R * -a.lng) - ra, R * a.lat, dec)
def moon_pos(t):
    d = days(t); dec, ra, _ = moon_coords(d)
    return altaz(sidereal(d, R * -a.lng) - ra, R * a.lat, dec)
def moon_phase(t):
    d = days(t); sd, sr = sun_coords(d); md, mr, dist = moon_coords(d)
    phi = math.acos(math.sin(sd) * math.sin(md) + math.cos(sd) * math.cos(md) * math.cos(sr - mr))
    inc = math.atan2(149598000 * math.sin(phi), dist - 149598000 * math.cos(phi))
    ang = math.atan2(math.cos(sd) * math.sin(sr - mr), math.sin(sd) * math.cos(md) - math.cos(sd) * math.sin(md) * math.cos(sr - mr))
    return (1 + math.cos(inc)) / 2, 0.5 + 0.5 * inc * (-1 if ang < 0 else 1) / math.pi   # 밝은 비율, 위상

# ---------- 그림 ----------
def load(n):
    im = np.asarray(Image.open(f"{a.roomdir}/{n}.png").convert("RGB"), np.float32) / 255
    return im[:940, :1672]
DAY, TWI, NIGHT = load("day"), load("sunset"), load("night")
H, W = DAY.shape[:2]
yy, xx = np.mgrid[0:H, 0:W].astype(np.float32)
def lum(im): return im @ np.array([0.299, 0.587, 0.114], np.float32)

def soft_rect(x0, y0, x1, y1, f=8.0):
    return (np.clip((xx - x0) / f, 0, 1) * np.clip((x1 - xx) / f, 0, 1) * np.clip((yy - y0) / f, 0, 1) * np.clip((y1 - yy) / f, 0, 1))
window = np.maximum(soft_rect(686, 110, 1512, 520, 4), soft_rect(1530, 125, 1672, 520, 4))
arch = 118 + 55 * ((xx - 1100) / 420) ** 2
window *= np.clip((yy - arch) / 6, 0, 1)

def remove_sun(im, r):
    """그림에 그려진 해를 지운다 (주변 하늘로 메움)."""
    L = lum(im) * (window > 0.9)
    y0, x0 = np.unravel_index(np.argmax(ndi.gaussian_filter(L, 6)), L.shape)
    m = (np.hypot(xx - x0, yy - y0) < r).astype(np.float32)
    m = ndi.gaussian_filter(m, r * 0.25)
    keep = 1 - np.clip(m * 1.5, 0, 1)
    out = im.copy()
    for c in range(3):
        num = ndi.gaussian_filter(im[..., c] * keep, r * 0.9); den = ndi.gaussian_filter(keep, r * 0.9) + 1e-4
        out[..., c] = im[..., c] * (1 - m) + (num / den) * m
    print("sun removed at", x0, y0)
    return out
DAY = remove_sun(DAY, 62)
TWI = remove_sun(TWI, 20)

# 하늘이 보이는 곳 (해·달이 건물·산·창틀 뒤로 숨게): 낮 그림에서 파랗거나 흰 하늘
d = DAY
open_sky = ((d[..., 2] > 0.55) & (d[..., 2] >= d[..., 0] - 0.04) & (lum(d) > 0.55)).astype(np.float32)
open_sky = ndi.binary_opening(open_sky > 0.5, iterations=2).astype(np.float32)
open_sky = ndi.gaussian_filter(open_sky, 1.2) * window

# 창의 방향: 남(180°)이 창 왼쪽 부근, 12월 해지는 곳(≈241°)이 그림의 노을 해 자리
PX_DEG = (1085 - 820) / (241.5 - 180)
HORIZON = 492.0
def sky_xy(alt, az):
    return 820 + (az - 180) * PX_DEG, HORIZON - alt * PX_DEG

def smooth(e0, e1, x):
    t = min(1, max(0, (x - e0) / (e1 - e0))); return t * t * (3 - 2 * t)

def screen(base, add): return 1 - (1 - base) * (1 - np.clip(add, 0, 1))

font = ImageFont.load_default(size=26)
KST = dt.timezone(dt.timedelta(hours=9))
day0 = dt.datetime.fromisoformat(a.date).replace(tzinfo=KST)

def frame(hours):
    t = day0 + dt.timedelta(hours=hours)
    salt, saz = sun_pos(t)
    malt, maz = moon_pos(t)
    w_day = smooth(3, 16, salt)
    w_twi = (1 - w_day) * smooth(-10, -1, salt)
    w_night = 1 - w_day - w_twi
    out = DAY * w_day + TWI * w_twi + NIGHT * w_night
    # 해
    if salt > -3:
        x, y = sky_xy(salt, saz)
        warm = smooth(0, 18, salt)
        col = np.array([1.0, 0.55 + 0.42 * warm, 0.25 + 0.65 * warm], np.float32)
        r2 = (xx - x) ** 2 + (yy - y) ** 2
        vis = smooth(-3, 1, salt)
        disk = np.clip(11 - np.sqrt(r2), 0, 1.5) / 1.5
        glow = np.exp(-r2 / (2 * 22 ** 2)) * 0.8 + np.exp(-r2 / (2 * 90 ** 2)) * (0.35 + 0.25 * (1 - warm))
        out = screen(out, ((disk + glow) * vis * open_sky)[..., None] * col)
    # 달
    if malt > -2:
        x, y = sky_xy(malt, maz)
        frac, ph = moon_phase(t)
        u, v = (xx - x) / 9, (yy - y) / 9
        inside = np.clip((1 - np.sqrt(u * u + v * v)) * 9, 0, 1)
        su = u if ph < 0.5 else -u
        lit = np.clip(((su - (1 - 2 * frac) * np.sqrt(np.clip(1 - v * v, 0, 1))) * 9), 0, 1) * inside
        dark_sky = 1 - 0.7 * w_day
        moon = lit * 0.95 + inside * 0.05 + np.exp(-((xx - x) ** 2 + (yy - y) ** 2) / (2 * 30 ** 2)) * 0.25 * frac
        out = screen(out, (moon * dark_sky * smooth(-2, 2, malt) * open_sky)[..., None] * np.array([0.92, 0.95, 1.0], np.float32))
    img = Image.fromarray((np.clip(out, 0, 1) * 255 + 0.5).astype(np.uint8))
    dr = ImageDraw.Draw(img)
    label = f"{t:%H:%M}   해 {salt:+.0f}°   달 {malt:+.0f}°"
    dr.text((24, 900), f"{t:%H:%M}", font=font, fill=(255, 255, 255))
    return img, label

if a.stills:
    for h in map(float, a.stills.split(",")):
        img, label = frame(h); print(label)
        img.save(a.out.replace(".mp4", f"_{h:05.2f}.png"))
    raise SystemExit

N = int(a.seconds * a.fps)
ff = subprocess.Popen(["ffmpeg", "-loglevel", "error", "-y", "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", f"{W}x{H}", "-r", str(a.fps),
                       "-i", "-", "-c:v", "libx264", "-preset", "slow", "-crf", "18", "-pix_fmt", "yuv420p", "-movflags", "+faststart", a.out],
                      stdin=subprocess.PIPE)
for i in range(N):
    img, label = frame(24 * i / N)
    ff.stdin.write(img.tobytes())
    if i % 150 == 0: print(label, flush=True)
ff.stdin.close(); ff.wait(); print("WROTE", a.out)
