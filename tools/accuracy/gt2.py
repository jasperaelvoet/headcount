"""Ground truth proposals from an ensemble of the strongest models, for review by eye."""
import json, sys, os, pickle, numpy as np
from PIL import Image, ImageDraw
REF = {3: 0.408, 6: 0.209, 7: 0.206}     # EdgeFace-S, FaceLiVTv2-M, FaceLiVTv2-L with their LFW 1e-4 thresholds
def unit(v): return v / max(np.linalg.norm(v), 1e-9)

def load(rec):
    cache = f"{rec}/frames.pkl"
    if os.path.exists(cache): return pickle.load(open(cache, "rb"))
    frames = []
    for l in open(f"{rec}/frames.jsonl"):
        fr = json.loads(l)
        for i, f in enumerate(fr["faces"]):
            f["frame"], f["i"], f["time"] = fr["f"], i, fr["t"]
            if "e0" in f:
                f["n"] = float(np.linalg.norm(f["e0"])); f["fc"] = float(unit(np.array(f["e0"])) @ unit(np.array(f["f0"])))
                for m in range(8):
                    e, fl = np.array(f.pop(f"e{m}"), np.float32), np.array(f.pop(f"f{m}"), np.float32)
                    if m == 0: f["e0"], f["f0"] = e, fl
                    if m in REF: f[f"r{m}"] = unit(unit(e) + unit(fl))
        frames.append(fr)
    pickle.dump(frames, open(cache, "wb")); return frames

def rsim(a, b): return float(np.mean([a[f"r{m}"] @ b[f"r{m}"] / t for m, t in REF.items()]))
def usable(f): return "n" in f and f["eye"] >= 20 and f["n"] >= 9

def tracklets(frames, timeout=0.5):
    tracks, live = [], []
    for fr in frames:
        t_now = fr["t"]; live = [t for t in live if t_now - t[-1]["time"] <= timeout]
        pairs = []
        for f in fr["faces"]:
            x, y, w, h = f["box"]
            for t in live:
                if t[-1]["frame"] == fr["f"]: continue
                px, py, pw, ph = t[-1]["box"]
                d = np.hypot(x + w / 2 - px - pw / 2, y + h / 2 - py - ph / 2) / max(w, pw, h, ph)
                if d > 1.2 or not 0.5 < h / ph < 2: continue
                score = 1 - d / 1.2
                prev = [g for g in t[-6:] if "n" in g]
                if "n" in f and prev:
                    s = max(rsim(f, g) for g in prev)
                    if s < 0.9: continue
                    score += min(s, 3) / 3
                elif d > 0.5: continue
                pairs.append((score, f, t))
        usedf, usedt = set(), set()
        for score, f, t in sorted(pairs, key=lambda p: -p[0]):
            if id(f) in usedf or id(t) in usedt: continue
            usedf.add(id(f)); usedt.add(id(t)); t.append(f)
        for f in fr["faces"]:
            if id(f) not in usedf: t = [f]; tracks.append(t); live.append(t)
    return tracks

def best_faces(t, k=5): return sorted([f for f in t if usable(f)], key=lambda f: -f["n"])[:k]

def propose(frames, stop=1.5):
    tracks = tracklets(frames)
    ident = [i for i, t in enumerate(tracks) if best_faces(t)]
    desc = {i: {m: unit(np.sum([f[f"r{m}"] for f in best_faces(tracks[i])], 0)) for m in REF} for i in ident}
    spans = {i: set(f["frame"] for f in tracks[i]) for i in ident}
    def tsim(i, j): return float(np.mean([desc[i][m] @ desc[j][m] / t for m, t in REF.items()]))
    groups = [[i] for i in ident]
    def gsim(a, b): return float(np.mean([tsim(i, j) for i in a for j in b]))
    def clash(a, b): return any(spans[i] & spans[j] for i in a for j in b)
    while True:
        best = (stop, None)
        for x in range(len(groups)):
            for y in range(x + 1, len(groups)):
                if not clash(groups[x], groups[y]):
                    s = gsim(groups[x], groups[y])
                    if s > best[0]: best = (s, (x, y))
        if best[1] is None: break
        x, y = best[1]; groups[x] += groups.pop(y)
    # order so look-alike clusters sit next to each other
    order = [0]; left = set(range(1, len(groups)))
    while left:
        n = max(left, key=lambda j: gsim(groups[order[-1]], groups[j])); order.append(n); left.remove(n)
    groups = [groups[i] for i in order]
    near = []
    for x, g in enumerate(groups):
        others = [(gsim(g, h), y, clash(g, h)) for y, h in enumerate(groups) if y != x]
        near.append(sorted(others, reverse=True)[:2])
    return tracks, groups, near

def sheet(rec, tracks, groups, near, start, path, per=10):
    cell = 96; im = Image.new("RGB", (110 + per * cell, len(groups) * (cell + 4)), "white"); d = ImageDraw.Draw(im)
    for r, g in enumerate(groups):
        y = r * (cell + 4)
        d.text((4, y + 4), f"#{start + r}  {len(g)} tr\n" + "\n".join(f"~#{j} {s:.1f}{'x' if c else ''}" for s, j, c in near[r]), fill="black")
        faces = []
        for ti in g: faces += [(ti, f) for f in best_faces(tracks[ti], max(1, per // len(g)))]
        for c, (ti, f) in enumerate(faces[:per]):
            im.paste(Image.open(f"{rec}/faces/{f['frame']}_{f['i']}.jpg"), (110 + c * cell, y))
            d.text((112 + c * cell, y + 2), f"t{ti}", fill="yellow")
    im.save(path, quality=88)

if __name__ == "__main__":
    rec = sys.argv[1]; frames = load(rec); tracks, groups, near = propose(frames, float(sys.argv[2]) if len(sys.argv) > 2 else 1.5)
    n = sum(len(f["faces"]) for f in frames); u = sum(usable(f) for fr in frames for f in fr["faces"])
    print(f"{rec}: faces {n}, usable {u}, tracklets {len(tracks)}, identifiable {sum(len(g) for g in groups)}, clusters {len(groups)}")
    json.dump({"groups": groups}, open(f"{rec}/proposal.json", "w"))
    for f in os.listdir(rec):
        if f.startswith("sheet_"): os.remove(f"{rec}/{f}")
    for k in range(0, len(groups), 12): sheet(rec, tracks, groups[k:k + 12], near[k:k + 12], k, f"{rec}/sheet_{k // 12}.jpg")
