"""
EIDIS 방 — "Hey EIDIS" 시안 (2026-12-02). 방은 그대로, 시선이 창으로 모이고
궤도 별이 깨어나 듣고, 대답(보드)은 창유리 위에 빛으로 맺힌다.

  ~/.jarvis-lab/venv-anim/bin/python eidis_room_wake_mock.py ROOM.png OUT.mp4
"""
import sys, math, subprocess
import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

src, out = sys.argv[1], sys.argv[2]
FPS, SEC = 30, 10
base_im = Image.open(src).convert("RGB").crop((0, 0, 1672, 940))
W, H = base_im.size
base = np.asarray(base_im, np.float32) / 255
blur = np.asarray(base_im.filter(ImageFilter.GaussianBlur(5)), np.float32) / 255
yy, xx = np.mgrid[0:H, 0:W].astype(np.float32)
def soft_rect(x0, y0, x1, y1, f):
    return np.clip((xx - x0) / f, 0, 1) * np.clip((x1 - xx) / f, 0, 1) * np.clip((yy - y0) / f, 0, 1) * np.clip((y1 - yy) / f, 0, 1)
win = np.maximum(soft_rect(686, 110, 1512, 610, 25), soft_rect(1530, 125, 1672, 520, 25))
win *= np.clip((yy - (118 + 55 * ((xx - 1100) / 420) ** 2)) / 20, 0, 1)
win = win[..., None]
STAR = (1127, 234)
F = "/System/Library/Fonts/AppleSDGothicNeo.ttc"
def font(sz, idx=0): return ImageFont.truetype(F, sz, index=idx)
f_big, f_mid, f_sm, f_cap = font(92, 2), font(28, 0), font(22, 0), font(30, 0)

def ease(t0, t1, t):
    x = min(1, max(0, (t - t0) / (t1 - t0))); return x * x * (3 - 2 * x)

# ---- 창유리 위 날씨 보드 (시안용 값) ----
PX0, PY0, PX1, PY1 = 735, 175, 1035, 455
def panel_layer():
    L = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(L)
    d.rounded_rectangle((PX0, PY0, PX1, PY1), 22, fill=(255, 255, 255, 30), outline=(255, 255, 255, 110), width=1)
    d.text((PX0 + 26, PY0 + 22), "서울 · 지금", font=f_sm, fill=(255, 255, 255, 210))
    d.text((PX0 + 22, PY0 + 48), "4°", font=f_big, fill=(255, 255, 255, 250))
    d.text((PX0 + 150, PY0 + 78), "맑음", font=f_mid, fill=(255, 255, 255, 235))
    d.text((PX0 + 150, PY0 + 112), "체감 1° · 바람 약함", font=f_sm, fill=(255, 255, 255, 190))
    d.line((PX0 + 24, PY0 + 168, PX1 - 24, PY0 + 168), fill=(255, 255, 255, 70), width=1)
    for i, (h, tmp) in enumerate([("18시", "3°"), ("19시", "2°"), ("20시", "1°"), ("21시", "0°")]):
        x = PX0 + 30 + i * 66
        d.text((x, PY0 + 184), h, font=f_sm, fill=(255, 255, 255, 170))
        d.text((x + 4, PY0 + 216), tmp, font=f_mid, fill=(255, 255, 255, 235))
    return np.asarray(L, np.float32) / 255
PANEL = panel_layer()
pm = soft_rect(PX0, PY0, PX1, PY1, 2)[..., None]

def caption(img, text, alpha, y=860):
    if alpha <= 0: return img
    L = Image.new("RGBA", img.size, (0, 0, 0, 0)); d = ImageDraw.Draw(L)
    w = d.textlength(text, font=f_cap)
    d.text(((img.size[0] - w) / 2, y), text, font=f_cap, fill=(255, 255, 255, int(235 * alpha)))
    return Image.alpha_composite(img.convert("RGBA"), L).convert("RGB")

