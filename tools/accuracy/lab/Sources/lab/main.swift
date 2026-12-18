// Accuracy lab. Subcommands:
//   landmarks <list.tsv> <scale> <out.jsonl>          list: "<path>\t<name>"
//   embed <model.mlpackage> <list.tsv> <out.f32>      list: "<path>\t<scale>\t<a>\t<b>\t<tx>\t<ty>\t<flip 0/1>"
import CoreImage
import CoreML
import Foundation
import Vision
import AVFoundation
import HeadCountCore

let args = CommandLine.arguments
let context = CIContext(options: [.cacheIntermediates: false])
let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

func load(_ path: String, scale: Double) -> CGImage? {
    guard var image = CIImage(contentsOf: URL(fileURLWithPath: path)) else { return nil }
    if scale != 1 {
        image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale), highQualityDownsample: true)
        image = image.cropped(to: image.extent.integral.insetBy(dx: 1, dy: 1))
        image = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
    }
    return context.createCGImage(image, from: image.extent, format: .RGBA8, colorSpace: srgb)
}

func lines(_ path: String) -> [[String]] {
    try! String(contentsOfFile: path, encoding: .utf8).split(separator: "\n").map { $0.split(separator: "\t").map(String.init) }
}

switch args[1] {
case "landmarks":
    let scale = Double(args[3])!
    FileManager.default.createFile(atPath: args[4], contents: nil)
    let out = FileHandle(forWritingAtPath: args[4])!
    for f in lines(args[2]) {
        autoreleasepool {
            guard let cg = load(f[0], scale: scale) else { return }
            let size = CGSize(width: cg.width, height: cg.height)
            let request = VNDetectFaceLandmarksRequest()
            let handler = VNImageRequestHandler(cgImage: cg)
            try? handler.perform([request])
            func off(_ o: VNFaceObservation) -> CGFloat { hypot(o.boundingBox.midX - 0.5, o.boundingBox.midY - 0.5) }
            guard let face = (request.results ?? []).min(by: { off($0) < off($1) }), let marks = face.landmarks else { return }
            let quality = VNDetectFaceCaptureQualityRequest()
            quality.inputFaceObservations = [face]
            try? handler.perform([quality])
            var regions: [String: [[Double]]] = [:]
            func put(_ name: String, _ r: VNFaceLandmarkRegion2D?) {
                guard let r else { return }
                regions[name] = r.pointsInImage(imageSize: size).map { [Double($0.x), Double($0.y)] }
            }
            put("leftEye", marks.leftEye); put("rightEye", marks.rightEye)
            put("leftPupil", marks.leftPupil); put("rightPupil", marks.rightPupil)
            put("nose", marks.nose); put("noseCrest", marks.noseCrest); put("medianLine", marks.medianLine)
            put("outerLips", marks.outerLips); put("innerLips", marks.innerLips); put("faceContour", marks.faceContour)
            put("leftEyebrow", marks.leftEyebrow); put("rightEyebrow", marks.rightEyebrow)
            let b = face.boundingBox
            let record: [String: Any] = [
                "name": f[1], "w": cg.width, "h": cg.height,
                "box": [b.minX * size.width, b.minY * size.height, b.width * size.width, b.height * size.height],
                "yaw": face.yaw?.doubleValue ?? 0, "roll": face.roll?.doubleValue ?? 0, "pitch": face.pitch?.doubleValue ?? 0,
                "quality": Double(quality.results?.first?.faceCaptureQuality ?? -1), "faces": request.results?.count ?? 0,
                "regions": regions,
            ]
            out.write(try! JSONSerialization.data(withJSONObject: record))
            out.write("\n".data(using: .utf8)!)
        }
    }
case "embed":
    let config = MLModelConfiguration()
    config.computeUnits = .cpuAndNeuralEngine
    let model = try MLModel(contentsOf: try MLModel.compileModel(at: URL(fileURLWithPath: args[2])), configuration: config)
    FileManager.default.createFile(atPath: args[4], contents: nil)
    let out = FileHandle(forWritingAtPath: args[4])!
    var cache: (key: String, image: CIImage)?
    var buffer: CVPixelBuffer?
    CVPixelBufferCreate(nil, 112, 112, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary, &buffer)
    for f in lines(args[3]) {
        autoreleasepool {
            var v = [Float](repeating: 0, count: 128)
            defer { v.withUnsafeBufferPointer { out.write(Data(buffer: $0)) } }
            let key = f[0] + "@" + f[1]
            if cache?.key != key {
                guard let cg = load(f[0], scale: Double(f[1])!) else { return }
                cache = (key, CIImage(cgImage: cg))
            }
            let a = Double(f[2])!, b = Double(f[3])!, tx = Double(f[4])!, ty = Double(f[5])!
            var t = CGAffineTransform(a: a, b: b, c: -b, d: a, tx: tx, ty: ty)
            if f[6] == "1" { t = t.concatenating(CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: 112, ty: 0)) }
            let crop = cache!.image.clampedToExtent().transformed(by: t, highQualityDownsample: true)
                .cropped(to: CGRect(x: 0, y: 0, width: 112, height: 112))
            context.render(crop, to: buffer!, bounds: crop.extent, colorSpace: srgb)
            if f.count > 7 { try? context.writePNGRepresentation(of: crop, to: URL(fileURLWithPath: f[7]), format: .RGBA8, colorSpace: srgb) }
            guard let input = try? MLDictionaryFeatureProvider(dictionary: ["face": MLFeatureValue(pixelBuffer: buffer!)]),
                  let raw = try? model.prediction(from: input).featureValue(for: "embedding")?.multiArrayValue else { return }
            for i in 0..<128 { v[i] = raw[i].floatValue }
        }
    }
