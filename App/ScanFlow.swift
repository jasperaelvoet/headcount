import Accessibility
import HeadCountCore
import SwiftUI

enum Phase { case scanning, checking, result }

/// Camera, Check and Result are three states of one screen. The camera stays underneath, frozen, while the other two
/// are up, and the readout and the rule travel between them instead of being rebuilt.
struct ScanFlow: View {
    let scan: ScanModel
    /// False while the screen is built out of sight, before the opening circle has covered Start.
    var seen = true
    let close: () -> Void

    @State private var stage = Stage()
    /// The screen before this one. The next screen waits for the readout that travels in from it.
    @State private var cameFrom = Phase.scanning
    @State private var discarding = false
    @State private var finishing = false
    @State private var erasing = false
    /// When everyone got counted. The rules sweep green from this moment.
    @State private var sweep: Date?
    @State private var cheers = 0
    @State private var wide = false
    /// The camera fills the screen, so the window is dark and the status bar white. Not while Start or the paper
    /// screens are still in sight: the window's appearance repaints everything in it at once.
    @State private var night = false
    /// The appearance outside the camera. Check and Result keep it while they fade over the dark window.
    @State private var day: ColorScheme?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.dynamicTypeSize) private var textSize

    private var phase: Phase { stage.phase }
    private var checking: Bool { phase != .scanning }
    private var title: String { scan.outcome.title(scanning: !checking) }
    /// Everyone is counted, and the number on screen says so too: no portrait is still on its way to the rule.
    private var matched: Bool { scan.outcome(showing: stage.shown(scan), said: stage.said).isMatched }

    var body: some View {
        ZStack {
            ScanView(scan: scan, stage: stage, live: !checking, sweep: sweep, wide: wide,
                     leave: { tapped { if scan.isEmpty { leave() } else { discarding = true } } },
                     stop: { tapped { go(scan.unsure.isEmpty ? .result : .checking) } })
                // The camera screen is always dark.
                .environment(\.colorScheme, .dark)
                .accessibilityHidden(checking)
            if checking {
                // The paper is down before the next screen draws on it: the camera's chip and shutter never show
                // through the words and buttons that take their place.
                Color.paper.ignoresSafeArea()
                    // Building the next screen holds the display for a few refreshes. The fade starts after them,
                    // whole, instead of partway through.
                    .transition(still ? .opacity : .asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.14).delay(0.04)),
                                                               removal: .opacity.animation(.easeOut(duration: 0.25))))
                    .zIndex(1)
                    .environment(\.colorScheme, day ?? scheme)
            }
            // Fixed layers: a screen that is fading out would otherwise drop behind the paper and vanish at once.
            Group {
                switch phase {
                case .scanning: EmptyView()
                case .checking:
                    CheckView(scan: scan, stage: stage, sweep: sweep, wide: wide, back: { tapped { go(.scanning) } },
                              // The answer's follow-up runs half a second later. By then the teacher may have left.
                              done: { if phase == .checking { go(.result) } })
                        .transition(arrival(after: cameFrom == .result ? 0.34 : 0.12))
                case .result:
                    ResultView(scan: scan, stage: stage, sweep: sweep, wide: wide, erasing: erasing,
                               rescan: { tapped { go(.scanning) } }, finish: { tapped(finish) })
                        .transition(arrival(after: 0.34))
                }
            }
            .zIndex(2)
            .environment(\.colorScheme, day ?? scheme)
            Travellers(scan: scan, stage: stage, sweep: sweep).zIndex(3)
                .environment(\.colorScheme, day ?? scheme)
        }
        .onChange(of: scheme, initial: true) { if !night { day = scheme } }
        .onGeometryChange(for: Bool.self) { $0.size.width > Metrics.wide } action: { wide = $0 }
        .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { stage.insets = $0 }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .preferredColorScheme(night ? .dark : nil)
        .hidesFacesWhenInactive()
        .modifier(ScanFeedback(scan: scan, checking: checking))
        .sensoryFeedback(.success, trigger: cheers)
        .alert("Discard this count?", isPresented: $discarding) {
            Button("Discard", role: .destructive, action: leave)
            Button("Cancel", role: .cancel) {}
        }
        .alert(finishQuestion, isPresented: $finishing) {
            Button("Finish", role: .destructive, action: erase)
            Button("Cancel", role: .cancel) {}
        } message: {
            if case .recheck = scan.outcome { Text("Make sure they aren't in the faces too") }
        }
        .task(id: seen) {
            scan.warm()
            guard seen else { return }
            // With Reduce Motion the screen fades in over Start: the dark window waits until Start is out of sight.
            // Otherwise the display is already black when this screen appears.
            if still { try? await Task.sleep(for: .seconds(0.3)) }
            // Only if the camera is still the screen in front, and the app still is too.
            guard !Task.isCancelled, phase == .scanning else { return }
            #if DEBUG
            FrameMeter.event("night")
            #endif
            night = true
            if UIApplication.shared.applicationState == .active { await scan.start() }
        }
        #if DEBUG
        // Development only: `-demoStop 12` walks through the screens by itself after that many seconds, for measurements.
        .task {
            let after = UserDefaults.standard.double(forKey: "demoStop")
            guard after > 0 else { return }
            try? await Task.sleep(for: .seconds(after))
            for next in [Phase.checking, .result, .scanning, .result] {
                FrameMeter.event("go \(next)")
                go(next)
                try? await Task.sleep(for: .seconds(2))
            }
        }
        #endif
        .onAppear {
            stage.changed = .now
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear {
            scan.pause()
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onChange(of: checking) { _, now in
            if now { scan.pause() } else { Task { await scan.start() } }
        }
        .onChange(of: scenePhase) { _, now in
            guard !checking else { return }
            if now == .active { Task { await scan.start() } } else if now == .background { scan.pause() }
        }
        .onChange(of: matched) { _, now in
            // Matched by an answer on Check: the payoff waits for Result, which follows at once.
            stage.said = now
            if !now { sweep = nil } else if phase != .checking { celebrate() }
        }
        // Undo can bring a question back. Finish must not be reachable while one is open.
        .onChange(of: scan.unsure.isEmpty) { _, none in
            if phase == .result, !none { go(.checking) }
        }
        .onChange(of: title) { if checking { AccessibilityNotification.Announcement(title).post() } }
    }

    private var finishQuestion: String {
        if case .recheck(let n) = scan.outcome { return "Finish with \(n) added by hand?" }
        return "Finish with \(title)?"
    }

    // MARK: Moving between the three states

    /// A button that changes the screen. The second tap of a double tap lands on whatever took the first button's
    /// place (Start becomes Stop, "Scan" becomes Close), so these ignore taps for a moment after the screen changed.
    private func tapped(_ action: () -> Void) {
        guard !stage.settling else { return }
        action()
    }

    /// A screen leaves quickly and the next one waits for the readout: nothing is drawn under the number on its way.
    private func arrival(after delay: Double) -> AnyTransition {
        still ? .opacity : .asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.2).delay(delay)),
                                       removal: .opacity.animation(.easeOut(duration: 0.12)))
    }

    /// What the system is set to, whatever this window is forced to while the camera is up.
    private var system: ColorScheme {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        return scene.map { $0.traitCollection.userInterfaceStyle == .dark ? .dark : .light } ?? scheme
    }

    private func go(_ next: Phase) {
        guard next != phase, !erasing else { return }
        // Tiles, sweeps and the payoff go on for a while after the screens have changed places.
        Pace.hold(2.5)
        let from = phase
        stage.changed = .now
        cameFrom = from
        night = false
        // The appearance may have changed while the camera kept the window dark.
        if from == .scanning { day = system }
        if next == .scanning {
            Task {
                // Once the paper has faded off the camera.
                try? await Task.sleep(for: .seconds(0.25))
                if phase == .scanning { night = true }
            }
        }
        guard !still else {
            withAnimation(.easeInOut(duration: 0.25)) { stage.phase = next }
            if next == .result, scan.outcome.isMatched, sweep == nil { celebrate() }
            return
        }
        // The travelling copies take over from the resting ones in the same frame. With large text Check has no rule:
        // then the rule stays with its screen and only the number travels.
        stage.flight = Flight(from: from, to: next, rule: !(textSize.isAccessibilitySize && (from == .checking || next == .checking)))
        withAnimation(.travel) { stage.phase = next }
        // A rule that already swept green on the camera arrives green.
        if next == .result, scan.outcome.isMatched, sweep == nil { celebrate(after: 0.25) }
        Task {
            // One turn of the run loop: the destination has been laid out and reported where its readout sits.
            try? await Task.sleep(for: .milliseconds(20))
            guard stage.frames[Slot(phase: next, part: .readout)] != nil else { return stage.flight = nil }
            withAnimation(.travel, completionCriteria: .removed) {
                stage.flight?.landed = true
            } completion: {
                if stage.flight?.to == next { stage.flight = nil }
            }
            // The spring is where it is going well before it has fully come to rest.
            try? await Task.sleep(for: .seconds(0.5))
            if stage.flight?.to == next { stage.flight?.arrived = true }
        }
    }

    /// The payoff: the rule sweeps green, then a success tap.
    private func celebrate(after delay: Double = 0) {
        let start = Date.now.addingTimeInterval(delay)
        sweep = start
        Task {
            try? await Task.sleep(for: .seconds(delay + RuleLayout(total: scan.expected, width: 0).sweepTime))
            if sweep == start, scan.outcome.isMatched { cheers += 1 }
        }
    }

    private func finish() {
        // No Finish until everyone is resolved.
        guard scan.unsure.isEmpty, !erasing else { return }
        if scan.outcome.isMatched { erase() } else { finishing = true }
    }

    /// The portraits visibly empty out before the screen closes.
    private func erase() {
        guard !still else { return leave() }
        erasing = true
        Task {
            try? await Task.sleep(for: .seconds(0.45))
            leave()
        }
    }

    /// Back into the Start disc. Start follows the system appearance again before it comes into sight.
    private func leave() {
        night = false
        close()
    }
}

