"""Simulated bus scans built from LFW: N strangers in a row, the camera sweeps there and back, and every visit shows a
different photo of the person (harder than real life, where both visits are seconds apart). Runs the real counter."""
import json, subprocess, sys, os, numpy as np
from concurrent.futures import ThreadPoolExecutor
from acc import *
NEW = S + "/../lab/.build/release/lab"; OLD = S + "/../lab_old/.build/release/lab"
SCALES = ("1", "0.5", "0.3")

def data():
    D = {}
    for sc in SCALES:
        n, e = run(sc, points_app, "app"); nf, ef = run(sc, points_app, "app", flip=True); assert n == nf
        lm = landmarks(sc)
        for i, name in enumerate(n):
            r = lm[name]; p = points_app(r); eye = float(np.hypot(*(p[1] - p[0])))
            norm = float(np.linalg.norm(e[i]))
            D[(name, sc)] = dict(plain=unit(e[i:i + 1])[0], tta=unit(unit(e[i:i + 1]) + unit(ef[i:i + 1]))[0], norm=norm, eye=eye, q=r["quality"], yaw=abs(r["yaw"]))
    return D

def trial(D, by, rng, people=30, visits=2, mode="new", easy=False):
    ids = rng.choice([k for k, v in by.items() if len(v) >= visits], people, replace=False)
    photos = {i: (rng.choice(by[i], visits, replace=False) if not easy else [rng.choice(by[i])] * visits) for i in ids}
    frames, truth, times = [], [], []; t = 0.0
    for v in range(visits):
        order = range(people) if v % 2 == 0 else range(people - 1, -1, -1)
        cs = np.arange(-2.0, people + 2.0, 0.25); cs = cs if v % 2 == 0 else cs[::-1]
        for c in cs:
            row, tr = [], []
            for k in range(people):
                x = (k - c + 2) / 4
                if not 0.02 < x < 0.98: continue
                sc = rng.choice(SCALES, p=(0.4, 0.4, 0.2)); d = D.get((photos[ids[k]][v], sc))
                s = {"box": [[x - 0.06, 0.4], [0.12, 0.12]]}
                if d is not None and d["yaw"] <= 0.873:
                    if mode == "old" and d["q"] >= 0.25 and d["eye"] >= 14: s["embedding"] = [round(float(z), 5) for z in d["plain"]]
                    if mode == "new" and d["norm"] >= 9 and d["eye"] >= 14: s["embedding"] = [round(float(z), 5) for z in d["tta"]]; s["quality"] = round(d["norm"], 3)
                row.append(s); tr.append(k)
            frames.append(row); truth.append(tr); times.append(t); t += 0.1
        t += 3
    return dict(times=times, frames=frames), truth

def score(res, truth, people):
    merged = {int(k): v for k, v in res["merged"].items()}
    def final(p):
        while p in merged: p = merged[p]
        return p
    owners = {}
    for st, tr in zip(res["statuses"], truth):
        for (kind, p), k in zip(st, tr):
            if kind in (1, 2): owners.setdefault(final(p), {}).setdefault(k, 0); owners[final(p)][k] += 1
    info = {p["id"]: p for p in res["people"]}
    counted = [p for p in owners if p in info and not info[p]["dup"]]; flagged = [p for p in owners if p in info and info[p]["dup"]]
    main = {p: max(o, key=o.get) for p, o in owners.items()}
    mixed = sum(1 for p, o in owners.items() if sum(1 for k, c in o.items() if c >= 3) > 1)
    cg = [main[p] for p in counted]; dup = len(cg) - len(set(cg))
    new_flags = sum(1 for p in flagged if main[p] not in set(cg)); 
    covered = set(cg) | {main[p] for p in flagged}
    return dict(count=res["counted"], flags=len(flagged), dup=dup, mixed=mixed, good_flags=len(flagged) - new_flags, after=len(covered), n=people)

def experiment(D, by, name, mode, lab, args, trials=150, people=30, seed=1, easy=False):
    os.makedirs(S + "/scan_tmp", exist_ok=True)
    def one(i):
        rng = np.random.default_rng(seed * 1000 + i); rec, truth = trial(D, by, rng, people, mode=mode, easy=easy)
        tag = name.replace("/", "-").replace(" ", "_"); a, b = f"{S}/scan_tmp/{tag}_{i}.json", f"{S}/scan_tmp/{tag}_{i}.out.json"
        json.dump(rec, open(a, "w")); subprocess.run([lab, "count", a, b, *map(str, args)], capture_output=True, check=True)
        r = score(json.load(open(b)), truth, people); os.remove(a); os.remove(b); return r
    with ThreadPoolExecutor(10) as ex: R = list(ex.map(one, range(trials)))
    g = lambda k: np.array([r[k] for r in R])
    print(f"{name:28s} exact before check {np.mean(g('count') == people):.2f} | double-counted people/scan {g('dup').mean():.2f} (scans with any {np.mean(g('dup') > 0):.2f}) | "
          f"wrongly merged/scan {g('mixed').mean():.2f} | to check/scan {g('flags').mean():.1f} (of which real duplicates {g('good_flags').mean():.1f}) | "
          f"exact after a correct check {np.mean((g('after') == people) & (g('dup') == 0) ):.2f} | people never found {np.mean(people - g('after')):.2f}", flush=True)

if __name__ == "__main__":
    D = data(); by = {}
    for (name, sc) in D:
        if sc == "1": by.setdefault(name.rsplit("_", 1)[0], []).append(name)
    which = sys.argv[1]
    if which == "easy":
        experiment(D, by, "old easy", "old", OLD, (0.42, 0.32), easy=True)
        for same, diff in [(0.42, 0.32), (0.45, 0.30), (0.45, 0.28), (0.45, 0.26)]: experiment(D, by, f"new easy {same}/{diff}", "new", NEW, (same, diff), easy=True)
    if which == "hard":
        for same, diff in [(0.45, 0.30), (0.45, 0.28), (0.48, 0.28)]: experiment(D, by, f"new {same}/{diff}", "new", NEW, (same, diff), trials=300)
    if which == "knobs":
        for label, extra in [("k=2", (2,)), ("k=8", (8,)), ("minLooks 5", (4, 1, 1, 5)), ("template 3", (4, 1, 1, 3, 10, 3)), ("template 10", (4, 1, 1, 3, 10, 10)), ("no scan centre", (4, 0, 1))]:
            experiment(D, by, f"new .45/.28 {label}", "new", NEW, (0.45, 0.28, *extra), trials=300)
