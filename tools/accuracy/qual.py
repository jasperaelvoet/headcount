"""Which per-face signal tells a trustworthy embedding from a bad one? Labels come for free from the video:
faces linked frame-to-frame by position are the same person; faces in one frame are different people."""
import numpy as np, sys
from gt import load, unit

def spatial_tracks(frames):
    tracks, live = [], []
    for fr in frames:
        live = [t for t in live if fr["f"] - t[-1]["frame"] <= 1]
        used = set()
        for t in list(live):
            px, py, pw, ph = t[-1]["box"]; best = None
            for f in fr["faces"]:
                x, y, w, h = f["box"]
                d = np.hypot(x + w / 2 - px - pw / 2, y + h / 2 - py - ph / 2) / max(w, pw)
                if d < 0.45 and 0.75 < h / ph < 1.33 and id(f) not in used and (best is None or d < best[0]): best = (d, f)
            # ambiguous if another face is also near
            if best: used.add(id(best[1])); t.append(best[1])
        for f in fr["faces"]:
            if id(f) not in used: t = [f]; tracks.append(t); live.append(t)
    return tracks

def collect(recs, key="t"):
    G, I = [], []   # rows: sim, qmin, eyemin, normmin, flipmin
    for rec in recs:
        frames = load(rec)
        for fr in frames:
            for f in fr["faces"]:
                if "e0" not in f: continue
                f["n"] = float(np.linalg.norm(f["e0"])); f["fc"] = float(unit(f["e0"]) @ unit(f["f0"]))
                f["t"] = unit(unit(f["e0"]) + unit(f["f0"])); f["p"] = unit(f["e0"])
        def row(a, b): return (float(a[key] @ b[key]), min(a["q"], b["q"]), min(a["eye"], b["eye"]), min(a["n"], b["n"]), min(a["fc"], b["fc"]))
        for t in spatial_tracks(frames):
            t = [f for f in t if "e0" in f]
            for i in range(len(t)):
                for j in range(i + 3, len(t), 3): G.append(row(t[i], t[j]))   # at least 0.2 s apart
        for fr in frames:
            fs = [f for f in fr["faces"] if "e0" in f]
            for i in range(len(fs)):
                for j in range(i + 1, len(fs)): I.append(row(fs[i], fs[j]))
    return np.array(G), np.array(I)

if __name__ == "__main__":
    recs = sys.argv[1:]
    G, I = collect(recs)
    print("genuine pairs", len(G), "impostor pairs", len(I))
    for name, col, edges in [("vision q", 1, [0, .08, .12, .16, .2, .25, .35, 1]), ("eye px", 2, [0, 14, 20, 28, 40, 60, 999]),
                             ("emb norm", 3, None), ("flip cos", 4, None)]:
        if edges is None: edges = np.quantile(np.r_[G[:, col], I[:, col]], [0, .1, .25, .5, .75, .9, 1]); edges[-1] += 1
        print(f"\n{name}: bin | genuine n, median, <.42, <.32 | impostor n, median, >=.32, >=.42")
        for lo, hi in zip(edges[:-1], edges[1:]):
            g = G[(G[:, col] >= lo) & (G[:, col] < hi), 0]; i = I[(I[:, col] >= lo) & (I[:, col] < hi), 0]
            if len(g) < 5 or len(i) < 5: continue
            print(f"  [{lo:6.2f},{hi:6.2f}) | {len(g):5d} {np.median(g):.2f} {np.mean(g < .42):.3f} {np.mean(g < .32):.3f} | {len(i):5d} {np.median(i):.2f} {np.mean(i >= .32):.3f} {np.mean(i >= .42):.3f}")
