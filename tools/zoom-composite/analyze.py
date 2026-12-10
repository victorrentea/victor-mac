# Zoom's "My screen" capture over a magenta Retina → share area, Victor's cut-out, the strip under him.
# Writes person.npy / S.npy for fit.py. Usage: analyze.py <capture.png> <our-mask.png>
import sys, numpy as np
from PIL import Image
img = np.asarray(Image.open(sys.argv[1]).convert('RGB')).astype(int)
mask = np.asarray(Image.open(sys.argv[2]).convert('L')).astype(float) / 255
r, g, b = img[...,0], img[...,1], img[...,2]
mag = (r > 200) & (g < 90) & (b > 200)
rows = np.where(mag.sum(1) > 50)[0]; cols = np.where(mag.sum(0) > 50)[0]
top, bot, left, right = rows.min(), rows.max(), cols.min(), cols.max()
Sw, Sh = right - left + 1, bot - top + 1
print(f"share area x={left}..{right} y={top}..{bot}  {Sw}x{Sh} aspect {Sw/Sh:.4f}")
# person: inside S non-magenta; beyond S's right/bottom edges: not the dark window background
bg = (r < 40) & (g < 40) & (b < 40)
H, W = mag.shape
region = np.zeros_like(mag); region[top:bot+1, left:right+1] = True
person = region & ~mag
ext = np.zeros_like(mag); ext[top:min(H,bot+40), left:min(W,right+40)] = True
person |= ext & ~region & ~bg
# drop specks
ys, xs = np.where(person)
# keep the big blob in the bottom-right quadrant
sel = (xs > left + Sw*0.5) & (ys > top + Sh*0.4)
ys, xs = ys[sel], xs[sel]
pl, pr, pt, pb = xs.min(), xs.max(), ys.min(), ys.max()
print(f"person bbox x={pl}..{pr} y={pt}..{pb}")
print(f"  below person: {bot - pb} px (share bottom {bot}); right of S: person reaches {pr - right} px past S's right edge")
# per-column bottom of the person near the bottom edge
cols_b = [ (x, ys[xs==x].max()) for x in range(pl, pr+1, max(1,(pr-pl)//12)) if (xs==x).any()]
print("  column bottoms:", [(int(x-left), int(bot-yb)) for x, yb in cols_b])
# our mask bbox (camera frame, normalized)
mb = mask > 0.5
my, mx = np.where(mb)
ml, mr, mt, mbot = mx.min()/mask.shape[1], (mx.max()+1)/mask.shape[1], my.min()/mask.shape[0], (my.max()+1)/mask.shape[0]
print(f"our mask bbox (camera-normalized): l={ml:.3f} r={mr:.3f} t={mt:.3f} b={mbot:.3f}")
np.save('person.npy', np.stack([ys, xs])); np.save('S.npy', np.array([left, right, top, bot]))
