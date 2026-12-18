#if DEBUG
import SwiftUI

/// Development only. `-frameMeter YES` writes, second by second, how well the app keeps up with the display to
/// Documents/frames.json: frames the main thread was ready for, the worst gap, and how often the face markers redrew.
@MainActor
final class FrameMeter: NSObject {
    static let shared = FrameMeter()
    private var link: CADisplayLink?
    private var last = 0.0
    private var gaps: [Double] = []
    private var counts: [String: Int] = [:]
    private var notes: [String: String] = [:]
    private var seconds: [[String: Double]] = []
    private var secondBegan = 0.0
    private var lastWall = 0.0
    private var began = 0.0
    /// Every late frame and every named moment, in seconds since the meter started.
    private var log: [[String: Any]] = []
    nonisolated static func event(_ what: String) {
        let at = CACurrentMediaTime()
        Task { @MainActor in shared.log.append(["t": at - shared.began, "event": what]) }
    }
    /// When each kind of work last ran, and how long the longest took this second. Main thread only.
    nonisolated(unsafe) private static var ran: [String: Double] = [:]
    nonisolated(unsafe) private static var longest: [String: Double] = [:]

    /// Times a piece of main-thread work, so a late frame can be put down to what ran just before it.
    nonisolated static func work<T>(_ what: String, _ body: () throws -> T) rethrows -> T {
        let began = CACurrentMediaTime()
        defer {
            let now = CACurrentMediaTime()
            ran[what] = now
            longest[what] = max(longest[what] ?? 0, now - began)
        }
        return try body()
    }

    func start() {
        guard UserDefaults.standard.bool(forKey: "frameMeter"), link == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
        began = CACurrentMediaTime()
    }

    /// Called from a drawing closure, once for every redraw.
    nonisolated func drew() { Self.count("markerDraws") }
    /// Counts something that happens many times a second, from any thread.
    nonisolated static func count(_ what: String) { Task { @MainActor in shared.counts[what, default: 0] += 1 } }
    nonisolated static func note(_ key: String, _ value: String) { Task { @MainActor in shared.notes[key] = value } }

    @objc private func tick(_ link: CADisplayLink) {
        let wall = CACurrentMediaTime()
        if last > 0 {
            gaps.append(link.timestamp - last)
            if link.timestamp - last > 0.0125 {
                log.append(["t": wall - began, "lateMs": (link.timestamp - last) * 1000])
                let causes = Self.ran.filter { $0.value > lastWall - 0.009 }.keys
                for what in causes { counts["lateAfter." + what, default: 0] += 1 }
                if causes.isEmpty { counts["lateAfter.nothing", default: 0] += 1 }
            }
        } else { secondBegan = link.timestamp }
        lastWall = wall
        last = link.timestamp
        guard link.timestamp - secondBegan >= 1 else { return }
        let span = link.timestamp - secondBegan
        var second = ["fps": Double(gaps.count) / span, "worstMs": (gaps.max() ?? 0) * 1000, "late": Double(gaps.count { $0 > 0.0125 })]
        for (what, n) in counts { second[what] = what.hasPrefix("lateAfter") ? Double(n) : Double(n) / span }
        for (what, t) in Self.longest { second["ms." + what] = t * 1000 }
        Self.longest.removeAll(keepingCapacity: true)
        seconds.append(second)
        gaps.removeAll(keepingCapacity: true)
        counts.removeAll(keepingCapacity: true)
        secondBegan = link.timestamp
        let report: [String: Any] = ["screenMaxFPS": UIScreen.main.maximumFramesPerSecond, "seconds": seconds, "notes": notes, "log": log]
        guard let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
              let data = try? JSONSerialization.data(withJSONObject: report) else { return }
        // Written off the main thread: the meter must not cause the late frames it counts.
        let file = folder.appendingPathComponent("frames.json")
        DispatchQueue.global(qos: .utility).async { try? data.write(to: file) }
    }
}
#endif
