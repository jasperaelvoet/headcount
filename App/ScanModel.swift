import HeadCountCore
import OSLog
import SwiftUI

@MainActor @Observable
final class ScanModel: Identifiable {
    struct Marker {
        let box: CGRect
        let status: HeadCounter.Status
    }

    /// Someone was just counted: their portrait flies from the face to the rule.
    struct Arrival: Identifiable {
        let id: Int
        /// Normalised box in the camera image, origin top-left.
        let box: CGRect
        let portrait: CGImage?
        /// The count this person made.
        let number: Int
    }

    enum Problem { case denied, unavailable, stopped }

    let expected: Int
    let source: any FrameSource
    /// The count as the screen shows it. The camera works on `working` many times a second; this changes only when
    /// somebody is added, flagged, merged or answered, so a frame that finds nothing new redraws nothing.
    private(set) var counter = HeadCounter(settings: .sface)
    @ObservationIgnored private var working = HeadCounter(settings: .sface)
    @ObservationIgnored private var roster: [Int] = []
    /// Eases the face markers between camera frames. Fed directly, so a frame does not pass through any view.
    @ObservationIgnored let tracker = MarkerTracker()
    /// Whether the last frame had a face in it.
    private(set) var facesInView = false
    /// True once the camera has delivered a frame.
    private(set) var started = false
    private(set) var arrivals: [Arrival] = []
    private(set) var imageSize = CGSize(width: 1080, height: 1920)
    private(set) var portraits: [Int: CGImage] = [:]
    /// Owns the pixels of every portrait, so that erasing can blank them.
    @ObservationIgnored private let vault = PortraitVault()
    private(set) var problem: Problem?
    /// Faces are in view but too blurred, dark or distant to identify.
    private(set) var struggling = false
    /// Remembered while the camera is paused, so it comes back on with it.
    private(set) var light = false
    /// 1 is the normal lens, 0.5 the ultra-wide. Remembered while the camera is paused, like the light.
    private(set) var zoom: CGFloat = 1
    /// People the teacher can see but the camera can't: asleep, facing away, hidden behind a seat.
    private(set) var addedByHand = 0
    private var facesAtHandCount = 0
    static let handLimit = 200

    /// The state before the last answer, removal or hand count.
    private struct Snapshot {
        let counter: HeadCounter
        let portraits: [Int: CGImage]
        let addedByHand: Int
        let facesAtHandCount: Int
    }
    private var previous: Snapshot?
    var canUndo: Bool { previous != nil }

    /// False as soon as scanning pauses. Frames still in flight then must not change a count someone is reviewing.
    private var running = false
    /// Tells overlapping starts apart when the app is left and reopened quickly.
    private var run = 0
    /// Finished or discarded. Nothing starts again on this count.
    @ObservationIgnored private var erased = false
    private var engine: FaceEngine?
    private var loading: Task<FaceEngine, any Error>?
    @ObservationIgnored private var failures = 0
    @ObservationIgnored private var clarity = 1.0
    @ObservationIgnored private var struggleBegan = 0.0
    @ObservationIgnored private var lastFace = 0.0
    private let log = Logger(subsystem: "com.jasperaelvoet.headcount", category: "scan")

    var counted: Int { counter.confirmedCount + addedByHand }
    var unsure: [Person] { counter.unsure }
    var advice: String { source.hasTorch && !light ? "Closer, slower, more light" : "Closer and slower" }
    var isEmpty: Bool { counted == 0 && unsure.isEmpty }

    var outcome: Outcome {
        if !unsure.isEmpty { return .unsure(unsure.count) }
        if counted > expected { return .over(counted - expected) }
        if counted < expected { return .short(expected - counted) }
        return addedByHand > 0 && counter.confirmedCount > facesAtHandCount ? .recheck(addedByHand) : .matched(expected)
    }

    init(expected: Int) {
        self.expected = expected
        source = makeFrameSource()
        source.onStop = { [weak self] reason in
            guard let self, running else { return }
            fail(.stopped, reason)
        }
    }

    /// Loads the face model off the main thread. Called as the scan screen opens, so it is ready when the camera starts.
    func warm() {
        guard !erased, engine == nil, loading == nil, let url = Bundle.main.url(forResource: "FaceEmbedder", withExtension: "mlmodelc") else { return }
        loading = Task.detached { try FaceEngine(modelURL: url) }
    }

    func start() async {
        guard !running, !erased else { return }
        running = true
        run += 1
        let this = run
        previous = nil
        problem = nil
        failures = 0
        do {
            if engine == nil {
                warm()
                guard let loading else { return fail(.unavailable, "model missing from bundle") }
                defer { self.loading = nil }
                let loaded = try await loading.value
                engine = engine ?? loaded
            }
            guard this == run, let engine else { return }
            try await source.start(engine: engine) { [weak self] result, time in
                Task { @MainActor in self?.handle(result, at: time) }
            }
            guard this == run else {
                if !running { source.stop() }
                return
            }
            source.setZoom(zoom, smoothly: false)
            source.setTorch(light)
        } catch CameraError.denied {
            guard this == run else { return }
            fail(.denied, "camera access denied")
        } catch CameraError.interrupted {
            guard this == run else { return }
            fail(.stopped, "camera did not start")
        } catch {
            guard this == run else { return }
            fail(.unavailable, error.localizedDescription)
        }
    }

    func pause() {
        running = false
        run += 1
        source.stop()
        publish()
        if facesInView { facesInView = false }
        if struggling { struggling = false }
        clarity = 1
    }

