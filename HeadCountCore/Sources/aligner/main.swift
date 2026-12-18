// Dev tool: run the app's face alignment over image files so models can be benchmarked on identical crops.
// usage: aligner <list.txt> <outdir> [downscale]   (list: "<input path>\t<output name>" per line; picks the most central face)
import CoreImage
import Foundation
import HeadCountCore
import Vision

let args = CommandLine.arguments
let lines = try String(contentsOfFile: args[1], encoding: .utf8).split(separator: "\n")
let out = URL(fileURLWithPath: args[2])
let scale = args.count > 3 ? Double(args[3])! : 1
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
let context = CIContext()
var failed = 0
for line in lines {
    autoreleasepool {
        let f = line.split(separator: "\t").map(String.init)
        guard var image = CIImage(contentsOf: URL(fileURLWithPath: f[0])) else { failed += 1; return }
        if scale != 1 {
            image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale), highQualityDownsample: true)
            image = image.cropped(to: image.extent.integral.insetBy(dx: 1, dy: 1))
            image = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
        }
        guard let cg = context.createCGImage(image, from: image.extent) else { failed += 1; return }
        let request = VNDetectFaceLandmarksRequest()
        try? VNImageRequestHandler(cgImage: cg).perform([request])
        let size = CGSize(width: cg.width, height: cg.height)
        func off(_ o: VNFaceObservation) -> CGFloat { hypot(o.boundingBox.midX - 0.5, o.boundingBox.midY - 0.5) }
        guard let face = (request.results ?? []).min(by: { off($0) < off($1) }),
              let points = FaceAligner.points(from: face, imageSize: size),
              let crop = FaceAligner.crop(CIImage(cgImage: cg), points: points) else { failed += 1; return }
        try? context.writePNGRepresentation(of: crop, to: out.appendingPathComponent(f[1] + ".png"),
                                            format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
    }
}
print("aligned \(lines.count - failed)/\(lines.count)")
