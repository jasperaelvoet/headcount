import SwiftUI
import UIKit.UIGestureRecognizerSubclass

/// Redraws its content for every frame the display can show.
///
/// `TimelineView(.animation)` settles for about 60 updates a second on a 120 Hz iPhone. A display link that asks for
/// 120 gets 120, and gives the moment the frame will be on screen rather than the moment it was drawn.
struct EveryFrame<Content: View>: View {
    var paused = false
    @ViewBuilder let content: (Date) -> Content
    @State private var clock = FrameClock()

    var body: some View {
        Frame(clock: clock, content: content)
            .onAppear { clock.run(!paused) }
            .onDisappear { clock.run(false) }
            .onChange(of: paused) { clock.run(!paused) }
    }

    /// Only this is redrawn by the clock, not the view that holds it.
    private struct Frame: View {
        let clock: FrameClock
        let content: (Date) -> Content
        var body: some View { content(clock.now) }
    }
}

@MainActor @Observable
final class FrameClock {
    private(set) var now = Date.now
    @ObservationIgnored private var link: CADisplayLink?

    func run(_ on: Bool) {
        if !on {
            link?.invalidate()
            link = nil
        } else if link == nil {
            let link = CADisplayLink(target: Target(self), selector: #selector(Target.tick))
            // Nothing less than the fastest the screen has: given a range, the display drops to 80 now and then.
            let fastest = Float(UIScreen.main.maximumFramesPerSecond)
            link.preferredFrameRateRange = CAFrameRateRange(minimum: fastest, maximum: fastest, preferred: fastest)
            // Common modes, so it keeps going while a finger is down.
            link.add(to: .main, forMode: .common)
            self.link = link
        }
    }

    fileprivate func tick(_ link: CADisplayLink) {
        now = Date(timeIntervalSinceNow: max(0, link.targetTimestamp - CACurrentMediaTime()))
    }

    /// A display link keeps its target alive. This one lets go of the clock, and stops when the clock is gone.
    private final class Target: NSObject {
        weak var clock: FrameClock?
        init(_ clock: FrameClock) { self.clock = clock }
        @MainActor @objc func tick(_ link: CADisplayLink) {
            if let clock { clock.tick(link) } else { link.invalidate() }
        }
    }
}

/// Keeps the display at its fastest while something is moving.
///
/// Left to itself an iPhone shows SwiftUI animations at 80 frames a second as often as at 120. A display link that
/// asks for the fastest rate lifts everything on screen with it. It runs for a moment after every touch and every
/// change of screen and then stops, so a screen at rest costs no battery.
@MainActor
enum Pace {
    private static var link: CADisplayLink?
    private static var until = 0.0
    private static let ticker = Ticker()

    static func hold(_ seconds: Double = 1.2) {
        until = max(until, CACurrentMediaTime() + seconds)
        if link == nil {
            let new = CADisplayLink(target: ticker, selector: #selector(Ticker.tick))
            let fastest = Float(UIScreen.main.maximumFramesPerSecond)
            new.preferredFrameRateRange = CAFrameRateRange(minimum: fastest, maximum: fastest, preferred: fastest)
            new.add(to: .main, forMode: .common)
            link = new
        }
        link?.isPaused = false
    }

    /// Every touch anywhere in the app holds the pace, without taking the touch from anything.
    static func follow(_ window: UIWindow) {
        guard !(window.gestureRecognizers ?? []).contains(where: { $0 is Touches }) else { return }
        window.addGestureRecognizer(Touches())
    }

    private final class Ticker: NSObject {
        @MainActor @objc func tick(_ link: CADisplayLink) {
            if CACurrentMediaTime() > Pace.until { link.isPaused = true }
        }
    }

    /// Never recognises anything. It only sees the touches go by.
    private final class Touches: UIGestureRecognizer, UIGestureRecognizerDelegate {
        init() {
            super.init(target: nil, action: nil)
            cancelsTouchesInView = false
            delaysTouchesBegan = false
            delaysTouchesEnded = false
            delegate = self
        }
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) { Pace.hold() }
        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) { Pace.hold() }
        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { Pace.hold(); state = .failed }
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = .failed }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}