// MARK: Travelling parts

enum Part { case readout, rule }

struct Slot: Hashable {
    let phase: Phase
    let part: Part
}

struct Flight {
    let from: Phase
    let to: Phase
    /// Whether the rule travels along with the number.
    var rule = true
    var landed = false
    /// In place, give or take the last settling of the spring.
    var arrived = false
}

/// Where the readout and the rule rest on each screen, so one copy of each can travel from screen to screen.
@MainActor @Observable
final class Stage {
    var frames: [Slot: CGRect] = [:]
    var flight: Flight?
    /// Counts the payoffs of "everyone counted". The number pulses with each, whichever copy of it is showing.
    var payoff = 0
    /// The screen in front. A screen that is fading out checks it before it acts.
    var phase = Phase.scanning
    /// When the screen in front last changed.
    var changed = Date.now
    var settling: Bool { since < 0.6 }
    /// Seconds since the screen in front changed.
    var since: Double { -changed.timeIntervalSinceNow }
    /// Portraits on their way from a face to the rule. Their people show in the count when they land.
    var flying: [ScanModel.Arrival] = []
    /// How many of the camera's arrivals the screen has dealt with.
    var seen = 0
    /// The screen has said that everyone is here, about the number it still shows.
    var said = false
    /// The whole screen's safe area. A foldable has none at the top and a strip for the clock down one side.
    var insets = EdgeInsets()
    /// Top controls stay 16 pt from the physical edge, also where no status bar pushes them down.
    var topGap: CGFloat { max(16 - insets.top, 2) }

