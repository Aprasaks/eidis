"""EIDIS 방 v2: 궤도 가운데 'EIDIS' 글자 레이어 (RGBA, 방 그림과 같은 1672x941).
정면을 보고 서 있고, 고리는 실시간 장면(eidis-room.html)이 그린다 — 뒤쪽 고리는 글자 뒤,
앞쪽 고리는 글자 앞을 지나서 고리가 글자를 뚫고 도는 것처럼 보인다.
글꼴은 브랜드와 같은 Avenir Next. 사용: python eidis_room_v2_text.py OUT.png
"""
import sys, cv2, numpy as np
from PIL import Image, ImageDraw, ImageFont

W, H = 1672, 941
C = (1084, 304)                     # 궤도 중심 (eidis_room_v2_prep.py와 같은 값)
SS = 4                              # 4배로 그려서 줄인다
f = ImageFont.truetype("/System/Library/Fonts/Avenir Next.ttc", 96 * SS, index=7)   # Regular
text, spacing = "EIDIS", 30 * SS
im = Image.new("L", (W * SS, H * SS), 0); d = ImageDraw.Draw(im)
ws = [d.textlength(c, font=f) for c in text]
tw = sum(ws) + spacing * (len(text) - 1)
l, t, r, b = d.textbbox((0, 0), "E", font=f)      # 대문자 높이로 세로 가운데
x = C[0] * SS - tw / 2; y = C[1] * SS - (t + b) / 2
for c, w in zip(text, ws):
    d.text((x, y), c, fill=255, font=f); x += w + spacing
a = cv2.resize(np.asarray(im, np.float32) / 255, (W, H), interpolation=cv2.INTER_AREA)
g = a.copy()
for s, k in ((1.2, .45), (5, .25), (16, .14)):
    g = np.maximum(g, cv2.GaussianBlur(a, (0, 0), s) * k * 2.2)
rgba = np.zeros((H, W, 4), np.float32)
rgba[..., :3] = (255, 246, 232); rgba[..., 3] = np.clip(g, 0, 1) * 255
Image.fromarray(rgba.astype(np.uint8), "RGBA").save(sys.argv[1])
print("ok", tw / SS)