    /// Finish or Discard: every face goes now. Letting go of this object is not enough, because the system can keep
    /// a closed screen's objects in memory until some later touch. Measured: `tools/privacy/watch.sh`.
    func erase() {
        erased = true
        running = false
        run += 1
        vault.erase()
        source.erase()
        loading?.cancel()
        loading = nil
        engine = nil
        working = HeadCounter(settings: .sface)
        counter = working
        roster = []
        portraits = [:]
        arrivals = []
        previous = nil
        tracker.clear()
        addedByHand = 0
        facesAtHandCount = 0
        facesInView = false
    }

    func toggleLight() { light.toggle(); source.setTorch(light) }

    var zoomRange: ClosedRange<CGFloat> { source.zoomRange }
    var canZoom: Bool { zoomRange.upperBound > zoomRange.lowerBound }
    var hasWideLens: Bool { zoomRange.lowerBound < 0.99 }

    func setZoom(_ zoom: CGFloat, smoothly: Bool = false) {
        var zoom = min(max(zoom, zoomRange.lowerBound), zoomRange.upperBound)
        // A pinch that ends near the normal lens means the normal lens.
        if !smoothly, abs(zoom - 1) < 0.04 { zoom = 1 }
        guard zoom != self.zoom else { return }
        self.zoom = zoom
        source.setZoom(zoom, smoothly: smoothly)
    }

    /// The lens button: from the normal lens to the wide one, from anywhere else back to normal.
    func toggleLens() { setZoom(zoom == 1 && hasWideLens ? zoomRange.lowerBound : 1, smoothly: true) }

    private func fail(_ kind: Problem, _ detail: String) {
        log.error("scan stopped: \(detail, privacy: .public)")
        pause()
        problem = kind
    }

    private func handle(_ result: Result<FrameResult, any Error>, at time: Double) {
        guard running else { return }
        switch result {
        case .success(let frame):
            failures = 0
            #if DEBUG
            FrameMeter.work("frame") { receive(frame, at: time) }
            #else
            receive(frame, at: time)
            #endif
        case .failure(let error):
            // A stray bad frame is fine. A stuck scanner must not look like an empty bus.
            failures += 1
            if failures == 15 { fail(.stopped, error.localizedDescription) }
        }
    }

    private func receive(_ frame: FrameResult, at time: Double) {
        var number = counted
        let result = working.process(frame.sightings, at: time)
        publish(ifChanged: true)
        for a in result.added {
            let portrait = vault.keep(frame.portraits[a.sighting])
            portraits[a.person] = portrait
            // Unsure faces are not counted, so they do not fly.
            guard counter.counted.contains(where: { $0.id == a.person }) else { continue }
            number += 1
            arrivals.append(Arrival(id: a.person, box: frame.sightings[a.sighting].box, portrait: portrait, number: number))
        }
        // Everything below is set only when it changes: most frames must not redraw anything but the markers.
        #if DEBUG
        if !started { FrameMeter.event("firstFrame") }
        #endif
        if !started { started = true }
        if imageSize != frame.imageSize { imageSize = frame.imageSize }
        if facesInView == frame.sightings.isEmpty { facesInView = !frame.sightings.isEmpty }
        tracker.take(zip(frame.sightings, result.statuses).map { Marker(box: $0.box, status: $1) }, in: frame.imageSize)
        judgeClarity(frame.sightings, at: time)
    }

    /// Shows the working count on screen. While scanning, only when who is counted, unsure or removed has changed:
    /// what each person looks like is refined on every frame, and no view needs that.
    private func publish(ifChanged: Bool = false) {
        let now = working.people.flatMap { [$0.id, $0.possibleDuplicateOf ?? 0, $0.ignored ? 1 : 0] }
        if ifChanged, now == roster { return }
        roster = now
        counter = working
    }

    /// Slow to change its mind in both directions, so the advice does not flicker.
    private func judgeClarity(_ sightings: [Sighting], at time: Double) {
        if sightings.isEmpty {
            if time - lastFace > 2 {
                if struggling { struggling = false }
                clarity = 1
            }
            return
        }
        lastFace = time
        let clear = Double(sightings.count { $0.embedding != nil }) / Double(sightings.count)
        clarity += (clear - clarity) * 0.1
        if !struggling, clarity < 0.3 {
            struggling = true
            struggleBegan = time
        } else if struggling, clarity > 0.45, time - struggleBegan > 1.5 {
            struggling = false
        }
    }

    // MARK: Teacher corrections

    func confirm(_ p: Person) {
        remember()
        working.confirm(p.id)
        publish()
    }

    /// Keeps the portrait: a lookalike may later have to be compared with the person who was removed.
    func remove(_ p: Person) {
        remember()
        working.remove(p.id)
        publish()
    }

    func merge(_ p: Person) {
        guard let other = p.possibleDuplicateOf else { return }
        remember()
        working.merge(p.id, into: other)
        publish()
        portraits[p.id] = nil
    }

    func addByHand() {
        guard addedByHand < Self.handLimit else { return }
        remember()
        addedByHand += 1
        facesAtHandCount = counter.confirmedCount
    }

    /// Never below zero, however fast the taps come.
    func removeByHand() {
        guard addedByHand > 0 else { return }
        remember()
        addedByHand -= 1
        facesAtHandCount = counter.confirmedCount
    }

    /// Takes back the last thing the teacher did, whichever it was.
    func undo() {
        guard let previous else { return }
        working = previous.counter
        publish()
        portraits = previous.portraits
        addedByHand = previous.addedByHand
        facesAtHandCount = previous.facesAtHandCount
        self.previous = nil
    }

    private func remember() {
        previous = Snapshot(counter: working, portraits: portraits, addedByHand: addedByHand, facesAtHandCount: facesAtHandCount)
    }
}
