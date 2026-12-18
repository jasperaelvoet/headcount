"""Run the real counter on a recorded clip and review the result with a second opinion from stronger models."""
import json, subprocess, sys, os, numpy as np
from PIL import Image, ImageDraw
from gt2 import load, unit, REF, usable
LAB = os.path.dirname(os.path.abspath(__file__)) + "/../lab/.build/release/lab"

def baseline_gate(f): return f["q"] >= 0.25 and f["eye"] >= 14 and abs(f["yaw"]) <= 50 * np.pi / 180
def plain(f): return unit(f["e0"])
def tta(f): return unit(unit(f["e0"]) + unit(f["f0"]))

def count(rec, frames, gate=baseline_gate, emb=plain, same=0.42, different=0.32, tag="run", extra=None, opts=()):
    out = {"times": [fr["t"] for fr in frames], "frames": []}
    for fr in frames:
        row = []
        for f in fr["faces"]:
            x, y, w, h = f["box"]; s = {"box": [[x, y], [w, h]]}
            if "n" in f and gate(f): s["embedding"] = [round(float(v), 5) for v in emb(f)]; s["quality"] = round(f["n"], 3)
            if extra: s.update(extra(f))
            row.append(s)
        out["frames"].append(row)
    json.dump(out, open(f"{rec}/{tag}.rec.json", "w"))
    r = subprocess.run([LAB, "count", f"{rec}/{tag}.rec.json", f"{rec}/{tag}.out.json", str(same), str(different), *map(str, opts)], capture_output=True, text=True)
    if r.returncode: raise SystemExit(r.stderr[-2000:])
    return json.load(open(f"{rec}/{tag}.out.json"))

def people(frames, res):
    """Final person id -> its sightings, following merges."""
    merged = {int(k): v for k, v in res["merged"].items()}
    def final(p):
        while p in merged: p = merged[p]
        return p
    by = {}
    for fr, st in zip(frames, res["statuses"]):
        for f, (kind, p) in zip(fr["faces"], st):
            if kind in (1, 2): by.setdefault(final(p), []).append(f)
    info = {p["id"]: p for p in res["people"]}
    return by, info

def appearances(fs, gap=1.0):
    runs = [[fs[0]]]
    for f in fs[1:]:
        if f["time"] - runs[-1][-1]["time"] > gap: runs.append([])
        runs[-1].append(f)
    return runs

def rdesc(fs, k=5):
    g = sorted([f for f in fs if usable(f)], key=lambda f: -f["n"])[:k] or sorted([f for f in fs if "n" in f], key=lambda f: -f["n"])[:k]
    return {m: unit(np.sum([f[f"r{m}"] for f in g], 0)) for m in REF} if g else None
def rs(a, b): return float(np.mean([a[m] @ b[m] / t for m, t in REF.items()]))

def review(rec, frames, res, path=None, dup_thr=1.2, split_thr=0.9):
    by, info = people(frames, res)
    rows = [(p, fs) for p, fs in by.items() if p in info and not info[p]["ignored"]]
    rows.sort(key=lambda r: r[1][0]["time"])
    desc = {p: rdesc(fs) for p, fs in rows}; span = {p: set(f["frame"] for f in fs) for p, fs in rows}
    dups, splits = [], []
    for i, (p, _) in enumerate(rows):
        for q, _ in rows[i + 1:]:
            if desc[p] and desc[q] and not (span[p] & span[q]):
                s = rs(desc[p], desc[q])
                if s >= dup_thr: dups.append((round(s, 2), p, q))
    for p, fs in rows:
        ap = [rdesc(a) for a in appearances(fs)]; ap = [a for a in ap if a]
        low = min([rs(a, b) for i, a in enumerate(ap) for b in ap[i + 1:]], default=9)
        if low < split_thr: splits.append((round(low, 2), p))
    counted = [p for p, _ in rows if not info[p]["dup"]]; unsure = [p for p, _ in rows if info[p]["dup"]]
    print(f"{rec}: counted {len(counted)}, to check {len(unsure)} | possible duplicates {sorted(dups, reverse=True)} | possible wrong merges {sorted(splits)}")
    if path:
        cell, per = 96, 10
        im = Image.new("RGB", (110 + per * cell, max(1, len(rows)) * (cell + 4)), "white"); d = ImageDraw.Draw(im)
        for r, (p, fs) in enumerate(rows):
            y = r * (cell + 4); ap = appearances(fs)
            note = f"P{p} {'CHECK~P%d' % info[p]['dup'] if info[p]['dup'] else ''}\n{len(fs)} looks\n{len(ap)} visits"
            note += "".join(f"\ndup? P{b if a == p else a} {s}" for s, a, b in dups if p in (a, b))[:60]
            note += "".join(f"\nmixed? {s}" for s, q in splits if q == p)
            d.text((4, y + 2), note, fill="red" if info[p]["dup"] else "black")
            pick = []
            for a in ap: pick += sorted(a, key=lambda f: -f.get("n", 0))[:max(1, per // len(ap))]
            for c, f in enumerate(pick[:per]):
                im.paste(Image.open(f"{rec}/faces/{f['frame']}_{f['i']}.jpg"), (110 + c * cell, y))
                d.text((112 + c * cell, y + 2), f"{f['time']:.0f}s", fill="yellow")
        im.save(path, quality=88)
    return dict(counted=len(counted), unsure=len(unsure), dups=dups, splits=splits)

if __name__ == "__main__":
    for rec in sys.argv[1:]:
        frames = load(rec); res = count(rec, frames, tag="base"); review(rec, frames, res, f"{rec}/base.jpg")
