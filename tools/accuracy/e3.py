from ev import *
import numpy as np, sys, subprocess, json
OLD = os.path.dirname(os.path.abspath(__file__)) + "/../lab_old/.build/release/lab"
gate = lambda f: f["n"] >= 9 and f["eye"] >= 14 and abs(f["yaw"]) <= 50 * np.pi / 180
def count_old(rec, frames):
    import ev
    lab, ev.LAB = ev.LAB, OLD
    try: return count(rec, frames, tag="old")
    finally: ev.LAB = lab
for rec in sys.argv[1:]:
    frames = load(rec)
    n = sum(len(fr["faces"]) for fr in frames)
    print(f"-- {rec}: {n} faces"); print("  old:", end=" "); review(rec, frames, count_old(rec, frames), f"{rec}/old.jpg")
    print("  new:", end=" "); review(rec, frames, count(rec, frames, gate=gate, emb=tta, same=0.45, different=0.30, tag="new"), f"{rec}/new.jpg")