case "video":
    // lab video <video> <fps> <scale> <outdir> <model> [second model]
    // Every face in every sampled frame: box, pose, quality, and raw embeddings of the crop and its mirror image.
    let fps = Double(args[3])!, scale = Double(args[4])!
    let dir = URL(fileURLWithPath: args[5])
    try FileManager.default.createDirectory(at: dir.appendingPathComponent("faces"), withIntermediateDirectories: true)
    let config = MLModelConfiguration()
    config.computeUnits = .cpuAndNeuralEngine
    let models = try args[6...].map { try MLModel(contentsOf: try MLModel.compileModel(at: URL(fileURLWithPath: $0)), configuration: config) }
    var buffer: CVPixelBuffer?
    CVPixelBufferCreate(nil, 112, 112, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary, &buffer)
    let asset = AVURLAsset(url: URL(fileURLWithPath: args[2]))
    let track = asset.tracks(withMediaType: .video)[0]
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    reader.add(output)
    reader.startReading()
    let path = dir.appendingPathComponent("frames.jsonl").path
    FileManager.default.createFile(atPath: path, contents: nil)
    let out = FileHandle(forWritingAtPath: path)!
    var next = 0.0, index = 0
    func r(_ x: CGFloat) -> Double { (Double(x) * 1e5).rounded() / 1e5 }
    while let sample = output.copyNextSampleBuffer() {
        autoreleasepool {
            let t = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            guard t >= next, let pixels = CMSampleBufferGetImageBuffer(sample) else { return }
            next += 1 / fps
            var image = CIImage(cvPixelBuffer: pixels)
            if scale != 1 {
                image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale), highQualityDownsample: true)
                image = image.cropped(to: image.extent.integral)
            }
            guard let cg = context.createCGImage(image, from: image.extent, format: .RGBA8, colorSpace: srgb) else { return }
            let frame = CIImage(cgImage: cg)
            let size = CGSize(width: cg.width, height: cg.height)
            let handler = VNImageRequestHandler(cgImage: cg)
            let request = VNDetectFaceLandmarksRequest()
            try? handler.perform([request])
            let found = request.results ?? []
            var quality: [UUID: Float] = [:]
            if !found.isEmpty {
                let q = VNDetectFaceCaptureQualityRequest()
                q.inputFaceObservations = found
                try? handler.perform([q])
                for o in q.results ?? [] { quality[o.uuid] = o.faceCaptureQuality ?? -1 }
            }
            var faces: [[String: Any]] = []
            for (i, face) in found.enumerated() {
                let b = face.boundingBox
                var record: [String: Any] = [
                    "box": [r(b.minX), r(1 - b.maxY), r(b.width), r(b.height)],
                    "yaw": face.yaw?.doubleValue ?? 0, "roll": face.roll?.doubleValue ?? 0, "pitch": face.pitch?.doubleValue ?? 0,
                    "q": Double(quality[face.uuid] ?? -1),
                ]
                let side = max(b.width * size.width, b.height * size.height) * 1.5
                let rect = CGRect(x: b.midX * size.width - side / 2, y: b.midY * size.height - side / 2, width: side, height: side)
                let k = 96 / side
                let thumb = frame.clampedToExtent().cropped(to: rect)
                    .transformed(by: CGAffineTransform(translationX: -rect.minX, y: -rect.minY).concatenating(CGAffineTransform(scaleX: k, y: k)))
                    .cropped(to: CGRect(x: 0, y: 0, width: 96, height: 96))
                try? context.writeJPEGRepresentation(of: thumb, to: dir.appendingPathComponent("faces/\(index)_\(i).jpg"), colorSpace: srgb)
                if let p = FaceAligner.points(from: face, imageSize: size), let t = FaceAligner.transform(for: p) {
                    record["eye"] = r(hypot(p.rightEye.x - p.leftEye.x, p.rightEye.y - p.leftEye.y))
                    let mirror = t.concatenating(CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: 112, ty: 0))
                    for (m, model) in models.enumerated() {
                        for (name, transform) in [("e\(m)", t), ("f\(m)", mirror)] {
                            let crop = frame.clampedToExtent().transformed(by: transform, highQualityDownsample: true)
                                .cropped(to: CGRect(x: 0, y: 0, width: 112, height: 112))
                            context.render(crop, to: buffer!, bounds: crop.extent, colorSpace: srgb)
                            guard let input = try? MLDictionaryFeatureProvider(dictionary: ["face": MLFeatureValue(pixelBuffer: buffer!)]),
                                  let raw = try? model.prediction(from: input).featureValue(for: "embedding")?.multiArrayValue else { continue }
                            record[name] = (0..<raw.count).map { (Double(raw[$0].floatValue) * 1e4).rounded() / 1e4 }
                        }
                    }
                }
                faces.append(record)
            }
            let line: [String: Any] = ["f": index, "t": t, "w": cg.width, "h": cg.height, "faces": faces]
            out.write(try! JSONSerialization.data(withJSONObject: line))
            out.write("\n".data(using: .utf8)!)
            index += 1
        }
    }
    print("frames \(index)")
