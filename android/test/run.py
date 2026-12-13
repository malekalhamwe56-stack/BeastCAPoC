import subprocess, numpy as np, cv2
W, H = 1280, 720
rng = np.random.default_rng(1)

def texture(h, w, seed, scale):
    r = np.random.default_rng(seed)
    t = r.integers(0, 256, (h // scale + 1, w // scale + 1, 3), np.uint8)
    return cv2.resize(t, (w, h), interpolation=cv2.INTER_CUBIC)

bg = cv2.addWeighted(texture(900, 1700, 2, 48), 0.65, texture(900, 1700, 3, 12), 0.35, 0)
obj = texture(160, 220, 4, 20)

def scene(t, pan, move, overlay=True):
    ox, oy = 100 + pan[0] * -t, 80 + pan[1] * -t
    M = np.float32([[1, 0, ox], [0, 1, oy]])
    f = cv2.warpAffine(bg, M, (W, H), flags=cv2.INTER_LINEAR | cv2.WARP_INVERSE_MAP)
    x, y = 300 + move[0] * t, 250 + move[1] * t
    M = np.float32([[1, 0, x], [0, 1, y]])
    o = cv2.warpAffine(obj, M, (W, H))
    m = cv2.warpAffine(np.full(obj.shape[:2], 255, np.uint8), M, (W, H))
    f[m > 127] = o[m > 127]
    if overlay:
        cv2.putText(f, "SUBTITLE TEXT 123", (420, 660), cv2.FONT_HERSHEY_SIMPLEX, 1.4, (255, 255, 255), 3, cv2.LINE_AA)
    return f

def save(name, img):
    cv2.cvtColor(img, cv2.COLOR_BGR2RGBA).tofile(name)

def psnr(a, b):
    a, b = a[40:-40, 60:-60], b[40:-40, 60:-60]
    return cv2.PSNR(a, b)

def photo_cases():
    global bg, obj
    try:
        from skimage import data
    except ImportError:
        return
    bg = cv2.resize(cv2.cvtColor(data.coffee(), cv2.COLOR_RGB2BGR), (1700, 900), interpolation=cv2.INTER_CUBIC)
    obj = cv2.resize(cv2.cvtColor(data.chelsea(), cv2.COLOR_RGB2BGR), (260, 180), interpolation=cv2.INTER_AREA)

import sys
if "photo" in sys.argv:
    photo_cases()
cases = {"slow pan": ((12, 4), (30, -10)), "fast pan": ((48, 0), (-40, 24)),
         "object only": ((0, 0), (44, 12)), "still": ((0, 0), (0, 0))}
for name, (pan, move) in cases.items():
    a, b, truth = scene(0, pan, move), scene(1, pan, move), scene(0.5, pan, move)
    save("a.raw", a); save("b.raw", b)
    r = subprocess.run(["./harness", "a.raw", "b.raw", str(W), str(H), "r", "0.5"], capture_output=True, text=True)
    mid = cv2.cvtColor(np.fromfile("r.mid", np.uint8).reshape(H, W, 4), cv2.COLOR_RGBA2BGR)
    out = cv2.cvtColor(np.fromfile("r.out", np.uint8).reshape(H, W, 4), cv2.COLOR_RGBA2BGR)
    blend = cv2.addWeighted(a, 0.5, b, 0.5, 0)
    print(f"{name:12s} motion-interp {psnr(mid, truth):5.1f} dB | repeat {psnr(a, truth):5.1f} | blend {psnr(blend, truth):5.1f}"
          f" | passthrough max err {int(cv2.absdiff(mid, out).max())} | {r.stdout.strip()} {r.stderr.strip()}")
    cv2.imwrite(name.replace(" ", "_") + ".png", np.hstack([blend, mid, truth]))
