@preconcurrency import AVFoundation
import HeadCountCore
import SwiftUI
import VideoToolbox

typealias FrameHandler = @Sendable (Result<FrameResult, any Error>, Double) -> Void

@MainActor
protocol FrameSource: AnyObject {
    var hasTorch: Bool { get }
    /// How far the picture can zoom. 1 is the normal lens; below it is the ultra-wide.
    var zoomRange: ClosedRange<CGFloat> { get }
    /// Called when the camera stops by itself.
    var onStop: ((String) -> Void)? { get set }
    func start(engine: FaceEngine, onFrame: @escaping FrameHandler) async throws
    func stop()
    /// The count is over: stops for good and lets go of everything that has seen a face.
    func erase()
    func setTorch(_ on: Bool)
    /// `smoothly` glides there, for a tap on a lens. A pinch sets every step itself.
    func setZoom(_ zoom: CGFloat, smoothly: Bool)
    func preview() -> AnyView
}

@MainActor
func makeFrameSource() -> any FrameSource {
    #if DEBUG
    if let path = UserDefaults.standard.string(forKey: "demoImage") { return PhotoPanSource(path: demoFile(path)) }
    if let clip = UserDefaults.standard.string(forKey: "demoVideo") { return VideoSource(path: demoFile(clip)) }
    #endif
    return CameraSource()
}

enum CameraError: Error { case denied, unavailable, interrupted }

