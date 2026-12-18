# Count Off

**Group head counter for iPhone.** Type how many people you expect, sweep the camera across the group and Count Off
counts every face once, on the device. Faces live in memory only and are gone when you tap Finish.

[Download on the App Store](https://apps.apple.com/app/id6846535187) · [Website](https://jasperaelvoet.github.io/headcount/) · [Privacy policy](https://jasperaelvoet.github.io/headcount/privacy.html) · [Support](https://jasperaelvoet.github.io/headcount/support.html)

![Count Off: everyone here, every face counted once, you decide, everyone is here](docs/store.jpg)

Free, no ads, no account, no network. This repository is the whole product: the app, the website, the tools that
measured accuracy, privacy and smoothness, and the store material.

Sold as "Count Off: Group Head Counter". The Xcode project, the bundle ID, the Swift package and this repository keep
the working name HeadCount.

## What is where

| | |
|---|---|
| `App/` | The iPhone app (SwiftUI, Swift 6, iOS 26). `project.yml` describes the Xcode project. |
| `HeadCountCore/` | Swift package with the counting itself (`HeadCounter`, `FaceEngine`) and its tests. Runs on a Mac too. |
| `site/` | The website, plain HTML and CSS. Every push to `main` that touches it is published by `.github/workflows/site.yml`. |
| `tools/` | Measuring: `accuracy/` (real footage and LFW), `privacy/` (sockets, files, memory), `perf/` (frame rate on a phone), `record/` (films the app on a phone), model benchmark and conversion. |
| `marketing/` | Icon drawing (`brand3/draw.swift`), store screenshots and the scripts that make them, store text (`store/`). |
| `docs/` | Pictures used in this file. |

## Run it

    xcodegen generate && open HeadCount.xcodeproj

Needs Xcode 27 and [xcodegen](https://github.com/yonaskolb/XcodeGen). Set your own team and bundle ID in `project.yml`
(`DEVELOPMENT_TEAM`, `PRODUCT_BUNDLE_IDENTIFIER`), then run on an iPhone (iOS 26+). The counting package tests run on a Mac:
`cd HeadCountCore && swift test`.

The simulator has no camera and Vision's face landmarks do not work there, so replay a photo instead:

    cd HeadCountCore && swift build -c release --product simulate
    .build/release/simulate ../App/Resources/FaceEmbedder.mlpackage photo.jpg 0.45 0.30 2 10 0 9 rec.json sheet.png
    # launch arguments: -demoImage <photo.jpg> -demoRecording <rec.json>

## The intro

Before the first count the app shows four moving pictures (`App/IntroView.swift`): a phone sweeping over a drawn group,
the "same person?" question, the result, and the faces being erased. The question mark on Start opens them again.
They are drawings in a frame with none of the app's own controls: a playable copy of the scan screen was tried and
looked like a scan that had really started. `-introSeen YES` skips it; a `-demoImage` or `-demoStart` launch never shows it.

## Recording the app on a phone

`tools/record/record.sh <device id>` records the whole app on a real iPhone that nobody is holding. A UI test
(`tools/record/Recorder`) taps through the intro, types the number, scans, answers and finishes, and Xcode records the
phone's screen meanwhile. In place of the lens a debug build plays `tools/record/class.mp4` (`-demoVideo`), a free
stock clip of six people, and counts it live with the real engine. App Review asks for such a recording. The clip is
not in this repository; the header of `record.sh` says where it comes from and how to cut it.

## How it counts

1. Apple Vision finds faces and landmarks. The camera runs at 4K, so a face at the back of the bus still has enough pixels, and steps down to 1080p by itself on a phone that cannot keep up.
2. SFace (Core ML) turns each face and its mirror image into a 128-number vector; the two are averaged. The length of the raw vector is the model's own confidence: faces under 9 (blurred, tiny, half hidden) are not identified. Profiles and faces under 14 px between the eyes are skipped too.
3. `HeadCounter` tracks faces between frames and judges each by the average of its five best looks. It compares that with everyone seen so far, after subtracting the average face of this scan: same person, new person, or unsure. Unsure faces are never counted; the teacher decides. Two faces in one frame are never merged automatically, and an "unsure" between two people answers itself the moment both are in one frame. A removed face stays removed on the next sweep.

## Accuracy

What decides accuracy on real footage is not the model benchmark below. Two things were found by running the app's pipeline over YouTube clips of classes, choirs and buses (`tools/accuracy`):

- **Faces in one scan look alike to the model.** Same camera, light and blur, and a class of children of one age: two different people in one frame score "same person" about 4% of the time, where the LFW calibration promises 0.01%. A stronger model does not fix it (1.4 to 4% for all eight in the table). Subtracting the scan's own average face does: the 99.9th percentile of different-people scores drops from 0.54 to 0.36 while same-person scores stay above 0.47.
- **Vision's capture quality is the wrong gate.** At 0.25 it threw away 88% of the faces in the clips. The embedding's own length keeps 69% and lets through fewer than 1 bad look in 100.

| | before | now |
|---|---|---|
| People found in 10 clips (counted + to check) | 43 + 7 | 140 + 7 |
| Seminar room, about 29 identifiable people | 2 | 25 + 4 to check |
| Kindergarten class | 0 | 16 + 1 to check |
| Group photo of 44, swept twice | 37 + 7 to check | 43 + 1 to check |
| Same photo with motion blur | 0 | 31 + 10 to check |
| LFW bus simulation, 30 strangers, a different photo on the way back: exact after the check | 7% | 82% |
| ...wrongly merged people per scan | 2.0 | 0.08 |
| ...double-counted people per scan | 0.19 | 0.19 |
| LFW bus simulation, same photo on the way back: exact after the check | 0% | 99% |

The clips have no ground truth. Each counted person was drawn as a row of faces and cross-checked by three stronger models; four clips were also checked by eye, with no wrong merge found and two possible double counts in about 80 people. Not measured: the live camera of a phone, and 4K against 1080p (halving the clips' resolution lost 15 of 104 people, which is the reason for 4K).

## Privacy, checked

The two promises (everything on the device, nothing left after Finish) are measured, not assumed.

**The shipped binary** links no networking code at all: no URLSession, CFNetwork, Network framework or sockets, and it
contains no URL. Its only stored value is the number of people expected. Check any archive with:

    nm -u HeadCount.app/HeadCount | grep -iE "URLSession|CFNetwork|nw_|_socket$|_connect$|getaddrinfo"   # prints nothing
    strings -a HeadCount.app/HeadCount | grep -iE "https?://"                                             # prints nothing

**A whole count under watch**, in the simulator, with `tools/privacy/watch.sh` (it samples the app's sockets, traffic,
data folder and heap from the Mac while you drive the app):

| | Result on 2026-12-13, 44-person replay |
|---|---|
| Network sockets opened, bytes sent or received | 0 in 300 checks, 0 bytes |
| Files written | only Core ML's compiled-model cache, and the expected number in preferences |
| Picture iOS saves for the app switcher, taken with 44 faces on screen | the "Faces hidden" cover |
| After Finish or Discard: people, face vectors, face engine | 0 left (300 vectors before) |
| After Finish or Discard: portraits | every one blanked (44 of 44) |

What the test found, and why `ScanModel.erase()` and `PortraitVault` exist: setting the scan to nil used to be the
erasing. SwiftUI keeps the last value of a state, and a closed screen's pictures, until some later touch, so the whole
count stayed in memory behind the Start screen. Now closing the screen empties the model itself, and the portraits
live in memory the app owns and are overwritten with zeros, so whatever still refers to one refers to an empty square.

Not covered: the simulator has no camera, so the capture path itself ran only on the phone, and freed memory other
than the portraits is released, not overwritten.

## Smoothness

The interface runs at the display's full rate, 120 frames a second on a ProMotion iPhone, and the camera picture at 60.
Measured on an iPhone Duo during a replayed 44-person scan (`tools/perf/meter.sh`, main-thread frames):

| | before | now |
|---|---|---|
| Frames a second during the scan | 62 | 120 |
| Redraws of the face markers a second | 67 | 120 |
| Worst gap between two frames | 17–25 ms | 8 ms |
| Camera picture | 4K at 30 | 4K at 60 (faces are still looked for 30 times a second) |

What it took:

- `CADisableMinimumFrameDurationOnPhone` in Info.plist. Without it an iPhone caps every app at 60.
- `EveryFrame` instead of `TimelineView(.animation)`, which ticks at about 60. `Pace` holds the display at its fastest
  for a moment after every touch and change of screen; left alone it drops to 80 during SwiftUI animations.
- A camera frame redraws nothing but the markers: `ScanModel` publishes the count only when the roster changes.
- The circle between Start and the scan (`Curtain`) is moved by Core Animation, and the scan screen is built out of
  sight while it grows. Building it holds the main thread for about 45 ms, which used to freeze the circle.
- The count rolls once at a time. Six people counted in one moment started six rolls of 128 pt digits on top of
  each other, which cost more than a display refresh each.
- Camera set-up, zoom, light and stop run on their own queue, never on the main thread.

Still there: changing between Scan, Check and Result holds the main thread for 25–50 ms at the first frame, while
the next screen is built.

## Model benchmark

LFW faces aligned by the app's own code, Core ML, Apple M5 Pro Neural Engine. "Exact count" simulates 30 strangers seen 4 times each from different photos, clustered with no tracking and no human check, so it is harsher than a real scan.

| Model | LFW | Exact count | Exact count, small faces | ms/face | MB | Weights |
|---|---|---|---|---|---|---|
| **SFace** (used) | 99.43% | 60% | 42% | 0.60 | 19 | Apache-2.0 |
| AuraFace | 99.27% | 36% | 31% | 1.83 | 131 | Apache-2.0 |
| EdgeFace-XS | 99.68% | 69% | 53% | 0.27 | 4 | CC BY-NC-SA |
| EdgeFace-S | 99.70% | 77% | 58% | 0.32 | 8 | CC BY-NC-SA |
| FaceLiVTv2-XS | 99.62% | 74% | 52% | 0.26 | 6 | trained on Glint360K |
| FaceLiVTv2-S | 99.72% | 81% | 63% | 0.23 | 9 | trained on Glint360K |
| FaceLiVTv2-M | 99.75% | 82% | 66% | 0.27 | 14 | trained on Glint360K |
| FaceLiVTv2-L | 99.77% | 82% | 69% | 0.29 | 18 | trained on Glint360K |

To swap models: replace `App/Resources/FaceEmbedder.mlpackage` (input `face`, output `embedding`) and update `HeadCounter.Settings` in `SFace.swift` (thresholds and the average vector) and `FaceEngine.Limits.minConfidence`. Reproduce with `tools/bench_models.py`.


## Store text

`marketing/store/` holds what the App Store listing says, one folder per language: name, subtitle, keywords,
description, promotional text and what's new. `marketing/store/push.py` sends it to App Store Connect.

## Credits

- Face embeddings: [SFace](https://github.com/opencv/opencv_zoo/tree/main/models/face_recognition_sface), Apache-2.0
  (`App/Resources/SFace-LICENSE.txt`), converted to Core ML with `tools/convert_model.py`.
- Face detection and landmarks: Apple Vision.
- `tools/perf/demo/g44.jpg` is made from a NASA portrait of the 1996 astronaut class (public domain); the screens in
  `docs/` show the same picture.
- The people in the store screenshots (`marketing/photo`, `marketing/screens`) are generated images, not real people,
  and the screenshots are staged: the face model cannot tell generated faces apart, so `marketing/tools/simulate-scripted.swift`
  scripts who is who. Real counting was only ever tested on real footage.

## License

The code is under the [MIT License](LICENSE). The SFace model keeps its Apache-2.0 license. The name "Count Off", the
app icon and the store images in `marketing/` are not covered: build on the code, but give your app its own name and face.
