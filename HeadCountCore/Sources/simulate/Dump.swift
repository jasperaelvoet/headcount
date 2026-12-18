import CoreGraphics
import ImageIO
import Foundation

/// Writes every counted face into one numbered contact sheet, so a count can be checked by eye.
func writeContactSheet(_ faces: [(id: Int, flagged: Bool, image: CGImage)], to path: String) {
    let cell = 130, columns = 11, rows = (faces.count + columns - 1) / columns
    let c = CGContext(data: nil, width: cell * columns, height: cell * rows, bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    for (i, f) in faces.enumerated() {
        let r = CGRect(x: i % columns * cell, y: (rows - 1 - i / columns) * cell, width: cell, height: cell)
        if f.flagged { c.setFillColor(CGColor(red: 1, green: 0.6, blue: 0, alpha: 1)); c.fill(r) }
        c.draw(f.image, in: r.insetBy(dx: 5, dy: 5))
    }
    let out = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(out, c.makeImage()!, nil)
    CGImageDestinationFinalize(out)
}
