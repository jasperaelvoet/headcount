import CoreGraphics
import Foundation

/// Simulated camera sweep over a still photo, for development without a camera.
public enum PanPath {
    /// A 9:16 window sweeping left to right and back, 12 s each way, with slight hand shake.
    public static func viewport(in photo: CGSize, at t: Double) -> CGRect {
        let h = photo.height * 0.96, w = min(h * 9 / 16, photo.width)
        let phase = (t / 12).truncatingRemainder(dividingBy: 2)
        let x = (phase < 1 ? phase : 2 - phase) * (photo.width - w)
        let y = (photo.height - h) * (0.5 + 0.5 * sin(t * 5))
        return CGRect(x: x, y: y, width: w, height: h).integral
    }

    /// What a 1080x1920 camera would see at time `t`.
    public static func frame(of photo: CGImage, at t: Double) -> CGImage? {
        let view = viewport(in: CGSize(width: photo.width, height: photo.height), at: t)
        guard let part = photo.cropping(to: view) else { return nil }
        let w = 1080, h = Int(1080 * view.height / view.width)
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        c?.interpolationQuality = .high
        c?.draw(part, in: CGRect(x: 0, y: 0, width: w, height: h))
        return c?.makeImage()
    }
}