final class CameraSource: FrameSource {
    private let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private let previewLayer = AVCaptureVideoPreviewLayer()
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var rotationWatch: NSKeyValueObservation?
    /// Frames are analysed here, one after the other.
    private let queue = DispatchQueue(label: "headcount.camera", qos: .userInitiated)
    /// Everything that changes the camera: starting, stopping, zoom, light. Each of these can take several display
    /// refreshes, so none runs on the main thread, and none waits behind a frame that is being analysed.
    private let control = DispatchQueue(label: "headcount.camera.control", qos: .userInteractive)
    private var device: AVCaptureDevice?
    private var analyzer: Analyzer?
    /// The best back camera: all lenses behind one zoom where the phone has them. Asking the system for it takes a few
    /// screen refreshes, so it is asked once, and `warm()` asks before anyone is waiting.
    private nonisolated static let back = AVCaptureDevice.DiscoverySession(
        deviceTypes: [.builtInTripleCamera, .builtInDualWideCamera, .builtInWideAngleCamera], mediaType: .video, position: .back).devices.first
    private nonisolated static let torch = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)?.hasTorch ?? false
    private var camera: AVCaptureDevice? { Self.back }
    /// Finds the camera off the main thread, as the app opens.
    nonisolated static func warm() { Task.detached(priority: .utility) { _ = (back, torch) } }
    /// Connecting the camera, shared by starts that overlap.
    private var setup: Task<Void, any Error>?
    /// Zoom factor that equals the normal 1x lens; below it is the ultra-wide.
    private var oneX: CGFloat {
        guard let camera, camera.deviceType != .builtInWideAngleCamera else { return 1 }
        return camera.virtualDeviceSwitchOverVideoZoomFactors.first.map { CGFloat(truncating: $0) } ?? 1
    }
    private var zoom: CGFloat = 1
    /// Lines in the picture: 2160 until the phone turns out to be too slow for it.
    private var detail: Int32 = 2160
    /// The picture on screen moves as smoothly as the room does. Analysis takes the newest frame whenever it is free
    /// and lets the others go by, so it costs the count nothing.
    private nonisolated static let smooth = 60.0
    /// Past this the picture is only enlarged, and faces get no clearer.
    private static let furthest: CGFloat = 6
    var onStop: ((String) -> Void)?

    var hasTorch: Bool { Self.torch }
    var zoomRange: ClosedRange<CGFloat> {
        guard let camera else { return 1...1 }
        let far = min(camera.maxAvailableVideoZoomFactor / oneX, Self.furthest)
        return min(camera.minAvailableVideoZoomFactor / oneX, 1)...max(far, 1)
    }

    func start(engine: FaceEngine, onFrame: @escaping FrameHandler) async throws {
        guard await AVCaptureDevice.requestAccess(for: .video) else { throw CameraError.denied }
        if device == nil {
            if setup == nil { setup = Task { try await connect(engine: engine, onFrame: onFrame) } }
            do { try await setup?.value } catch {
                setup = nil
                throw error
            }
        }
        // Wait until it really runs: the light cannot be switched on before that.
        let started = await withCheckedContinuation { done in
            control.async { [session] in
                session.startRunning()
                done.resume(returning: session.isRunning)
            }
        }
        guard started else { throw CameraError.interrupted }
    }

    private func connect(engine: FaceEngine, onFrame: @escaping FrameHandler) async throws {
        guard let camera else { throw CameraError.unavailable }
        let analyzer = Analyzer(engine: engine, onFrame: onFrame)
        analyzer.onSlow = { [weak self] in Task { @MainActor in self?.settleForLessDetail() } }
        // While the session is still empty, this is quick.
        previewLayer.session = session
        previewLayer.videoGravity = .resizeAspectFill
        // Connecting a camera takes several screen refreshes. On the camera's own queue, the screen that is opening
        // keeps moving meanwhile.
        detail = try await withCheckedThrowingContinuation { (done: CheckedContinuation<Int32, any Error>) in
            control.async { [session, output, queue] in
                done.resume(with: Result {
                    let input = try AVCaptureDeviceInput(device: camera)
                    output.alwaysDiscardsLateVideoFrames = true
                    output.setSampleBufferDelegate(analyzer, queue: queue)
                    session.beginConfiguration()
                    defer { session.commitConfiguration() }
                    guard session.canAddInput(input), session.canAddOutput(output) else { throw CameraError.unavailable }
                    session.addInput(input)
                    session.addOutput(output)
                    // Twice the detail of 1080p on every face: a child at the back of the bus is identified like one in the middle.
                    if Self.show(camera, lines: 2160) { return 2160 }
                    if Self.show(camera, lines: 1080) { return 1080 }
                    // No 60 frames a second on this camera: the sharpest picture at the usual 30.
                    let sharp = session.canSetSessionPreset(.hd4K3840x2160)
                    session.sessionPreset = sharp ? .hd4K3840x2160 : .hd1920x1080
                    return sharp ? 2160 : 1080
                })
            }
        }
        #if DEBUG
        let size = CMVideoFormatDescriptionGetDimensions(camera.activeFormat.formatDescription)
        FrameMeter.note("camera", "\(size.width)x\(size.height) at \(Int((1 / camera.activeVideoMinFrameDuration.seconds).rounded()))")
        #endif
        followRotation(of: camera)
        device = camera
        watchForStops()
        self.analyzer = analyzer
        tune()
    }

    /// An unfolded iPhone Duo is landscape. Analysed frames turn with the preview, so the face boxes stay on the faces.
    private func followRotation(of camera: AVCaptureDevice) {
        let rotation = AVCaptureDevice.RotationCoordinator(device: camera, previewLayer: previewLayer)
        self.rotation = rotation
        rotationWatch = rotation.observe(\.videoRotationAngleForHorizonLevelPreview, options: .new) { [weak self] _, _ in
            Task { @MainActor in self?.applyRotation() }
        }
        applyRotation()
    }

    private func applyRotation() {
        guard let angle = rotation?.videoRotationAngleForHorizonLevelPreview else { return }
        for connection in [previewLayer.connection, output.connection(with: .video)] {
            if let connection, connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
        }
    }

    /// A stopped session sends no frames and no errors, so without this a dead camera looks like a quiet bus.
    private func watchForStops() {
        let center = NotificationCenter.default
        center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: .main) { [weak self] note in
            let reason = (note.userInfo?[AVCaptureSessionErrorKey] as? NSError)?.localizedDescription ?? "runtime error"
            MainActor.assumeIsolated { self?.onStop?(reason) }
        }
        center.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: .main) { [weak self] note in
            let code = note.userInfo?[AVCaptureSessionInterruptionReasonKey] as? Int
            // Leaving the app pauses the scan already.
            guard code != AVCaptureSession.InterruptionReason.videoDeviceNotAvailableInBackground.rawValue else { return }
            MainActor.assumeIsolated { self?.onStop?("interrupted, reason \(code ?? 0)") }
        }
    }

    func stop() {
        setTorch(false)
        control.async { [session] in session.stopRunning() }
    }

    /// The analyser holds the face model and its last face crops. Without it nothing here has seen anyone.
    func erase() {
        stop()
        setup?.cancel()
        setup = nil
        analyzer = nil
        control.async { [output] in output.setSampleBufferDelegate(nil, queue: nil) }
    }

    func setTorch(_ on: Bool) { configure { if $0.hasTorch { $0.torchMode = on ? .on : .off } } }

    func setZoom(_ zoom: CGFloat, smoothly: Bool) {
        self.zoom = min(max(zoom, zoomRange.lowerBound), zoomRange.upperBound)
        let factor = self.zoom * oneX
        configure {
            let factor = min(max(factor, $0.minAvailableVideoZoomFactor), $0.maxAvailableVideoZoomFactor)
            if smoothly {
                $0.ramp(toVideoZoomFactor: factor, withRate: 6)
            } else {
                if $0.isRampingVideoZoom { $0.cancelVideoZoomRamp() }
                $0.videoZoomFactor = factor
            }
        }
    }

    /// Picks a 16:9 picture with this many lines at 60 frames a second. False if the camera has none.
    private nonisolated static func show(_ camera: AVCaptureDevice, lines: Int32) -> Bool {
        let fits = camera.formats.filter { format in
            let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            let pixels = CMFormatDescriptionGetMediaSubType(format.formatDescription)
            // Eight bits a channel, as the presets give: the face model was measured on that.
            return size.height == lines && size.width * 9 == size.height * 16
                && (pixels == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange || pixels == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange)
                && format.videoSupportedFrameRateRanges.contains { $0.maxFrameRate >= Self.smooth }
        }
        // The plainest one that reaches 60: formats that go to 120 or 240 give up picture quality for it.
        func top(_ format: AVCaptureDevice.Format) -> Double { format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0 }
        guard let format = fits.min(by: { top($0) < top($1) }), (try? camera.lockForConfiguration()) != nil else { return false }
        camera.activeFormat = format
        let frame = CMTime(value: 1, timescale: CMTimeScale(Self.smooth))
        camera.activeVideoMinFrameDuration = frame
        camera.activeVideoMaxFrameDuration = frame
        camera.unlockForConfiguration()
        return true
    }

    /// Settings that a change of picture size throws away.
    private func tune() {
        setZoom(zoom, smoothly: false)
        // Walking past faces smears them at slow shutter speeds. Prefer a grainy sharp frame over a smooth blurred one.
        configure {
            let cap = CMTime(value: 1, timescale: 120)
            if cap > $0.activeFormat.minExposureDuration { $0.activeMaxExposureDuration = cap }
        }
    }

    /// This phone cannot keep up with the large picture. A smooth small one counts better than a stuttering sharp one.
    private func settleForLessDetail() {
        guard detail > 1080, let device else { return }
        detail = 1080
        #if DEBUG
        FrameMeter.note("settled", "1080")
        #endif
        control.async { [session, weak self] in
            let torch = device.torchMode == .on
            session.beginConfiguration()
            if !Self.show(device, lines: 1080), session.canSetSessionPreset(.hd1920x1080) { session.sessionPreset = .hd1920x1080 }
            session.commitConfiguration()
            Task { @MainActor in self?.resume(torch: torch) }
        }
    }

    /// After the picture changed size: what that threw away.
    private func resume(torch: Bool) {
        applyRotation()
        tune()
        if torch { setTorch(true) }
    }

    private func configure(_ change: @escaping @Sendable (AVCaptureDevice) -> Void) {
        guard let device else { return }
        control.async {
            guard (try? device.lockForConfiguration()) != nil else { return }
            change(device)
            device.unlockForConfiguration()
        }
    }

    func preview() -> AnyView { AnyView(CameraPreview(video: previewLayer)) }

    /// Everything but `onSlow` is only touched on the camera queue.
    private final class Analyzer: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
        let engine: FaceEngine
        let onFrame: FrameHandler
        /// Set once, before the camera starts. Called when frames with faces take too long to analyse.
        var onSlow: (@Sendable () -> Void)?
        /// Seconds spent on each of the latest frames that had faces in them.
        private var spent: [Double] = []
        private var lastLook = 0.0
        /// Slower than this and a face moves too far between two looks to be followed.
        private static let patience = 0.09
        init(engine: FaceEngine, onFrame: @escaping FrameHandler) { self.engine = engine; self.onFrame = onFrame }

        func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
            guard let buffer = sample.imageBuffer else { return }
            // The camera runs at 60 for the eye. Looking for faces 30 times a second is as often as before, and with
            // nobody in view the other half would only warm the phone.
            let time = sample.presentationTimeStamp.seconds
            guard time - lastLook > 0.025 || time < lastLook else { return }
            lastLook = time
            #if DEBUG
            FrameMeter.count("analysed")
            #endif
            let began = CACurrentMediaTime()
            let result = Result { try engine.analyze(buffer) }
            if case .success(let frame) = result, !frame.sightings.isEmpty {
                spent.append(CACurrentMediaTime() - began)
                if spent.count == 40 {
                    if spent.sorted()[20] > Self.patience { onSlow?() }
                    spent.removeAll(keepingCapacity: true)
                }
            }
            onFrame(result, time)
        }

        #if DEBUG
        func captureOutput(_ output: AVCaptureOutput, didDrop sample: CMSampleBuffer, from connection: AVCaptureConnection) {
            FrameMeter.count("skipped")
        }
        #endif
    }
}

