"""EIDIS 방 v2: 모니터 버전(노을) 한 장을 기준으로 낮·밤 그림을 같은 구도로 맞춘다.

GPT 그림 다섯 장 중 모니터 책상은 노을(sunset_mon) 한 장뿐이다. 낮·밤 그림(노트북 책상)을
기준 그림에 맞춰 옵티컬 플로로 정렬하고, 책상 물건(모니터·키보드·찻잔·의자)이 다른 곳만
기준 그림을 그 시간대 빛으로 다시 칠해서 붙인다.
사용: python eidis_room_v2_base.py DIR   (DIR에 day/night/sunset_a/sunset_b/sunset_mon.png)
"""
import sys, cv2, numpy as np

D = sys.argv[1]
rd = lambda n: cv2.imread(f"{D}/{n}.png").astype(np.float32)
master = rd("sunset_mon")
gm = cv2.cvtColor(master.astype(np.uint8), cv2.COLOR_BGR2GRAY)
H, W = gm.shape
gx, gy = np.meshgrid(np.arange(W, dtype=np.float32), np.arange(H, dtype=np.float32))

def align(img):
    g = cv2.cvtColor(img.astype(np.uint8), cv2.COLOR_BGR2GRAY)
    f = cv2.calcOpticalFlowFarneback(gm, g, None, 0.5, 5, 41, 5, 7, 1.5, 0)
    f[..., 0] = cv2.GaussianBlur(f[..., 0], (0, 0), 6)
    f[..., 1] = cv2.GaussianBlur(f[..., 1], (0, 0), 6)
    return cv2.remap(img, gx + f[..., 0], gy + f[..., 1], cv2.INTER_CUBIC, borderMode=cv2.BORDER_REFLECT)

def struct(img):
    g = cv2.cvtColor(np.clip(img, 0, 255).astype(np.uint8), cv2.COLOR_BGR2GRAY).astype(np.float32)
    return g - cv2.GaussianBlur(g, (0, 0), 5)

# 책상 물건이 다른 곳: 노을 두 장(같은 빛)끼리 비교해서 구조가 다른 곳을 찾는다
ref = align(rd("sunset_b"))
d = cv2.GaussianBlur(np.abs(struct(ref) - struct(master)), (0, 0), 7)
obj = (d > 7).astype(np.float32)
zone = np.zeros_like(obj); zone[470:, :1130] = 1          # 책상 쪽만 (창·소파는 손대지 않음)
obj *= zone
obj = cv2.dilate(obj, np.ones((25, 25), np.uint8))
obj = cv2.morphologyEx(obj, cv2.MORPH_CLOSE, np.ones((41, 41), np.uint8))
from scipy.ndimage import binary_fill_holes
obj = binary_fill_holes(obj > 0.5).astype(np.float32)
mask = cv2.GaussianBlur(obj, (0, 0), 9)[..., None]
cv2.imwrite(f"{D}/desk_mask.png", (mask[..., 0] * 255).astype(np.uint8))

def relight(target):
    """기준 그림을 target의 빛(큰 흐림 비율)으로 다시 칠한다. 물건이 다른 곳은 비율을 주변에서 채운다."""
    w = (1 - obj)[..., None]
    lt, lm = cv2.GaussianBlur(target, (0, 0), 18), cv2.GaussianBlur(master, (0, 0), 18)
    r = np.log((lt + 4) / (lm + 4))
    num = cv2.GaussianBlur(r * w, (0, 0), 40); den = cv2.GaussianBlur(w, (0, 0), 40)[..., None] + 1e-4
    rf = num / den
    rf = r * w + rf * (1 - w)
    rf = cv2.GaussianBlur(rf, (0, 0), 6)
    return master * np.exp(rf)

for name in ["day", "night", "sunset_a", "sunset_b"]:
    t = align(rd(name))
    out = t * (1 - mask) + relight(t) * mask
    cv2.imwrite(f"{D}/base_{name}.png", np.clip(out, 0, 255).astype(np.uint8))
cv2.imwrite(f"{D}/base_sunset_mon.png", master.astype(np.uint8))
print("ok", float(obj.mean()))
