# /// script
# requires-python = ">=3.11,<3.12"
# dependencies = ["torch==2.5.0", "coremltools==8.3.0", "onnx==1.16.2", "onnx2torch==1.5.15", "numpy<2", "setuptools<80", "pillow", "timm==1.0.12", "scikit-learn"]
# ///
"""Benchmark face-embedding candidates as Core ML models on crops aligned by the app's own code.

usage: uv run tools/bench_models.py <scratch dir>
Expects weights/, nets/facelivtv2.py, model/sface.onnx, crops/{full,small}, lfw/pairs.txt in the scratch dir.
"""
import json, pathlib, sys, time, warnings
warnings.filterwarnings("ignore")
import numpy as np, onnx, timm, torch, coremltools as ct
from onnx2torch import convert
from PIL import Image

S = pathlib.Path(sys.argv[1]); sys.path.insert(0, str(S / "nets"))
import facelivtv2 as flv

class Norm(torch.nn.Module):
    """0...255 in, (x-127.5)/127.5 to the network."""
    def __init__(s, net): super().__init__(); s.net = net
    def forward(s, x): return s.net((x - 127.5) / 127.5)

class LowRank(torch.nn.Module):
    def __init__(s, i, o, r, bias):
        super().__init__(); rank = max(2, int(min(i, o) * r))
        s.linear1 = torch.nn.Linear(i, rank, bias=False); s.linear2 = torch.nn.Linear(rank, o, bias=bias)
    def forward(s, x): return s.linear2(s.linear1(x))

def lowrank(m, r):
    for n, c in m.named_children():
        if isinstance(c, torch.nn.Linear) and "head" not in n: setattr(m, n, LowRank(c.in_features, c.out_features, r, c.bias is not None))
        else: lowrank(c, r)
    return m

def load(net, f):
    sd = torch.load(S / "weights" / f, map_location="cpu", weights_only=True)
    sd = sd.get("state_dict", sd)
    net.load_state_dict({k.removeprefix("module."): v for k, v in sd.items()}, strict=True)
    return net

def edge(arch, r, f):
    w = torch.nn.Module(); w.model = timm.create_model(arch); w.model.reset_classifier(512); lowrank(w, r)
    return Norm(load(w, f).model)

def livt(size):
    net = load(getattr(flv, f"facelivtv2_{size}")(), f"facelivtv2-{size}.pt").eval()
    return Norm(flv.reparameterize(net))

MODELS = {
    "SFace": lambda: convert(onnx.load(S / "model/sface.onnx")),
    "AuraFace": lambda: Norm(convert(onnx.load(S / "weights/auraface.onnx"))),
    "EdgeFace-XS": lambda: edge("edgenext_x_small", 0.6, "edgeface_xs.pt"),
    "EdgeFace-S": lambda: edge("edgenext_small", 0.5, "edgeface_s.pt"),
    "FaceLiVTv2-XS": lambda: livt("xs"), "FaceLiVTv2-S": lambda: livt("s"),
    "FaceLiVTv2-M": lambda: livt("m"), "FaceLiVTv2-L": lambda: livt("l"),
}

def build(name):
    p = S / "coreml" / f"{name}.mlpackage"; p.parent.mkdir(exist_ok=True)
    if p.exists(): return p
    if name == "AuraFace-8bit":
        import coremltools.optimize.coreml as cto
        cfg = cto.OptimizationConfig(cto.OpLinearQuantizerConfig(mode="linear_symmetric"))
        cto.linear_quantize_weights(ct.models.MLModel(str(S / "coreml/AuraFace.mlpackage")), cfg).save(str(p)); return p
    net = MODELS[name]().eval(); x = torch.randint(0, 256, (1, 3, 112, 112)).float()
    with torch.no_grad(): tr = torch.jit.trace(net, x)
    ct.convert(tr, inputs=[ct.ImageType(name="face", shape=x.shape, color_layout=ct.colorlayout.RGB)], outputs=[ct.TensorType(name="embedding")],
               minimum_deployment_target=ct.target.iOS17, compute_precision=ct.precision.FLOAT16).save(str(p))
    return p

def embed(ml, folder):
    cache = {}
    for f in sorted(folder.glob("*.png")):
        e = ml.predict({"face": Image.open(f).convert("RGB")})["embedding"].ravel().astype(np.float32)
        cache[f.stem] = e / np.linalg.norm(e)
    return cache

