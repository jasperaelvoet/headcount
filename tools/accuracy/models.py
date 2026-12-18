"""Compare models on the clips: same-frame faces (different people) and position-linked faces (same person).
Each model is judged at its own LFW threshold for 1 false match in 10,000."""
import numpy as np, json, sys
from qual import spatial_tracks
O = sys.argv[1]
NAMES = ["SFace", "AuraFace", "EdgeFace-XS", "EdgeFace-S", "FaceLiVTv2-XS", "FaceLiVTv2-S", "FaceLiVTv2-M", "FaceLiVTv2-L"]
def lfw_thr(name, far):
    z = np.load(f"{O}/emb_{name}_full.npz"); keys = sorted(z.files); r = np.random.default_rng(0)
    by = {}
    for k in keys: by.setdefault(k.rsplit("_", 1)[0], []).append(k)
    keep = [k for v in by.values() for k in (v if len(v) <= 6 else r.choice(v, 6, replace=False))]
    e = np.stack([z[k] for k in keep]); ids = np.array([k.rsplit("_", 1)[0] for k in keep]); _, inv = np.unique(ids, return_inverse=True)
    s = e @ e.T; iu = np.triu_indices(len(e), 1); same = (inv[:, None] == inv[None, :])[iu]; s = s[iu]
    imp = np.sort(s[~same]); return [float(imp[int(len(imp) * (1 - f))]) for f in far]
def unit(v): return v / max(np.linalg.norm(v), 1e-9)
recs = sys.argv[2:]; G = {m: [] for m in range(8)}; I = {m: [] for m in range(8)}; meta_g, meta_i = [], []
for rec in recs:
    frames = []
    for l in open(f"{rec}/frames.jsonl"):
        fr = json.loads(l)
        for i, f in enumerate(fr["faces"]):
            f["frame"], f["i"] = fr["f"], i
            if "e0" in f:
                for m in range(8): f[f"t{m}"] = unit(unit(np.array(f.pop(f"e{m}"), np.float32)) + unit(np.array(f.pop(f"f{m}"), np.float32)))
        frames.append(fr)
    ok = lambda f: "t0" in f and f["eye"] >= 20
    for t in spatial_tracks(frames):
        t = [f for f in t if ok(f)]
        for i in range(len(t)):
            for j in range(i + 3, len(t), 3):
                for m in range(8): G[m].append(float(t[i][f"t{m}"] @ t[j][f"t{m}"]))
                meta_g.append(rec)
    for fr in frames:
        fs = [f for f in fr["faces"] if ok(f)]
        for i in range(len(fs)):
            for j in range(i + 1, len(fs)):
                for m in range(8): I[m].append(float(fs[i][f"t{m}"] @ fs[j][f"t{m}"]))
                meta_i.append(rec)
meta_i = np.array(meta_i)
print(f"genuine pairs {len(meta_g)}, impostor pairs {len(meta_i)} (eye >= 20 px)")
print(f"{'model':14s} thr1e-4 thr1e-2 | same person: <same  <diff | different people: >=same  >=diff | seminar clip only: >=same >=diff")
for m, name in enumerate(NAMES):
    hi, lo = lfw_thr(name, [1e-4, 1e-2]); g = np.array(G[m]); i = np.array(I[m]); sem = i[meta_i == recs[0]]
    print(f"{name:14s} {hi:.3f}   {lo:.3f}   | {np.mean(g < hi):.4f} {np.mean(g < lo):.4f} | {np.mean(i >= hi):.4f} {np.mean(i >= lo):.4f} | {np.mean(sem >= hi):.4f} {np.mean(sem >= lo):.4f}")