private struct CameraPreview: UIViewRepresentable {
    let video: AVCaptureVideoPreviewLayer

    final class View: UIView {
        var video: CALayer?
        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            video?.frame = bounds
            CATransaction.commit()
        }
    }
    func makeUIView(context: Context) -> View {
        let view = View()
        view.video = video
        view.layer.addSublayer(video)
        return view
    }
    func updateUIView(_ view: View, context: Context) {}
}

#if DEBUG
/// A bare file name means a file in the app's Documents folder, which is where a phone keeps its demo files.
func demoFile(_ path: String) -> String {
    guard !path.hasPrefix("/"), let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return path }
    return folder.appendingPathComponent(path).path
}

/// Simulators have no camera and cannot run Vision's face landmarks. This replays a sweep over a group photo that the
/// `simulate` tool analysed on the Mac with the same engine: `-demoImage <photo> -demoRecording <json>`.
@Observable
final class PhotoPanSource: FrameSource {
    private let path: String
    private var frame: CGImage?
    private var task: Task<Void, Never>?
    private var position = 0
    var onStop: ((String) -> Void)?
    let hasTorch = true
    let zoomRange: ClosedRange<CGFloat> = 0.5...6

    init(path: String) { self.path = path }
    func setTorch(_ on: Bool) {}
    func setZoom(_ zoom: CGFloat, smoothly: Bool) {}

