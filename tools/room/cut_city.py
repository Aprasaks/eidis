"""GPT 방 그림에서 창밖 도시만 잘라 투명 배경 PNG로 (블렌더 창밖 배경용).
   ~/.jarvis-lab/venv-anim/bin/python cut_city.py ROOMDIR OUTDIR"""
import sys, os
import numpy as np
from PIL import Image
from scipy import ndimage as ndi
src, dst = sys.argv[1], sys.argv[2]
os.makedirs(dst, exist_ok=True)
X0, X1, Y0, Y1 = 795, 1498, 110, 600
def load(n): return np.asarray(Image.open(f"{src}/{n}.png").convert("RGB"), np.float32)[:940, :1672] / 255
day = load("day")
lum = day @ np.array([0.299, 0.587, 0.114], np.float32)
sky = (day[..., 2] > 0.55) & (day[..., 2] >= day[..., 0] - 0.04) & (lum > 0.55)
sky = ndi.binary_opening(sky, iterations=2)
yy = np.arange(940)[:, None] * np.ones((1, 1672))
sky &= yy < 500                       # 지평선 아래는 모두 도시
xx = np.ones((940, 1))* np.arange(1672)[None, :]
sky |= yy < 380                      # 첨탑보다 위는 모두 하늘 (하늘은 블렌더가 그린다)
sky |= (yy < 470) & ~((xx > 1270) & (xx < 1445))   # 고층 건물 무리만 남긴다
sky |= (yy < 500) & (lum > 0.75)     # 해 주변 눈부신 하늘
alpha = 1 - ndi.gaussian_filter(sky.astype(np.float32), 1.0)
for name in ["day", "sunset", "night"]:
    im = load(name)
    rgba = np.concatenate([im, alpha[..., None]], -1)[Y0:Y1, X0:X1].copy()
    # 오른쪽 아래(소파가 가린 곳)는 왼쪽 강을 거울로 채운다
    m = 1150 - X0; r0 = 520 - Y0
    w = rgba.shape[1] - m
    src_ = rgba[r0:, max(0, m - w):m][:, ::-1]
    rgba[r0:, m:m + src_.shape[1]] = src_
    pad = int(rgba.shape[1] * 0.6)
    rgba = np.concatenate([rgba[:, :pad][:, ::-1], rgba, rgba[:, -pad:][:, ::-1]], 1)
    Image.fromarray((np.clip(rgba, 0, 1) * 255 + 0.5).astype(np.uint8), "RGBA").save(f"{dst}/city-{name}.png")
    print(name, rgba.shape)
