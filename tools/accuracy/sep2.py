"""Does subtracting what all faces in one scan share (lighting, blur, camera, who is in the group) restore the separation?"""
import numpy as np, sys
from gt2 import *
def tta(f): return unit(unit(f["e0"]) + unit(f["f0"]))
def stats(name, same, diff):
    diff = np.sort(diff); out = f"{name:34s} diff pct50/99/99.9 {np.percentile(diff, 50):+.2f}/{np.percentile(diff, 99):.2f}/{np.percentile(diff, 99.9):.2f} max {diff[-1]:.2f} | same min/pct10/50 {same.min():.2f}/{np.percentile(same, 10):.2f}/{np.percentile(same, 50):.2f} | gap {same.min() - diff[-1]:+.2f}"
    for far in (0.01, 0.002):
        thr = diff[int(len(diff) * (1 - far))]; out += f" | {far:.1%}: thr {thr:.2f} found {np.mean(same >= thr):.3f}"
    print(out)
res = {}
for rec in sys.argv[1:]:
    frames = load(rec); tracks = tracklets(frames); T = []
    for t in tracks:
        g = sorted([f for f in t if usable(f)], key=lambda f: -f["n"])
        if len(g) < 3: continue
        T.append(dict(span=set(f["frame"] for f in t), r={m: unit(np.sum([f[f"r{m}"] for f in g[:5]], 0)) for m in REF}, c=unit(np.sum([tta(f) for f in g], 0))))
    C = np.stack([t["c"] for t in T]); mu = C.mean(0)
    print(rec, "tracks", len(T), "| length of the shared component:", round(float(np.linalg.norm(mu)), 3))
    for alpha in (0, 0.5, 0.75, 1.0):
        X = C - alpha * mu; X /= np.linalg.norm(X, axis=1, keepdims=True)
        for i, a in enumerate(T):
            for j in range(i + 1, len(T)):
                b = T[j]; clash = bool(a["span"] & b["span"]); r = float(np.mean([a["r"][m] @ b["r"][m] / t for m, t in REF.items()]))
                label = 0 if (clash or r < 0.6) else 1 if r > 1.7 else -1
                res.setdefault((alpha, label), []).append(float(X[i] @ X[j]))
                res.setdefault((alpha, rec, label), []).append(float(X[i] @ X[j]))
for alpha in (0, 0.5, 0.75, 1.0):
    stats(f"pooled, subtract {alpha:.2f} x mean", np.array(res[(alpha, 1)]), np.array(res[(alpha, 0)]))
for rec in sys.argv[1:]:
    for alpha in (0, 1.0):
        if (alpha, rec, 1) in res: stats(f"{rec[4:12]} subtract {alpha:.2f}", np.array(res[(alpha, rec, 1)]), np.array(res[(alpha, rec, 0)]))