case "count":
    // lab count <recording.json> <out.json> [same different]   recording: {"times": [..], "frames": [[Sighting]]}
    struct Recording: Decodable { var times: [Double]; var frames: [[Sighting]] }
    let rec = try JSONDecoder().decode(Recording.self, from: Data(contentsOf: URL(fileURLWithPath: args[2])))
    var settings = HeadCounter.Settings.sface
    if args.count > 5 { settings.same = Float(args[4])!; settings.different = Float(args[5])! }
    // optional: <centreWeight> <learn 0/1> <prior 0/1> <minLooks> <maxLooks> <templateLooks>
    if args.count > 6 { settings.centreWeight = Float(args[6])! }
    if args.count > 7 { settings.learnsCentre = args[7] == "1" }
    if args.count > 8, args[8] == "0" { settings.centre = [] }
    if args.count > 9 { settings.minLooks = Int(args[9])! }
    if args.count > 10 { settings.maxLooks = Int(args[10])! }
    if args.count > 11 { settings.templateLooks = Int(args[11])! }
    var counter = HeadCounter(settings: settings)
    var perFrame: [[[Int]]] = []
    for (sightings, t) in zip(rec.frames, rec.times) {
        let outcome = counter.process(sightings, at: t)
        perFrame.append(outcome.statuses.map { status -> [Int] in
            switch status {
            case .looking: return [0, 0]
            case .counted(let p): return [1, p]
            case .unsure(let p): return [2, p]
            case .ignored: return [3, 0]
            }
        })
    }
    let people = counter.people.map { ["id": $0.id, "dup": $0.possibleDuplicateOf ?? 0, "ignored": $0.ignored ? 1 : 0] }
    let merged = Dictionary(uniqueKeysWithValues: counter.mergedInto.map { (String($0.key), $0.value) })
    let result: [String: Any] = ["merged": merged, "statuses": perFrame, "people": people, "counted": counter.confirmedCount, "unsure": counter.unsure.count]
    try JSONSerialization.data(withJSONObject: result).write(to: URL(fileURLWithPath: args[3]))
    print("counted \(counter.confirmedCount), to check \(counter.unsure.count)")
case "scan":
    // lab scan <model> <video> <fps> [scale]   The app's own engine and counter over a video, end to end.
    let engine = try FaceEngine(modelURL: try MLModel.compileModel(at: URL(fileURLWithPath: args[2])))
    var counter = HeadCounter(settings: .sface)
    let fps = Double(args[4])!, scale = args.count > 5 ? Double(args[5])! : 1
    let asset = AVURLAsset(url: URL(fileURLWithPath: args[3]))
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: asset.tracks(withMediaType: .video)[0],
                                          outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    reader.add(output)
    reader.startReading()
    var next = 0.0, frames = 0, spent: [Double] = []
    while let sample = output.copyNextSampleBuffer() {
        try autoreleasepool {
            let t = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            guard t >= next, let pixels = CMSampleBufferGetImageBuffer(sample) else { return }
            next += 1 / fps
            var image = CIImage(cvPixelBuffer: pixels)
            if scale != 1 { image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale), highQualityDownsample: true) }
            guard let cg = context.createCGImage(image, from: image.extent.integral, format: .RGBA8, colorSpace: srgb) else { return }
            let began = ContinuousClock.now
            let result = try engine.analyze(cg)
            spent.append((ContinuousClock.now - began) / .milliseconds(1))
            _ = counter.process(result.sightings, at: t)
            frames += 1
        }
    }
    spent.sort()
    print("counted \(counter.confirmedCount), to check \(counter.unsure.count), frames \(frames), frame ms median \(Int(spent[spent.count / 2])) p95 \(Int(spent[spent.count * 95 / 100]))")
default:
    fatalError("unknown command")
}
