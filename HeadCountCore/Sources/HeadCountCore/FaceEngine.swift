import Accelerate
import CoreImage
import CoreML
import CoreVideo
import Vision

/// Everything one frame yields. Holds no reference to the frame itself.
public struct FrameResult: Sendable {
    public var sightings: [Sighting]
    /// Small portrait per sighting; nil when the face was not identifiable.
    public var portraits: [CGImage?]
    public var imageSize: CGSize
    public init(sightings: [Sighting], portraits: [CGImage?], imageSize: CGSize) {
        self.sightings = sightings
        self.portraits = portraits
        self.imageSize = imageSize
    }
}

/// Finds faces in a frame and turns each clear one into an identity vector. Runs entirely on this device.
/// Not thread-safe: call from one queue.
public final class FaceEngine: @unchecked Sendable {
    public struct Limits: Sendable {
        /// Pixels between the eyes. Benchmarked down to about 15.
        public var minEyeDistance: CGFloat = 14
        /// Beyond this the face is too much in profile to identify.
        public var maxYaw = 50.0 * .pi / 180
        /// The model's own confidence: the length of the vector it returns, before normalising. Blurred, tiny and
        /// half-hidden faces come out short, and short vectors all look alike, so they must not be identified.
        /// Measured on real footage: below 8 a third of looks disagree with their own track, from 9 up fewer than 1 in 100.
        /// Tied to the bundled SFace model.
        public var minConfidence: Float = 9
        public init() {}
    }

    private let model: MLModel
    private let limits: Limits
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    private var pool: CVPixelBufferPool?
    private var mirrored: CVPixelBuffer?

    /// - Parameter modelURL: compiled `.mlmodelc`.
    public init(modelURL: URL, limits: Limits = Limits()) throws {
        let config = MLModelConfiguration()
        #if targetEnvironment(simulator)
        config.computeUnits = .cpuOnly
        #else
        config.computeUnits = .cpuAndNeuralEngine
        #endif
        model = try MLModel(contentsOf: modelURL, configuration: config)
        self.limits = limits
        let side = Int(FaceAligner.side)
        CVPixelBufferPoolCreate(nil, nil, [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey: side, kCVPixelBufferHeightKey: side,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
        ] as CFDictionary, &pool)
    }

    public func analyze(_ buffer: CVPixelBuffer) throws -> FrameResult {
        try analyze(CIImage(cvPixelBuffer: buffer), handler: VNImageRequestHandler(cvPixelBuffer: buffer))
    }

    public func analyze(_ image: CGImage) throws -> FrameResult {
        try analyze(CIImage(cgImage: image), handler: VNImageRequestHandler(cgImage: image))
    }

    private func analyze(_ image: CIImage, handler: VNImageRequestHandler) throws -> FrameResult {
        let size = image.extent.size
        let landmarks = VNDetectFaceLandmarksRequest()
        try handler.perform([landmarks])
        var result = FrameResult(sightings: [], portraits: [], imageSize: size)
        for face in landmarks.results ?? [] {
            let b = face.boundingBox
            let box = CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height)
            let identity = try embedding(face, in: image, size: size)
            result.sightings.append(Sighting(box: box, embedding: identity?.vector, quality: identity?.confidence))
            result.portraits.append(identity == nil ? nil : portrait(b, in: image, size: size))
        }
        return result
    }

    private func embedding(_ face: VNFaceObservation, in image: CIImage, size: CGSize) throws -> (vector: [Float], confidence: Float)? {
        if let yaw = face.yaw?.doubleValue, abs(yaw) > limits.maxYaw { return nil }
        guard let points = FaceAligner.points(from: face, imageSize: size),
              hypot(points.rightEye.x - points.leftEye.x, points.rightEye.y - points.leftEye.y) >= limits.minEyeDistance,
              let crop = FaceAligner.crop(image, points: points), let pool else { return nil }
        var out: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out)
        guard let out else { return nil }
        context.render(crop, to: out, bounds: crop.extent, colorSpace: colorSpace)
        guard let plain = try vector(out), plain.length >= limits.minConfidence else { return nil }
        // A face and its mirror image are the same person. Averaging the two cancels part of the model's noise:
        // 15% fewer missed matches on LFW.
        guard let flipped = mirror(out), let other = try vector(flipped), other.length > 1e-6 else { return nil }
        var sum = zip(plain.unit, other.unit).map(+)
        let n = sum.reduce(0) { $0 + $1 * $1 }.squareRoot()
        guard n > 1e-6 else { return nil }
        for i in sum.indices { sum[i] /= n }
        return (sum, plain.length)
    }

    private func vector(_ crop: CVPixelBuffer) throws -> (unit: [Float], length: Float)? {
        let input = try MLDictionaryFeatureProvider(dictionary: ["face": MLFeatureValue(pixelBuffer: crop)])
        guard let raw = try model.prediction(from: input).featureValue(for: "embedding")?.multiArrayValue else { return nil }
        let v = (0..<raw.count).map { raw[$0].floatValue }
        let n = v.reduce(0) { $0 + $1 * $1 }.squareRoot()
        return n > 1e-6 ? (v.map { $0 / n }, n) : nil
    }

    private func mirror(_ crop: CVPixelBuffer) -> CVPixelBuffer? {
        if mirrored == nil, let pool { CVPixelBufferPoolCreatePixelBuffer(nil, pool, &mirrored) }
        guard let mirrored else { return nil }
        CVPixelBufferLockBaseAddress(crop, .readOnly)
        CVPixelBufferLockBaseAddress(mirrored, [])
        defer {
            CVPixelBufferUnlockBaseAddress(mirrored, [])
            CVPixelBufferUnlockBaseAddress(crop, .readOnly)
        }
        func image(_ b: CVPixelBuffer) -> vImage_Buffer {
            vImage_Buffer(data: CVPixelBufferGetBaseAddress(b), height: vImagePixelCount(CVPixelBufferGetHeight(b)),
                          width: vImagePixelCount(CVPixelBufferGetWidth(b)), rowBytes: CVPixelBufferGetBytesPerRow(b))
        }
        var source = image(crop), target = image(mirrored)
        return vImageHorizontalReflect_ARGB8888(&source, &target, vImage_Flags(kvImageNoFlags)) == kvImageNoError ? mirrored : nil
    }

    private func portrait(_ box: CGRect, in image: CIImage, size: CGSize) -> CGImage? {
        let side = max(box.width * size.width, box.height * size.height) * 1.5
        let rect = CGRect(x: box.midX * size.width - side / 2, y: box.midY * size.height - side / 2, width: side, height: side)
        let s = min(1, 200 / side)
        let out = image.clampedToExtent().cropped(to: rect)
            .transformed(by: CGAffineTransform(translationX: -rect.minX, y: -rect.minY).concatenating(CGAffineTransform(scaleX: s, y: s)))
        return context.createCGImage(out, from: CGRect(x: 0, y: 0, width: side * s, height: side * s).integral)
    }
}