def lfw(emb):
    s, y = [], []
    for l in (S / "lfw/pairs.txt").read_text().splitlines()[1:]:
        p = l.split("\t")
        a, b = (f"{p[0]}_{int(p[1]):04d}", f"{p[0]}_{int(p[2]):04d}") if len(p) == 3 else (f"{p[0]}_{int(p[1]):04d}", f"{p[2]}_{int(p[3]):04d}")
        s.append(emb[a] @ emb[b] if a in emb and b in emb else np.nan); y.append(len(p) == 3)
    s, y = np.array(s), np.array(y); folds = np.arange(len(s)) // 600; acc = []
    grid = np.linspace(-.2, .9, 441)
    for k in range(10):  # standard 10-fold protocol; unaligned pairs count as errors
        tr, te = folds != k, folds == k
        t = grid[np.argmax([((s[tr] > g) == y[tr]).mean() for g in grid])]
        acc.append(np.where(np.isnan(s[te]), False, (s[te] > t) == y[te]).mean())
    ok = ~np.isnan(s); thr = np.quantile(s[ok & ~y], .999)
    return float(np.mean(acc)), float((s[ok & y] > thr).mean())

def headcount(emb, people=30, looks=4, events=300):
    """Bus simulation: `people` strangers, each seen on `looks` separate occasions in random order, greedily clustered.
    Threshold tuned on one half of the identities and scored on the other half."""
    ids = {}
    for k in emb: ids.setdefault(k.rsplit("_", 1)[0], []).append(k)
    names = sorted(n for n, v in ids.items() if len(v) >= looks)
    rng = np.random.default_rng(7); rng.shuffle(names); half = len(names) // 2
    def run(pool, thr, n, seed):
        r = np.random.default_rng(seed); errs = []
        for _ in range(n):
            seen = [k for p in r.choice(pool, people, replace=False) for k in r.choice(ids[p], looks, replace=False)]
            r.shuffle(seen); groups = []
            for k in seen:
                best = max(((max(emb[k] @ g for g in grp), i) for i, grp in enumerate(groups)), default=(-1, 0))
                if best[0] > thr: groups[best[1]].append(emb[k])
                else: groups.append([emb[k]])
            errs.append(len(groups) - people)
        return np.array(errs)
    grid = np.arange(.1, .7, .02)
    thr = float(grid[np.argmin([np.abs(run(names[:half], t, 40, 1)).mean() for t in grid])])
    e = run(names[half:], thr, events, 2)
    return dict(threshold=round(thr, 2), mae=float(np.abs(e).mean()), exact=float((e == 0).mean()), over=float((e > 0).mean()), under=float((e < 0).mean()))

def latency(p):
    out = {}; img = Image.fromarray(np.random.randint(0, 256, (112, 112, 3), np.uint8))
    for n, u in dict(cpu=ct.ComputeUnit.CPU_ONLY, ane=ct.ComputeUnit.CPU_AND_NE).items():
        ml = ct.models.MLModel(str(p), compute_units=u)
        for _ in range(30): ml.predict({"face": img})
        t = []
        for _ in range(300): a = time.perf_counter(); ml.predict({"face": img}); t.append((time.perf_counter() - a) * 1e3)
        out[n] = [round(float(np.median(t)), 2), round(float(np.quantile(t, .95)), 2)]
    return out

if __name__ == "__main__":
    res = {}
    for name in [*MODELS, "AuraFace-8bit"]:
        try:
            p = build(name); r = dict(mb=round(sum(f.stat().st_size for f in p.rglob("*") if f.is_file()) / 1e6, 1), ms=latency(p))
            ml = ct.models.MLModel(str(p))
            for res_name in ("full", "small"):
                e = embed(ml, S / "crops" / res_name); np.savez(S / f"emb_{name}_{res_name}.npz", **e)
                acc, tar = lfw(e); r[res_name] = dict(lfw=round(acc, 4), tar_1e3=round(tar, 4), count=headcount(e))
            res[name] = r
        except Exception as ex: res[name] = dict(error=repr(ex)[:400])
        print(name, json.dumps(res[name]), flush=True)
        (S / "bench.json").write_text(json.dumps(res, indent=1))
