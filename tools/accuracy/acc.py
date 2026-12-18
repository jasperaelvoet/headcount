import json, subprocess, sys, os, numpy as np
S = os.path.dirname(os.path.abspath(__file__))
LAB = S + "/../lab/.build/release/lab"
MODEL = S + "/../../App/Resources/FaceEmbedder.mlpackage"
PATHS = dict(l.rstrip("\n").split("\t")[::-1] for l in open(S + "/all.tsv"))
T = np.array([[38.2946, 51.6963], [73.5318, 51.5014], [56.0252, 71.7366], [41.5493, 92.3655], [70.7299, 92.2041]])
TEMPLATE = np.c_[T[:, 0], 112 - T[:, 1]]  # bottom-left origin

def landmarks(scale):
    out = {}
    for l in open(f"{S}/lm_{scale}.jsonl"):
        r = json.loads(l); r["regions"] = {k: np.array(v) for k, v in r["regions"].items()}; out[r["name"]] = r
    return out

def points_app(r):
    """What FaceAligner.points does today."""
    g = r["regions"]
    try:
        a, b = g["leftEye"].mean(0), g["rightEye"].mean(0)
        crest, lips = g["noseCrest"], g["outerLips"]
    except KeyError: return None
    if len(lips) <= 3: return None
    left, right = (a, b) if a[0] < b[0] else (b, a)
    axis = right - left; al = lips @ axis
    mid = (left + right) / 2
    tip = crest[np.argmax(np.hypot(*(crest - mid).T))]
    return np.array([left, right, tip, lips[al.argmin()], lips[al.argmax()]])

def similarity(src, dst=TEMPLATE):
    ms, md = src.mean(0), dst.mean(0); s, d = src - ms, dst - md
    norm = (s ** 2).sum()
    a = (s * d).sum() / norm; b = (s[:, 0] * d[:, 1] - s[:, 1] * d[:, 0]).sum() / norm
    return a, b, md[0] - (a * ms[0] - b * ms[1]), md[1] - (b * ms[0] + a * ms[1])

def embed(rows, tag, procs=10):
    """rows: list of (name, scale, a, b, tx, ty, flip). Returns raw float32 [n,128]."""
    n = len(rows); chunks = [rows[i::procs] for i in range(procs)]; ps = []
    for i, c in enumerate(chunks):
        with open(f"{S}/tmp_{tag}_{i}.tsv", "w") as f:
            for r in c: f.write("\t".join([PATHS[r[0]], str(r[1])] + [repr(float(x)) for x in r[2:6]] + [str(int(r[6]))]) + "\n")
        ps.append(subprocess.Popen([LAB, "embed", MODEL, f"{S}/tmp_{tag}_{i}.tsv", f"{S}/tmp_{tag}_{i}.f32"], stderr=subprocess.DEVNULL))
    for p in ps: p.wait()
    out = np.zeros((n, 128), np.float32)
    for i in range(procs):
        out[i::procs] = np.fromfile(f"{S}/tmp_{tag}_{i}.f32", np.float32).reshape(-1, 128)
        os.remove(f"{S}/tmp_{tag}_{i}.tsv"); os.remove(f"{S}/tmp_{tag}_{i}.f32")
    return out

def run(scale, pointfn, tag, template=TEMPLATE, flip=False, cache=True):
    """Embeddings for every LFW image under one alignment variant. Returns names, raw embeddings."""
    f = f"{S}/emb_{tag}_{scale}{'_flip' if flip else ''}.npz"
    if cache and os.path.exists(f):
        z = np.load(f); return list(z["names"]), z["e"]
    lm = landmarks(scale); rows = []
    for name, r in lm.items():
        p = pointfn(r)
        if p is None: continue
        rows.append((name, scale, *similarity(p, template), flip))
    e = embed(rows, tag); names = [r[0] for r in rows]
    np.savez(f, names=np.array(names), e=e); return names, e

def unit(e): return e / np.maximum(np.linalg.norm(e, axis=1, keepdims=True), 1e-9)

def metrics(names, e, label=""):
    e = unit(e.astype(np.float32)); ids = np.array([n.rsplit("_", 1)[0] for n in names])
    _, inv = np.unique(ids, return_inverse=True)
    s = e @ e.T; same = inv[:, None] == inv[None, :]; iu = np.triu_indices(len(e), 1)
    s, same = s[iu], same[iu]; gen, imp = s[same], np.sort(s[~same])
    out = {"n": len(e), "gen": len(gen)}
    for far in (1e-3, 1e-4, 1e-5):
        t = imp[int(len(imp) * (1 - far))]; out[f"thr@{far:g}"] = round(float(t), 3); out[f"tar@{far:g}"] = round(float((gen > t).mean()), 4)
    out["gen<.32"] = round(float((gen < .32).mean()), 4); out["gen<.42"] = round(float((gen < .42).mean()), 4)
    print(label, json.dumps(out), flush=True); return out

if __name__ == "__main__":
    for sc in ("1", "0.5", "0.3"):
        n, e = run(sc, points_app, "app"); metrics(n, e, f"app scale {sc}")
