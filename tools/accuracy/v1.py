from acc import *
import numpy as np

def balanced(names, e, cap=6, seed=0):
    """At most `cap` photos per person, so a few celebrities do not dominate."""
    r = np.random.default_rng(seed); by = {}
    for i, n in enumerate(names): by.setdefault(n.rsplit("_", 1)[0], []).append(i)
    keep = sorted(i for v in by.values() for i in (v if len(v) <= cap else r.choice(v, cap, replace=False)))
    return [names[i] for i in keep], e[keep]

def points_pupil(r):
    p = points_app(r)
    if p is None: return None
    g = r["regions"]
    if "leftPupil" not in g or "rightPupil" not in g: return p
    a, b = g["leftPupil"][0], g["rightPupil"][0]
    p[0], p[1] = (a, b) if a[0] < b[0] else (b, a)
    return p

if __name__ == "__main__":
  for sc in ("1", "0.3"):
    n, e = run(sc, points_app, "app"); nf, ef = run(sc, points_app, "app", flip=True)
    assert n == nf
    nb, eb = balanced(n, e); metrics(nb, eb, f"app         {sc}")
    _, efb = balanced(n, ef); metrics(nb, efb, f"flip only   {sc}")
    _, s1 = balanced(n, e + ef); metrics(nb, s1, f"sum raw     {sc}")
    _, s2 = balanced(n, unit(e) + unit(ef)); metrics(nb, s2, f"sum unit    {sc}")
    n2, e2 = run(sc, points_pupil, "pupil"); assert n2 == n
    _, e2b = balanced(n2, e2); metrics(nb, e2b, f"pupil       {sc}")