    func start(engine: FaceEngine, onFrame: @escaping FrameHandler) async throws {
        guard let photo = UIImage(contentsOfFile: path)?.cgImage,
              let file = UserDefaults.standard.string(forKey: "demoRecording") else { throw CameraError.unavailable }
        let recording = try JSONDecoder().decode([[Sighting]].self, from: Data(contentsOf: URL(fileURLWithPath: demoFile(file))))
        task = Task { [weak self] in
            while !Task.isCancelled, let self, position < recording.count {
                let t = Double(position) / 10
                let sightings = recording[position]
                // Drawing a frame takes several display refreshes. Like the real camera, it must not hold up the screen.
                let drawn = await Task.detached { Self.draw(photo, at: t, sightings) }.value
                guard let (shot, portraits) = drawn, !Task.isCancelled else { return }
                frame = shot
                onFrame(.success(FrameResult(sightings: sightings, portraits: portraits,
                                             imageSize: CGSize(width: shot.width, height: shot.height))), t)
                position += 1
                try? await Task.sleep(for: .milliseconds(60))
            }
            guard UserDefaults.standard.bool(forKey: "demoFail") else { return }
            for _ in 0..<15 where !Task.isCancelled { onFrame(.failure(CameraError.unavailable), 0) }
        }
    }
    func stop() { task?.cancel() }
    func erase() { stop(); frame = nil }
    func preview() -> AnyView { AnyView(PanPreview(source: self)) }

    private nonisolated static func draw(_ photo: CGImage, at t: Double, _ sightings: [Sighting]) -> (CGImage, [CGImage?])? {
        guard let shot = PanPath.frame(of: photo, at: t) else { return nil }
        let portraits = sightings.map { s -> CGImage? in
            guard s.embedding != nil else { return nil }
            let w = CGFloat(shot.width), h = CGFloat(shot.height)
            let box = CGRect(x: s.box.minX * w, y: s.box.minY * h, width: s.box.width * w, height: s.box.height * h)
            return shot.cropping(to: box.insetBy(dx: -box.width / 4, dy: -box.height / 4))
        }
        return (shot, portraits)
    }

    private struct PanPreview: View {
        let source: PhotoPanSource
        var body: some View {
            Color.black.overlay {
                if let f = source.frame { Image(decorative: f, scale: 1).resizable().scaledToFill() }
            }.clipped()
        }
    }
}

