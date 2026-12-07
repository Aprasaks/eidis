"""수집실 그림 4장(낮·해질녘·저녁·밤)을 저녁(dusk) 기준 구도에 맞춘다.
GPT가 고쳐 그린 그림은 1~2px씩 밀리거나 1671px로 나와서, 특징점 호모그래피로 겹친다.
사용: .venv/bin/python align.py   → out/room_{day,golden,dusk,night}.jpg + 어긋남 보고
"""
import cv2, numpy as np, pathlib

HERE = pathlib.Path(__file__).parent
SRC, OUT = HERE / "src", HERE / "out"
OUT.mkdir(exist_ok=True)
W, H = 1672, 941
master = cv2.resize(cv2.imread(str(SRC / "dusk.png")), (W, H))
gm = cv2.cvtColor(master, cv2.COLOR_BGR2GRAY)
sift = cv2.SIFT_create(6000)
kb, db = sift.detectAndCompute(gm, None)
cv2.imwrite(str(OUT / "room_dusk.jpg"), master, [cv2.IMWRITE_JPEG_QUALITY, 92])

for name in ("day", "golden", "night"):
    img = cv2.resize(cv2.imread(str(SRC / f"{name}.png")), (W, H), interpolation=cv2.INTER_CUBIC)
    g = cv2.cvtColor(img, cv2.COLOR_BGR2GRAY)
    ka, da = sift.detectAndCompute(g, None)
    good = [m for m, n in cv2.BFMatcher().knnMatch(da, db, k=2) if m.distance < 0.75 * n.distance]
    pa = np.float32([ka[m.queryIdx].pt for m in good]); pb = np.float32([kb[m.trainIdx].pt for m in good])
    Hm, inl = cv2.findHomography(pa, pb, cv2.RANSAC, 2.0)
    corners = np.float32([[0, 0], [W, 0], [W, H], [0, H], [W / 2, H / 2]]).reshape(-1, 1, 2)
    shift = np.linalg.norm(cv2.perspectiveTransform(corners, Hm) - corners, axis=2).ravel()
    out = cv2.warpPerspective(img, Hm, (W, H), flags=cv2.INTER_CUBIC, borderMode=cv2.BORDER_REPLICATE)
    cv2.imwrite(str(OUT / f"room_{name}.jpg"), out, [cv2.IMWRITE_JPEG_QUALITY, 92])
    print(f"{name}: matches {len(good)} inliers {int(inl.sum())} shift(px) corners/center {np.round(shift, 1).tolist()}")