    /// The count on screen: it rolls up when a portrait lands, not when it takes off. People counted in this very
    /// update have no portrait in the air yet and must not show for a frame either.
    func shown(_ scan: ScanModel) -> Int { max(scan.counted - flying.count - max(scan.arrivals.count - seen, 0), 0) }

    init() {
        // Known before the first frame, so nothing shifts while the screen opens.
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        if let i = window?.safeAreaInsets { insets = EdgeInsets(top: i.top, leading: i.left, bottom: i.bottom, trailing: i.right) }
    }
}

extension View {
    /// Marks where a screen keeps its readout or rule. The resting copy hides while one travels.
    func slot(_ part: Part, of phase: Phase, on stage: Stage) -> some View {
        let away = stage.flight.map { part == .readout || $0.rule } ?? false
        return onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { stage.frames[Slot(phase: phase, part: part)] = $0 }
            .opacity(away ? 0 : 1)
            .transaction(value: away) { $0.animation = nil }
    }
}

extension Readout.Style {
    static func resting(_ phase: Phase, expected: Int, largeText: Bool, checkSmall: CGFloat) -> Self {
        switch phase {
        case .scanning: .scanning(expected)
        case .checking: .checking(small: checkSmall)
        case .result: .result(expected, largeText: largeText)
        }
    }
}

extension ScanModel {
    /// The rule as each screen shows it.
    func rule(_ phase: Phase, sweep: Date?, counted shown: Int? = nil, said: Bool = false, pops: [Rule.Pop] = []) -> Rule {
        let counted = shown ?? counted
        var flagged = 0..<0
        // Past the expected number is amber, unsure faces or not. So are hand counts that are due a recheck.
        if counted > expected { flagged = expected..<counted } else if case .recheck(let n) = outcome { flagged = max(counted - n, 0)..<counted }
        return Rule(expected: expected, counted: counted, unsure: unsure.count, flagged: flagged,
                    missing: phase == .result && outcome.isShort, pointer: phase == .checking && !unsure.isEmpty ? counted : nil,
                    sweep: outcome(showing: counted, said: said).isMatched ? sweep : nil, pops: pops,
                    tone: phase == .scanning ? 0 : 1)
    }

