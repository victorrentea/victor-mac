# Fit the 16:9 video rect Zoom drew (on its 16:9 canvas, share centred) to our camera mask, mirrored or not.
# Usage: fit.py <our-mask.png>   (after analyze.py, same folder)
import sys, numpy as np
from PIL import Image
ys, xs = np.load('person.npy'); left, right, top, bot = np.load('S.npy')
mask = np.asarray(Image.open(sys.argv[1]).convert('L')).astype(float)/255 > 0.5
Sh = bot - top + 1; Sw = right - left + 1
cH = Sh; cW = Sh * 16 / 9; cx0 = (left + right + 1) / 2 - cW / 2; cy0 = top   # 16:9 canvas, share centred
# person image on a grid in canvas pixels
P = np.zeros((int(cH) + 60, int(cW) + 60), bool)
P[(ys - cy0).astype(int), (xs - cx0).astype(int)] = True
def iou(fx, fy, fw, mirror):
    fh = fw * 9 / 16
    x0, x1 = int(max(0, fx)), int(min(P.shape[1], fx + fw)); y0, y1 = int(max(0, fy)), int(min(cH, fy + fh))
    if x1 <= x0 or y1 <= y0: return 0
    gx = np.arange(x0, x1); gy = np.arange(y0, y1)
    u = ((gx - fx) / fw * mask.shape[1]).astype(int).clip(0, mask.shape[1]-1)
    v = ((gy - fy) / fh * mask.shape[0]).astype(int).clip(0, mask.shape[0]-1)
    if mirror: u = mask.shape[1] - 1 - u
    M = mask[np.ix_(v, u)]
    Pp = P[y0:y1, x0:x1]
    inter = (M & Pp).sum(); union = P.sum() + M.sum() - inter
    return inter / union
best = (0,)
fw0 = 0.3373 * cW
for mirror in (0, 1):
    for fw in np.linspace(fw0 * 0.85, fw0 * 1.15, 31):
        fh = fw * 9 / 16
        for fx in np.arange(cW - fw - 30, cW - fw + 20, 2):
            for fy in np.arange(cH - fh - 20, cH - fh + 20, 2):
                s = iou(fx, fy, fw, mirror)
                if s > best[0]: best = (s, fx, fy, fw, mirror)
s, fx, fy, fw, mirror = best
# refine at 0.5 px
for fw2 in np.linspace(fw - 3, fw + 3, 13):
    for fx2 in np.arange(fx - 2, fx + 2.1, 0.5):
        for fy2 in np.arange(fy - 2, fy + 2.1, 0.5):
            s2 = iou(fx2, fy2, fw2, mirror)
            if s2 > best[0]: best = (s2, fx2, fy2, fw2, mirror)
s, fx, fy, fw, mirror = best; fh = fw * 9 / 16
print(f"IoU {s:.3f} mirror={mirror} frame canvas px x={fx:.1f} y={fy:.1f} w={fw:.1f} h={fh:.1f}  canvas {cW:.1f}x{cH}")
print(f"canvas fractions: width={fw/cW:.4f} right={(cW-(fx+fw))/cW:.4f} bottom={(cH-(fy+fh))/cH:.4f}")
print(f"other mirror IoU: {max(iou(fx,fy,fw,1-mirror) for _ in [0]):.3f}")