def frame(t):
    focus = ease(1.2, 2.6, t) * (1 - ease(9.0, 9.9, t))
    out = base * (1 - (1 - win) * focus) + blur * ((1 - win) * focus)
    out = out * (1 - (1 - win) * 0.32 * focus)                      # 방은 한 걸음 물러나고
    sx, sy = STAR
    r2 = (xx - sx) ** 2 + (yy - sy) ** 2
    wake = ease(1.0, 1.25, t) * (1 - ease(1.25, 2.2, t))             # 부르면 별이 번쩍
    listen = ease(1.6, 2.2, t) * (1 - ease(4.6, 5.2, t))
    breath = 0.5 + 0.5 * math.sin(t * 2 * math.pi * 1.3)
    star = (np.exp(-r2 / (2 * 9 ** 2)) * (0.5 * wake + 0.35 * listen * breath)
            + np.exp(-r2 / (2 * 45 ** 2)) * (0.45 * wake + 0.12 * listen * breath))
    dx, dy = np.abs(xx - sx), np.abs(yy - sy)
    star += (np.exp(-dx / 90) * np.exp(-dy ** 2 / 3) + 0.6 * np.exp(-dy / 55) * np.exp(-dx ** 2 / 3)) * (0.9 * wake + 0.25 * listen * breath)
    # 듣는 동안 별에서 퍼지는 고리
    for k in range(3):
        ph = ((t - 1.6) / 1.1 + k / 3) % 1.0
        rr = 14 + ph * 120
        ring = np.exp(-((np.sqrt(r2) - rr) / 2.2) ** 2) * (1 - ph) * 0.5 * listen
        star += ring * np.clip(1 - np.abs(yy - sy) / (rr * 0.45 + 1), 0, 1) ** 0.3   # 궤도처럼 납작한 고리
    out = 1 - (1 - out) * (1 - np.clip(star, 0, 1)[..., None] * np.array([1, 0.93, 0.8], np.float32))
    # 대답: 별에서 빛이 내려와 창유리에 보드가 맺힌다
    beam = ease(5.0, 5.5, t) * (1 - ease(5.6, 6.2, t))
    if beam > 0:
        tx, ty = (PX0 + PX1) / 2, PY0 + 20
        seg = np.clip(((xx - sx) * (tx - sx) + (yy - sy) * (ty - sy)) / ((tx - sx) ** 2 + (ty - sy) ** 2), 0, 1)
        dist = np.hypot(xx - (sx + seg * (tx - sx)), yy - (sy + seg * (ty - sy)))
        b = np.exp(-(dist / 2.0) ** 2) * beam * 0.8 * (seg < ease(5.0, 5.45, t))
        out = 1 - (1 - out) * (1 - b[..., None])
    pa = ease(5.35, 6.1, t) * (1 - ease(8.6, 9.2, t))
    if pa > 0:
        frost = blur * 0.75 + 0.1
        out = out * (1 - pm * pa * 0.85) + frost * pm * pa * 0.85
        a = PANEL[..., 3:4] * pa
        out = out * (1 - a) + PANEL[..., :3] * a
    img = Image.fromarray((np.clip(out, 0, 1) * 255 + 0.5).astype(np.uint8))
    # 시선이 창 쪽으로 살짝 다가간다
    z = 1 + 0.09 * focus
    cx = 836 + (1060 - 836) * focus; cy = 470 + (360 - 470) * focus
    w, h = W / z, H / z
    x0 = min(max(cx - w / 2, 0), W - w); y0 = min(max(cy - h / 2, 0), H - h)
    img = img.resize((W, H), Image.BICUBIC, box=(x0, y0, x0 + w, y0 + h))
    img = caption(img, "“Hey EIDIS”", ease(0.6, 0.9, t) * (1 - ease(1.6, 2.0, t)))
    img = caption(img, "듣고 있어요", ease(2.0, 2.4, t) * (1 - ease(3.0, 3.3, t)))
    img = caption(img, "“오늘 날씨 어때?”", ease(3.4, 3.7, t) * (1 - ease(4.6, 5.0, t)))
    img = caption(img, "지금 4도, 맑아요. 밤엔 0도까지 내려가요.", ease(6.0, 6.4, t) * (1 - ease(8.4, 8.8, t)))
    return img

ff = subprocess.Popen(["ffmpeg", "-loglevel", "error", "-y", "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", f"{W}x{H}", "-r", str(FPS),
                       "-i", "-", "-c:v", "libx264", "-preset", "slow", "-crf", "18", "-pix_fmt", "yuv420p", "-movflags", "+faststart", out],
                      stdin=subprocess.PIPE)
for i in range(FPS * SEC):
    ff.stdin.write(frame(i / FPS).tobytes())
ff.stdin.close(); ff.wait(); print("WROTE", out)
