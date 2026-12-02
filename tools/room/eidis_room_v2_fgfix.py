"""EIDIS 방 v2: 소파·담요·쿠션 위로 번진 도시 불빛(mask2.R)과 강물 일렁임(mask.B)을 걷어 낸다 (2026-12-02).
밤이 되면 도시 불빛이 5px 칸 단위로 켜지는데, 마스크가 소파 가장자리까지 번져 있어 소파에 바둑판 무늬가 생겼다.
소파 윤곽(도시와 맞닿은 윗선)을 이미지 좌표(1672x941)로 따라 그려, 그 아래를 두 마스크에서 뺀다.
사용: python eidis_room_v2_fgfix.py <room 폴더>
"""
import sys
import numpy as np
from PIL import Image, ImageDraw, ImageFilter
from scipy import ndimage

root = sys.argv[1]
W, H = 1672, 941
# 소파 윗선 (왼쪽 끝 → 담요 → 등받이 → 쿠션 세 개 → 오른쪽 끝), 위로 4px 여유
SOFA = [(1150, 610), (1165, 598), (1220, 583), (1310, 573), (1340, 568), (1380, 561), (1400, 556), (1418, 550),
        (1440, 530), (1460, 517), (1480, 516), (1500, 519), (1560, 517), (1570, 526), (1600, 526), (1660, 528),
        (W, 528), (W, H), (1150, H)]
fg = Image.new("L", (W, H), 0)
ImageDraw.Draw(fg).polygon(SOFA, fill=255)
fg = fg.filter(ImageFilter.GaussianBlur(2))
keep = 1 - np.array(fg).astype(float) / 255

# 창가 화분 잎(초록)과 오른쪽 창틀: 도시 불빛만 뺀다 (잎은 원래대로 바람에 흔들린다)
day = np.array(Image.open(f"{root}/room_day.jpg").convert("RGB")).astype(float)
r, g, b = day[..., 0], day[..., 1], day[..., 2]
leaf = (g > r + 6) & (g > b + 6) & ((day.max(-1) - day.min(-1)) / np.maximum(day.max(-1), 1) > 0.18)
leaf[:330] = False                                   # 창 아래쪽(도시 높이)만
leaf = ndimage.binary_dilation(ndimage.binary_opening(leaf, iterations=1), iterations=3)
frame = np.zeros((H, W), bool); frame[330:560, 1505:1535] = True
frame[432:600, 612:792] = True                       # 왼쪽 창가 화분 (역광이라 초록으로 안 잡힌다)
lights_off = ndimage.gaussian_filter((leaf | frame).astype(float), 1.5)
keep_lights = keep * (1 - np.clip(lights_off * 1.5, 0, 1))

for name, ch, k in (("room_mask2.png", 0, keep_lights), ("room_mask.png", 2, keep)):
    m = np.array(Image.open(f"{root}/{name}").convert("RGBA")).astype(float)
    m[..., ch] *= k
    Image.fromarray(np.round(m).astype("uint8"), "RGBA").save(f"{root}/{name}")
print("done")
