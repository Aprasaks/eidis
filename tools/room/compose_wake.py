"""3D 연출 프레임 + 자막 + EIDIS 한국어 음성(Yuna) → mp4.
   ~/.jarvis-lab/venv-anim/bin/python compose_wake.py DIR"""
import sys, glob, subprocess, os
from PIL import Image, ImageDraw, ImageFont
D = sys.argv[1]; FPS = 24
frames = sorted(glob.glob(f"{D}/frames/f_*.png"))
W, H = Image.open(frames[0]).size
F = "/System/Library/Fonts/AppleSDGothicNeo.ttc"
fu = ImageFont.truetype(F, 30, index=0); fe = ImageFont.truetype(F, 32, index=2)
CAPS = [(0.4, 1.6, "“Hey EIDIS”", "user"), (1.9, 3.1, "네, 데카이브.", "eidis"),
        (3.3, 4.6, "“오늘 날씨 어때?”", "user"), (5.6, 9.95, "지금 서울은 4도, 맑아요. 밤에는 0도까지 내려가요.", "eidis")]
def alpha(t, a, b, f=0.2): return max(0, min(1, (t - a) / f, (b - t) / f))
tmp = f"{D}/_video.mp4"
ff = subprocess.Popen(["ffmpeg", "-loglevel", "error", "-y", "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", f"{W}x{H}", "-r", str(FPS), "-i", "-",
                       "-c:v", "libx264", "-preset", "slow", "-crf", "17", "-pix_fmt", "yuv420p", tmp], stdin=subprocess.PIPE)
for i, fp in enumerate(frames):
    t = i / FPS
    im = Image.open(fp).convert("RGBA")
    L = Image.new("RGBA", im.size, (0, 0, 0, 0)); d = ImageDraw.Draw(L)
    for a_, b_, text, who in CAPS:
        al = alpha(t, a_, b_)
        if al <= 0: continue
        font = fe if who == "eidis" else fu
        w = d.textlength(text, font=font); x = (W - w) / 2; y = H - 78
        col = (255, 246, 232) if who == "eidis" else (225, 225, 230)
        d.text((x + 1, y + 2), text, font=font, fill=(0, 0, 0, int(110 * al)))
        d.text((x, y), text, font=font, fill=(*col, int(255 * al)))
    ff.stdin.write(Image.alpha_composite(im, L).convert("RGB").tobytes())
ff.stdin.close(); ff.wait()
dur = len(frames) / FPS
out = f"{D}/../eidis-wake-3d.mp4"
subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-i", tmp, "-i", f"{D}/v_listen.wav", "-i", f"{D}/v_answer.wav",
                "-filter_complex", f"[1]adelay=1900|1900[a1];[2]adelay=5600|5600[a2];[a1][a2]amix=inputs=2:normalize=0,apad,atrim=0:{dur}[a]",
                "-map", "0:v", "-map", "[a]", "-c:v", "copy", "-c:a", "aac", "-b:a", "192k", "-shortest", out], check=True)
os.remove(tmp); print("WROTE", os.path.abspath(out))