/// Shows the app at work on a phone nobody is holding: `-demoVideo <clip>` plays a clip from the Documents folder in
/// place of the lens. Unlike the photo replay nothing is prepared: every frame goes through the real engine as it
/// plays, exactly like a camera frame. The clip starts over when it ends.
final class VideoSource: FrameSource {
    private let url: URL
    private let screen = Screen()
    private var player: Player?
    /// Where the clip is, and how long it has played in all. Both carry over a pause.
    private var place = Player.Place()
    var onStop: ((String) -> Void)?
    let hasTorch = true
    let zoomRange: ClosedRange<CGFloat> = 0.5...6

    init(path: String) { url = URL(fileURLWithPath: path) }
    func setTorch(_ on: Bool) {}
    func setZoom(_ zoom: CGFloat, smoothly: Bool) {}

    func start(engine: FaceEngine, onFrame: @escaping FrameHandler) async throws {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first else { throw CameraError.unavailable }
        stop()
        let player = Player(asset: asset, track: track, from: place, engine: engine, screen: screen, onFrame: onFrame)
        self.player = player
        player.play()
    }
    func stop() {
        if let player { place = player.halt() }
        player = nil
    }
    func erase() { stop(); screen.layer.contents = nil }
    func preview() -> AnyView { AnyView(ScreenView(screen: screen)) }

    private final class Screen: UIView {
        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .black
            clipsToBounds = true
            layer.contentsGravity = .resizeAspectFill
        }
        required init?(coder: NSCoder) { fatalError() }
    }

    private struct ScreenView: UIViewRepresentable {
        let screen: Screen
        func makeUIView(context: Context) -> Screen { screen }
        func updateUIView(_ view: Screen, context: Context) {}
    }

    /// Reads, shows and analyses on its own queue, as the camera does. `place` and `halted` are behind the lock.
    private final class Player: @unchecked Sendable {
        struct Place { var clip = 0.0, played = 0.0 }
        private let asset: AVURLAsset
        private let track: AVAssetTrack
        private let engine: FaceEngine
        private let screen: Screen
        private let onFrame: FrameHandler
        private let queue = DispatchQueue(label: "headcount.video", qos: .userInitiated)
        private let lock = NSLock()
        private var place: Place
        private var halted = false

        init(asset: AVURLAsset, track: AVAssetTrack, from place: Place, engine: FaceEngine, screen: Screen, onFrame: @escaping FrameHandler) {
            self.asset = asset; self.track = track; self.place = place; self.engine = engine; self.screen = screen; self.onFrame = onFrame
        }

        func play() { queue.async { [self] in while once() {} } }
        func halt() -> Place { lock.withLock { halted = true; return place } }

        /// Plays from where the clip is to its end, at its own speed. False when halted or unreadable.
        private func once() -> Bool {
            let start = lock.withLock { place }
            guard let reader = try? AVAssetReader(asset: asset) else { return false }
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
            output.alwaysCopiesSampleData = false
            reader.add(output)
            reader.timeRange = CMTimeRange(start: CMTime(seconds: start.clip, preferredTimescale: 600), duration: .positiveInfinity)
            guard reader.startReading() else { return false }
            let began = CACurrentMediaTime() - start.clip
            var frames = 0
            while let sample = output.copyNextSampleBuffer() {
                let at = sample.presentationTimeStamp.seconds
                let early = began + at - CACurrentMediaTime()
                if early > 0 { Thread.sleep(forTimeInterval: early) }
                let time = start.played + at - start.clip
                let stopped = lock.withLock {
                    if !halted { place = Place(clip: at, played: time) }
                    return halted
                }
                guard !stopped else { return false }
                guard let pixels = sample.imageBuffer else { continue }
                frames += 1
                var image: CGImage?
                VTCreateCGImageFromCVPixelBuffer(pixels, options: nil, imageOut: &image)
                let screen = screen
                Task { @MainActor in screen.layer.contents = image }
                // A frame that is already late is shown and not looked at, as the camera drops a frame it has no time for.
                guard early > -0.012 else { continue }
                onFrame(Result { try engine.analyze(pixels) }, time)
            }
            guard frames > 0 else { return false }
            return lock.withLock {
                if !halted { place.clip = 0 }
                return !halted
            }
        }
    }
}
#endif
