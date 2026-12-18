import CoreGraphics
import CoreImage
import Vision

/// The five points face-recognition networks are trained to expect, in image pixels (origin bottom-left).
/// "left" is the left side of the image, not the person's left.
public struct FacePoints: Sendable {
    public var leftEye, rightEye, nose, leftMouth, rightMouth: CGPoint
    var all: [CGPoint] { [leftEye, rightEye, nose, leftMouth, rightMouth] }
}

/// Warps a face upright into the 112x112 crop the embedding model was trained on.
public enum FaceAligner {
    public static let side: CGFloat = 112

    /// Standard ArcFace template, flipped to a bottom-left origin.
    private static let template: [CGPoint] = [
        CGPoint(x: 38.2946, y: 112 - 51.6963),
        CGPoint(x: 73.5318, y: 112 - 51.5014),
        CGPoint(x: 56.0252, y: 112 - 71.7366),
        CGPoint(x: 41.5493, y: 112 - 92.3655),
        CGPoint(x: 70.7299, y: 112 - 92.2041),
    ]

    public static func points(from face: VNFaceObservation, imageSize: CGSize) -> FacePoints? {
        guard let marks = face.landmarks,
              let eyeA = marks.leftEye?.pointsInImage(imageSize: imageSize), !eyeA.isEmpty,
              let eyeB = marks.rightEye?.pointsInImage(imageSize: imageSize), !eyeB.isEmpty,
              let nose = marks.nose?.pointsInImage(imageSize: imageSize), !nose.isEmpty,
              let crest = marks.noseCrest?.pointsInImage(imageSize: imageSize), !crest.isEmpty,
              let lips = marks.outerLips?.pointsInImage(imageSize: imageSize), lips.count > 3
        else { return nil }

        let a = mean(eyeA), b = mean(eyeB)
        let (left, right) = a.x < b.x ? (a, b) : (b, a)
        // Mouth corners: extremes along the eye axis, so it also works on tilted heads.
        let axis = CGVector(dx: right.x - left.x, dy: right.y - left.y)
        func along(_ p: CGPoint) -> CGFloat { p.x * axis.dx + p.y * axis.dy }
        guard let mouthL = lips.min(by: { along($0) < along($1) }),
              let mouthR = lips.max(by: { along($0) < along($1) }) else { return nil }
        // Nose tip: the crest point furthest from the eyes.
        let mid = CGPoint(x: (left.x + right.x) / 2, y: (left.y + right.y) / 2)
        let tip = crest.max { hypot($0.x - mid.x, $0.y - mid.y) < hypot($1.x - mid.x, $1.y - mid.y) }!
        return FacePoints(leftEye: left, rightEye: right, nose: tip, leftMouth: mouthL, rightMouth: mouthR)
    }

    /// Least-squares similarity transform (rotate, uniform scale, translate) onto the template.
    public static func transform(for points: FacePoints) -> CGAffineTransform? {
        let src = points.all, dst = template
        let ms = mean(src), md = mean(dst)
        var a: CGFloat = 0, b: CGFloat = 0, norm: CGFloat = 0
        for (s, d) in zip(src, dst) {
            let sx = s.x - ms.x, sy = s.y - ms.y, dx = d.x - md.x, dy = d.y - md.y
            a += sx * dx + sy * dy
            b += sx * dy - sy * dx
            norm += sx * sx + sy * sy
        }
        guard norm > 1 else { return nil }
        a /= norm; b /= norm
        return CGAffineTransform(a: a, b: b, c: -b, d: a,
                                 tx: md.x - (a * ms.x - b * ms.y),
                                 ty: md.y - (b * ms.x + a * ms.y))
    }

    public static func crop(_ image: CIImage, points: FacePoints) -> CIImage? {
        guard let t = transform(for: points) else { return nil }
        // Shrinking a large face with plain bilinear sampling aliases, so use high-quality downsampling.
        return image.clampedToExtent()
            .transformed(by: t, highQualityDownsample: true)
            .cropped(to: CGRect(x: 0, y: 0, width: side, height: side))
    }

    private static func mean(_ p: [CGPoint]) -> CGPoint {
        let n = CGFloat(p.count)
        return CGPoint(x: p.reduce(0) { $0 + $1.x } / n, y: p.reduce(0) { $0 + $1.y } / n)
    }
}
