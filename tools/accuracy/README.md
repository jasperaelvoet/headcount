# Accuracy lab

Scratch tools behind the numbers in the main README. Paths at the top of the Python files point at a scratch folder: edit before running.

    cd lab && swift build -c release

- `lab landmarks` / `lab embed`: Vision landmarks and SFace vectors for image files (LFW). Driven by `acc.py` (alignment variants, mirror averaging; `v1.py` balances LFW to 6 photos a person).
- `scan.py`: bus scans simulated from LFW, run through the real `HeadCounter` with `lab count`.
- `lab video <video> <fps> <scale> <outdir> <model>...`: every face in every sampled frame, with the raw vectors of each model for the face and its mirror image.
- `qual.py`: which per-face signal predicts a bad vector. Labels are free: faces linked by position are one person, faces in one frame are different people.
- `models.py`, `sep2.py`: the same question per model, and with the scan's average subtracted.
- `ev.py`, `e3.py`: run the counter on a recorded clip and draw one row of faces per counted person. `gt2.py` gives the second opinion (EdgeFace-S, FaceLiVTv2-M and -L together). The old-counter column needs a checkout of the code before the centring change.
- `lab scan <model> <video> <fps> [scale]`: the app's own engine and counter over a video, end to end.

Clips, by YouTube id. Tuned on: yAaVYJkAIF4, FAT02kCncNM, uFa1eAt5_8g, q-5AXHJJE5s. Held out: Bgs5dgTDA64, reLOuIoWgp0, u4WeaigvVy4, wrGS5jPYmFc, Cq41URAwxw4, Pr4aM7exskE.
