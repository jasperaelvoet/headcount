import CoreGraphics
import Foundation

/// Keeps every face picture of a count in memory this app owns.
///
/// A closed screen is not gone at once: the system can go on referring to its pictures until some later touch.
/// So erasing does not wait for the pictures to be released. It blanks their pixels where they are, and whatever
/// still refers to one then refers to an empty square. Measured with `tools/privacy/watch.sh`.
@MainActor
final class PortraitVault {
    private struct Page {
        /// Keeps the pixels alive for as long as the vault may still blank them.
        let image: CGImage
        let pixels: UnsafeMutableRawPointer
        let bytes: Int
    }
    private var pages: [Page] = []

    /// A copy of the picture drawn into the vault's memory. Only the copy is ever shown.
    func keep(_ picture: CGImage?) -> CGImage? {
        guard let picture, picture.width > 0, picture.height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let width = picture.width, height = picture.height, row = width * 4, bytes = row * height
        let layout = CGImageAlphaInfo.noneSkipLast.rawValue
        guard let pixels = calloc(bytes, 1) else { return nil }
        guard let context = CGContext(data: pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: row, space: space, bitmapInfo: layout),
              let provider = CGDataProvider(dataInfo: nil, data: pixels, size: bytes, releaseData: { _, data, _ in free(UnsafeMutableRawPointer(mutating: data)) })
        else {
            free(pixels)
            return nil
        }
        context.draw(picture, in: CGRect(x: 0, y: 0, width: width, height: height))
        // From here the provider owns the memory and frees it when the last reference to the picture goes.
        guard let copy = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: row, space: space,
                                 bitmapInfo: CGBitmapInfo(rawValue: layout), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return nil }
        pages.append(Page(image: copy, pixels: pixels, bytes: bytes))
        return copy
    }

    /// Blanks every picture, then lets go of them.
    func erase() {
        for page in pages { memset(page.pixels, 0, page.bytes) }
        #if DEBUG
        check()
        #endif
        pages = []
    }

    #if DEBUG
    /// Development only, with `-eraseCheck YES`: draws every erased picture the way a screen would and counts how many
    /// come out blank. Writes two numbers, never a picture.
    private func check() {
        guard UserDefaults.standard.bool(forKey: "eraseCheck"),
              let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let blank = pages.count { page in
            let row = page.image.width * 4
            var drawn = [UInt8](repeating: 255, count: row * page.image.height)
            let done = drawn.withUnsafeMutableBytes { buffer -> Bool in
                guard let context = CGContext(data: buffer.baseAddress, width: page.image.width, height: page.image.height, bitsPerComponent: 8,
                                              bytesPerRow: row, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
                context.draw(page.image, in: CGRect(x: 0, y: 0, width: page.image.width, height: page.image.height))
                return true
            }
            // The fourth byte of each pixel is unused and stays as it was.
            return done && stride(from: 0, to: drawn.count, by: 4).allSatisfy { drawn[$0] == 0 && drawn[$0 + 1] == 0 && drawn[$0 + 2] == 0 }
        }
        try? "pictures \(pages.count), blank after erase \(blank)\n".write(to: folder.appendingPathComponent("erase-check.txt"), atomically: true, encoding: .utf8)
    }
    #endif
}