    /// The outcome as the camera screen shows it. The number there waits for the portraits that are still in the air,
    /// and the chip, the shutter's word and the green sweep wait with it: the screen never says "Everyone" beside
    /// "21 of 22". Unsure faces do not fly, so their chip is always current.
    func outcome(showing shown: Int, said: Bool = false) -> Outcome {
        let real = outcome
        if shown >= counted { return real }
        if case .unsure = real { return real }
        // One more is in the air. If the count stood at the expected number and the screen said so, that stands
        // until they land: "22 of 22" does not lose its word for the length of a flight.
        if shown == expected, said { return .matched(expected) }
        // Otherwise there is nothing to say on the way past that number: "0 to go" has no chip.
        return shown > expected ? .over(shown - expected) : .short(expected - shown)
    }
}

/// The readout and rule on their way from one screen to the next, drawn above both in screen coordinates.
private struct Travellers: View {
    let scan: ScanModel
    let stage: Stage
    let sweep: Date?
    @Environment(\.dynamicTypeSize) private var textSize
    @ScaledMetric(relativeTo: .body) private var ofSize: CGFloat = 17

    var body: some View {
        if let flight = stage.flight {
            let at = flight.landed ? flight.to : flight.from
            // Between the camera and the result the missing ticks turn red as the paper comes, not before it.
            let ends: Set<Phase> = [flight.from, flight.to]
            ZStack(alignment: .topLeading) {
                if let frame = stage.frames[Slot(phase: at, part: .readout)] {
                    Readout(count: scan.counted, expected: scan.expected,
                            style: .resting(at, expected: scan.expected, largeText: textSize.isAccessibilitySize, checkSmall: ofSize))
                        .pulse(on: stage.payoff)
                        .offset(x: frame.minX, y: frame.minY)
                }
                if flight.rule, let frame = stage.frames[Slot(phase: at, part: .rule)] {
                    scan.rule(ends == [.scanning, .result] ? .result : flight.to, sweep: sweep)
                        .tone(at == .scanning ? 0 : 1)
                        .frame(width: frame.width)
                        .offset(x: frame.minX, y: frame.minY)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .transition(.identity)
        }
    }
}

/// The number swells once: 1 to 1.04 to 1.
private struct Pulse: ViewModifier {
    let trigger: Int

    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: 1.0, trigger: trigger) { number, scale in
            number.scaleEffect(scale, anchor: .leading)
        } keyframes: { _ in
            CubicKeyframe(1.04, duration: 0.18)
            CubicKeyframe(1.0, duration: 0.25)
        }
    }
}

extension View {
    func pulse(on trigger: Int) -> some View { modifier(Pulse(trigger: trigger)) }
}

extension Rule {
    func tone(_ tone: CGFloat) -> Rule {
        var copy = self
        copy.tone = tone
        return copy
    }
}

// MARK: Feedback

/// Haptics and VoiceOver for what changes while the teacher looks at the group, not the phone. Silent while checking.
private struct ScanFeedback: ViewModifier {
    let scan: ScanModel
    let checking: Bool

    func body(content: Content) -> some View {
        content
            // "Everyone counted" is felt at the end of the green sweep instead.
            .sensoryFeedback(trigger: scan.outcome) { old, now in
                guard !checking, !now.isMatched else { return nil }
                return alerts(from: old, to: now) ? .warning : nil
            }
            .sensoryFeedback(.warning, trigger: scan.struggling) { $1 && !checking }
            .sensoryFeedback(.error, trigger: scan.problem) { $1 == .stopped }
            .onChange(of: scan.outcome) { old, now in
                guard !checking else { return }
                var speak = alerts(from: old, to: now)
                switch (old, now) {
                case (_, .matched): speak = true
                case (.unsure, .unsure): break
                case (_, .unsure): speak = true
                default: break
                }
                if speak { AccessibilityNotification.Announcement(now.title(scanning: true)).post() }
            }
            .onChange(of: scan.struggling) { _, now in
                if now { AccessibilityNotification.Announcement(scan.advice).post() }
            }
    }

    /// Too many, needs a recheck, or "all counted" turned out not to be true after all.
    private func alerts(from old: Outcome, to now: Outcome) -> Bool {
        if case .matched = old { return true }
        switch (old, now) {
        case (.over, .over), (.recheck, .recheck): return false
        case (_, .over), (_, .recheck): return true
        default: return false
        }
    }
}
