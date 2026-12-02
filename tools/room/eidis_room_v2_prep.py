"""EIDIS 방 v2: 실시간 장면(eidis-room.html)이 쓸 재료를 만든다.
- room_day/golden/dusk/night.jpg : 시간대별 방 (궤도 고리와 별은 지워 둔다 — 장면이 직접 그리며 별을 돌린다)
- room_mask.png : R=하늘(구름이 흐르는 곳) G=흔들리는 잎 B=강물 반짝임 A=유리 구슬 램프
- room_mask2.png: R=도시 불빛(밤) G=찻잔 김 B=책장·간접 조명 띠
사용: python eidis_room_v2_prep.py SRC OUT   (SRC에 base_*.png — eidis_room_v2_base.py 결과)
"""
import sys, cv2, numpy as np
from scipy.ndimage import binary_fill_holes, label

S, O = sys.argv[1], sys.argv[2]
rd = lambda n: cv2.imread(f"{S}/base_{n}.png")
imgs = {"day": rd("day"), "golden": rd("sunset_a"), "dusk": rd("sunset_mon"), "night": rd("night")}
H, W = imgs["day"].shape[:2]

# 궤도 (그림에서 고리 픽셀을 찾아 cv2.fitEllipse로 맞춘 값): 중심, 반장축, 반단축, 장축 기울기(도)
C, A, B, ANG = (1084.0, 304.4), 288.0, 54.5, -18.1
STAR = (1127, 233)
band = np.zeros((H, W), np.uint8); cv2.ellipse(band, ((C[0], C[1]), (A * 2, B * 2), ANG), 255, 50)
ring = np.zeros((H, W), np.uint8)
for im in imgs.values():               # 그림마다 고리가 조금씩 달라서 네 장 모두에서 찾는다
    g = im.astype(np.float32).mean(2); hp = g - cv2.GaussianBlur(g, (0, 0), 4)
    m = ((hp > 8) & (band > 0)).astype(np.uint8); cv2.circle(m, STAR, 45, 0, -1)
    n_, lab_, st, _ = cv2.connectedComponentsWithStats(m)
    for i in range(1, n_):
        if max(st[i, 2], st[i, 3]) > 25: ring[lab_ == i] = 255
ring = cv2.dilate(ring, np.ones((9, 9), np.uint8))
cv2.ellipse(ring, ((C[0], C[1]), (A * 2, B * 2), ANG), 255, 9)
cv2.circle(ring, STAR, 44, 255, -1)
for tip in [(815, 385), (1340, 215)]: cv2.circle(ring, tip, 34, 255, -1)   # 고리 끝의 빛 번짐
cv2.line(ring, (STAR[0] - 62, STAR[1]), (STAR[0] + 62, STAR[1]), 255, 7)
cv2.line(ring, (STAR[0], STAR[1] - 55), (STAR[0], STAR[1] + 55), 255, 7)
for k, im in imgs.items():
    clean = cv2.inpaint(im, ring, 15, cv2.INPAINT_TELEA)
    cv2.imwrite(f"{O}/room_{k}.jpg", clean, [cv2.IMWRITE_JPEG_QUALITY, 93])

n = imgs["night"].astype(np.float32); d = imgs["day"].astype(np.float32)
Y = np.arange(H)[:, None] * np.ones((1, W)); X = np.ones((H, 1)) * np.arange(W)[None]

# 하늘: 밤 그림에서 어둡고 푸른 곳, 창 안쪽, 지평선(455) 위, 잎·탑 제외
sky = (n[..., 0] > n[..., 2] + 8) & (n.mean(2) < 150) & (Y < 455) & (X > 480)
sky = cv2.morphologyEx(sky.astype(np.uint8), cv2.MORPH_CLOSE, np.ones((9, 9), np.uint8))
lab, k = label(sky); cnt = np.bincount(lab.ravel()); keep = [i for i in range(1, k + 1) if cnt[i] > 4000]
sky = binary_fill_holes(np.isin(lab, keep))
green = (d[..., 1] > d[..., 0] + 12) & (d[..., 1] > d[..., 2] + 5)
sky &= ~cv2.dilate(green.astype(np.uint8), np.ones((7, 7), np.uint8)).astype(bool)
tower = np.zeros((H, W), np.uint8)
bright = (n.max(2) > 120) & (Y > 360) & (Y < 470) & (X > 1260) & (X < 1440)
tower[cv2.dilate(bright.astype(np.uint8), np.ones((15, 9), np.uint8)) > 0] = 1
for x in range(1260, 1440):            # 불 켜진 탑 아래쪽은 모두 탑
    col = np.where(tower[:, x])[0]
    if len(col): tower[col.min():, x] = 1
sky &= tower == 0
sky = cv2.GaussianBlur(sky.astype(np.float32), (0, 0), 3)

# 잎: 초록 (덩굴·화분), 아래 앞쪽 흐린 잎 포함
leaf = cv2.GaussianBlur(green.astype(np.float32), (0, 0), 4)
# 강물: 지평선 아래 강 띠, 밝게 반사되는 곳
water = np.zeros((H, W), np.float32); water[560:615, 940:1260] = 1
water = cv2.GaussianBlur(water, (0, 0), 8)
# 유리 구슬 램프
lamp = np.zeros((H, W), np.float32)
for (x, y, r) in [(1612, 683, 58), (356, 445, 34), (430, 557, 16), (695, 619, 14), (555, 551, 14)]:
    cv2.circle(lamp, (x, y), r, 1, -1)
lamp = cv2.GaussianBlur(lamp, (0, 0), 10)
# 도시 불빛: 밤 그림의 작은 밝은 점 (지평선 근처)
g = n.mean(2); hp = g - cv2.GaussianBlur(g, (0, 0), 4)
city = ((hp > 18) & (Y > 440) & (Y < 625) & (X > 700) & (X < 1560)).astype(np.float32)
city = cv2.GaussianBlur(city, (0, 0), 1.2)
# 찻잔 김
steam = np.zeros((H, W), np.float32); cv2.ellipse(steam, (452, 610), (34, 46), 0, 0, 360, 1, -1)
steam = cv2.GaussianBlur(steam, (0, 0), 8)
# 간접 조명 띠: 따뜻하고 매우 밝은 곳 (노을 그림 기준)
dk = imgs["dusk"].astype(np.float32)
strip = ((dk.min(2) > 200) & (dk[..., 2] > dk[..., 0] + 15) & ~((X > 680) & (X < 1510) & (Y < 470))).astype(np.float32)
strip = cv2.GaussianBlur(strip, (0, 0), 3)

pack = lambda r, g, b, a: cv2.merge([b, g, r, a])
cv2.imwrite(f"{O}/room_mask.png", (np.clip(pack(sky, leaf, water, lamp), 0, 1) * 255).astype(np.uint8))
cv2.imwrite(f"{O}/room_mask2.png", (np.clip(pack(city, steam, strip, np.ones_like(city)), 0, 1) * 255).astype(np.uint8))
print("ok", float(sky.mean()), float(city.mean()))
