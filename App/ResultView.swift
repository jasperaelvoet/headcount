import HeadCountCore
import SwiftUI

/// The reading: everyone here, or how many are missing, and every counted face to check it against.
struct ResultView: View {
    let scan: ScanModel
    let stage: Stage
    let sweep: Date?
    let wide: Bool
    /// Finish was tapped: the portraits empty out before the screen closes.
    let erasing: Bool
    let rescan: () -> Void
    let finish: () -> Void

    private struct Opened {
        let person: Person
        /// The tile it came from, in screen coordinates.
        let from: CGRect
    }

    private enum Tile: Identifiable {
        /// A face with its place in the grid, newest first, for VoiceOver.
        case empty(Int), more(Int), hand(Int), face(Person, Int)
        var id: String {
            switch self {
            case .empty(let i): "empty \(i)"
            case .more: "more"
            case .hand(let i): "hand \(i)"
            case .face(let p, _): "face \(p.id)"
            }
        }
    }

    /// When the payoff may play: there is a sweep, and the readout has arrived.
    private struct Cue: Hashable {
        let sweep: Date?
        let landed: Bool
    }

    /// The last tap that did something: what it did, when, and what it landed on.
    private struct Tap {
        let kind: Touch
        let at: Date
        let place: CGRect
    }

    @State private var opened: Opened?
    @State private var columns = 6
    @State private var taps = 0
    @State private var paid: Date?
    @State private var last: Tap?
    /// When a tap was last dropped for hammering on the spot of the one before.
    @State private var dropped = Date.distantPast
    /// A run of taps on one spot: each within a second of the one before, whether it counted or not. This is when
    /// the latest came, and whether the run has removed a face.
    @State private var touched = Date.distantPast
    @State private var removedInRun = false
    /// The last tap that arrived with the screen, left over from the one before.
    @State private var carried = Date.distantPast
    /// Result opened on "everyone counted": the grid is not there yet, and the wave of the payoff brings it in.
    @State private var waiting: Bool
    /// Payoffs that reached a grid already on screen. Its tiles dip and pop.
    @State private var dips = 0
    @ScaledMetric(relativeTo: .body) private var tile: CGFloat = 54
    @ScaledMetric(relativeTo: .largeTitle) private var loud: CGFloat = 40
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.dynamicTypeSize) private var textSize

    private var large: Bool { textSize.isAccessibilitySize }

    init(scan: ScanModel, stage: Stage, sweep: Date?, wide: Bool, erasing: Bool, rescan: @escaping () -> Void, finish: @escaping () -> Void) {
        self.scan = scan
        self.stage = stage
        self.sweep = sweep
        self.wide = wide
        self.erasing = erasing
        self.rescan = rescan
        self.finish = finish
        _waiting = State(initialValue: scan.outcome.isMatched && !UIAccessibility.isReduceMotionEnabled)
    }

    private var tiles: [Tile] {
        var all: [Tile] = []
        // Empty places first, one row at most: what is missing is the news.
        if case .short(let n) = scan.outcome {
            let places = min(n, columns)
            all += (0..<places).map { $0 == places - 1 && n > places ? .more(n - places + 1) : .empty($0) }
        }
        all += (0..<max(scan.addedByHand, 0)).reversed().map(Tile.hand)
        // Newest first: a wrong "Two people" is then the first face to undo.
        return all + scan.counter.counted.reversed().enumerated().map { .face($1, $0 + 1) }
    }

    var body: some View {
        Group {
            if wide { wideLayout } else { layout }
        }
        .safeAreaBar(edge: .top) {
            if !wide { top }
        }
        // The face that is open is all there is, for VoiceOver too.
        .accessibilityHidden(opened != nil)
        .overlay {
            if let opened {
                FaceDetail(image: scan.portraits[opened.person.id], from: opened.from, allow: allow) {
                    taps += 1
                    withAnimation(.snap) { scan.remove(opened.person) }
                } closed: { self.opened = nil }
            }
        }
        .allowsHitTesting(!erasing)
        .sensoryFeedback(.selection, trigger: taps)
        .animation(.snap, value: tiles.map(\.id))
        .animation(.snap, value: scan.outcome)
        // The payoff comes with the green sweep, whether Result opens on it or an answer or a hand count gets there,
        // and only once the travelling number is in place: the wave, the bounce and the pulse play on a screen that
        // has arrived.
        .task(id: Cue(sweep: sweep, landed: stage.flight?.arrived ?? true)) {
            guard let sweep, stage.flight?.arrived ?? true, paid != sweep, scan.outcome.isMatched, !still else { return }
            try? await Task.sleep(for: .seconds(max(sweep.timeIntervalSinceNow, 0.05)))
            guard !Task.isCancelled else { return }
            paid = sweep
            if waiting { waiting = false } else { dips += 1 }
            stage.payoff += 1
        }
        // Whatever becomes of the payoff, the faces never stay away.
        .task {
            try? await Task.sleep(for: .seconds(1.6))
            waiting = false
        }
    }

    // MARK: Layouts

    private var layout: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                summary
                counted
            }
            .padding(.horizontal, Metrics.margin)
            .padding(.top, 6)
            .padding(.bottom, 20)
        }
        .scrollDisabled(stage.flight != nil)
        // No system blur at either end: it would smear the number over a third of the screen. Paper instead.
        .scrollEdgeEffectHidden(true, for: .all)
        .safeAreaBar(edge: .bottom) {
            bar.padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 10)
                // The faces end in paper well above the buttons. Nothing shows through them or meets their edge.
                .background {
                    VStack(spacing: 0) {
                        LinearGradient(colors: [.paper.opacity(0), .paper], startPoint: .top, endPoint: .bottom).frame(height: 48)
                        Color.paper
                    }
                    .padding(.top, -48)
                    .ignoresSafeArea(edges: .bottom)
                    .allowsHitTesting(false)
                }
        }
    }

    /// Unfolded: the reading stays put on the left with its buttons; the faces scroll on the right. Both columns start
    /// on one line, the top of the number.
    private var wideLayout: some View {
        HStack(alignment: .top, spacing: 36) {
            VStack(alignment: .leading, spacing: 0) {
                summary
                Spacer(minLength: 16)
                bar
            }
            .frame(width: 340)
            .padding(.bottom, 16)
            ScrollView {
                counted.padding(.bottom, 20)
            }
            .scrollEdgeEffectHidden(true, for: .all)
        }
        .padding(.horizontal, Metrics.margin)
        .padding(.top, stage.topGap + 16)
    }

    private var top: some View {
        HStack {
            Spacer()
            if scan.canUndo {
                Button(action: undo) { Label("Undo", systemImage: "arrow.uturn.backward") }
                    .buttonStyle(GlassCapsule())
                    .transition(.opacity)
            }
        }
        .frame(minHeight: 44)
        .padding(.horizontal, 16)
        .padding(.top, stage.topGap)
        // What scrolls up goes under paper at the status bar, and only there.
        .background(alignment: .top) {
            // Solid over the clock, then a short fade: a clean edge, where half-hidden digits would read as a smear.
            let bar = stage.insets.top, height = bar + 12
            LinearGradient(stops: [.init(color: .paper, location: 0), .init(color: .paper, location: bar / height),
                                   .init(color: .paper.opacity(0), location: 1)], startPoint: .top, endPoint: .bottom)
                .frame(height: height)
                .offset(y: -bar)
                .allowsHitTesting(false)
        }
        .animation(.snap, value: scan.canUndo)
    }

    private func undo() {
        guard stage.phase == .result, opened == nil, scan.canUndo else { return }
        taps += 1
        withAnimation(.snap) { scan.undo() }
    }

    // MARK: The reading

    private var summary: some View {
        let outcome = scan.outcome
        return VStack(alignment: .leading, spacing: 0) {
            // Always the counted number, never the missing one.
            Readout(count: scan.counted, expected: scan.expected, style: .result(scan.expected, largeText: large))
                .slot(.readout, of: .result, on: stage)
                .pulse(on: stage.payoff)
            VStack(alignment: .leading, spacing: 6) {
                // Big, with a symbol: the state never depends on colour alone.
                HStack(alignment: .center, spacing: 10) {
                    StateDisc(outcome: outcome, size: outcome.isShort ? loud * 0.9 : loud * 0.75)
                        .symbolEffect(.bounce, value: stage.payoff)
                    Text(outcome.headline)
                        .font(.system(size: outcome.isShort ? loud : loud * 0.75, weight: .bold))
                        .foregroundStyle(outcome.isShort ? Color.missing : outcome.isMatched ? Color.ink : Color.unsure)
                        .rolls()
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                Text(outcome.help).font(.subheadline).foregroundStyle(Color.ink2)
            }
            .padding(.top, 18)
            // "6 missing" rolls to "5 missing", but a different verdict replaces the old one as a whole.
            .id(outcome.help)
            .transition(.blurReplace)
            scan.rule(.result, sweep: sweep)
                .slot(.rule, of: .result, on: stage)
                .padding(.top, 20)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Faces

    private var counted: some View {
        let title = Text("Counted").font(.footnote.weight(.semibold)).foregroundStyle(Color.ink)
            .accessibilityAddTraits(.isHeader)
        let actions = HStack(spacing: 8) {
            // Unfolded there is no top bar: Undo sits here, in the same quiet capsule as its neighbour.
            if wide, scan.canUndo {
                Button(action: undo) { Label("Undo", systemImage: "arrow.uturn.backward") }
                    .transition(.opacity)
            }
            // Adding a sleeping child is a main action, so it gets a label.
            PlacedButton(action: add) { Label("Add by hand", systemImage: "plus") }
                .disabled(scan.addedByHand >= ScanModel.handLimit)
        }
        return VStack(alignment: .leading, spacing: 12) {
            // One line; with large text the buttons go under the title before a label wraps.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    title
                    Spacer(minLength: 8)
                    actions
                }
                VStack(alignment: .leading, spacing: 8) {
                    title
                    actions
                }
            }
            .buttonStyle(QuietCapsule())
            .animation(.snap, value: scan.canUndo)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: tile), spacing: 6)], spacing: 6) {
                let all = tiles
                ForEach(Array(all.enumerated()), id: \.element.id) { index, item in
                    view(for: item, at: index, of: all.count)
                        .modifier(Wave(index: index, dips: dips, hidden: waiting))
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            }
            .onGeometryChange(for: Int.self) { [tile] in max(1, Int(($0.size.width + 6) / (tile + 6))) } action: { columns = $0 }
        }
    }

    @ViewBuilder private func view(for item: Tile, at index: Int, of count: Int) -> some View {
        switch item {
        case .empty:
            PlacedButton(action: add) { EmptyPlace { Image(systemName: "plus").font(.system(size: tile / 3, weight: .semibold)) } }
                .buttonStyle(Pressable())
                .accessibilityLabel("Empty place")
                .accessibilityHint("Adds a person by hand")
        case .more(let n):
            PlacedButton(action: add) {
                EmptyPlace { Text(verbatim: "+\(n)").font(.system(size: tile * 0.3, weight: .bold)).monospacedDigit().minimumScaleFactor(0.6) }
            }
            .buttonStyle(Pressable())
            .accessibilityLabel("\(n) more empty places")
            .accessibilityHint("Adds a person by hand")
        case .hand:
            PlacedButton(action: removeHand) {
                Color.wash.aspectRatio(1, contentMode: .fit)
                    .overlay { Image(systemName: "hand.raised.fill").font(.system(size: tile * 0.35)).foregroundStyle(Color.ink2) }
                    .clipShape(.rect(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(Pressable())
            .accessibilityLabel("Added by hand")
            .accessibilityHint("Removes from count")
        case .face(let person, let place):
            FaceTile(image: scan.portraits[person.id], lifted: opened?.person.id == person.id,
                     // Reverse order, about 0.4 s in all, so the erase is visible.
                     erased: erasing, eraseDelay: Double(count - 1 - index) / Double(max(count, 1)) * 0.28) { frame in
                open(person, from: frame)
            }
            // By place, not by the counter's own numbering, which skips and runs past the count.
            .accessibilityLabel("Counted person \(place) of \(scan.counter.counted.count)")
            .accessibilityHint("Opens the face. From there you can remove it from the count.")
        }
    }

    /// The grid takes no tap while the screen arrives: one tap too many at the end of a run of answers on Check lands
    /// where the faces are. Taps that carry on in that rhythm are part of the same run and do nothing either, for a
    /// moment: after that the screen has been seen, and a tap is meant.
    private var busy: Bool {
        if stage.phase != .result || opened != nil { return true }
        let now = Date.now
        guard stage.since < 1 || stage.since < 2.5 && now.timeIntervalSince(carried) < 0.9 else { return false }
        carried = now
        return true
    }

    /// A tapped tile is replaced by another kind of tile under the same finger, and the button that removes a face
    /// sits over the faces. So a run of taps on one spot does one kind of thing. Only a tap of another kind on the
    /// spot of the last one is in question; a tap anywhere else was aimed, and counts at once.
    ///
    /// On that spot, a tap that would change the count waits for the taps to stop: each one that is dropped keeps the
    /// run going, so quick taps never take back the person just added or remove the face just opened. And one run
    /// removes one face at most, however long it goes on and whatever its pace. Opening and closing a face are
    /// harmless and only wait a fixed time after the tap that counted, however many taps follow: "Keep" and the next
    /// face answer as soon as that time is over. Adding five people with five quick taps works.
    private func allow(_ kind: Touch, at place: CGRect) -> Bool {
        let now = Date.now
        let onSpot = last.map { place.insetBy(dx: -8, dy: -8).intersects($0.place) } ?? false
        let running = onSpot && now.timeIntervalSince(touched) < 1
        if !running { removedInRun = false }
        touched = now
        if let last, onSpot, last.kind != kind {
            switch kind {
            case .open:
                if now.timeIntervalSince(last.at) < last.kind.pause { return false }
            case .close:
                if now.timeIntervalSince(last.at) < 0.45 { return false }
            case .add, .unadd, .remove:
                if now.timeIntervalSince(max(last.at, dropped)) < last.kind.pause {
                    dropped = now
                    return false
                }
            }
        }
        if kind == .remove {
            if removedInRun { return false }
            removedInRun = true
        }
        // Closing starts nothing of its own: the next face may be opened at once.
        if kind != .close { last = Tap(kind: kind, at: now, place: place) }
        return true
    }

    // A tap that would do nothing anyway is not judged, so it cannot hold up the next one that would.

    private func add(at place: CGRect) {
        guard !busy, scan.addedByHand < ScanModel.handLimit, allow(.add, at: place) else { return }
        taps += 1
        scan.addByHand()
    }

    private func removeHand(at place: CGRect) {
        guard !busy, scan.addedByHand > 0, allow(.unadd, at: place) else { return }
        taps += 1
        scan.removeByHand()
    }

    private func open(_ person: Person, from frame: CGRect) {
        guard !busy, allow(.open, at: frame) else { return }
        opened = Opened(person: person, from: frame)
    }

    // MARK: Actions

    private var bar: some View {
        let matched = scan.outcome.isMatched, short = scan.outcome.isShort
        let side = HStack(spacing: 10) {
            BarButton(title: short ? "Scan again" : "Scan more", solid: short, fills: !matched, oneLine: true, action: rescan)
            BarButton(title: matched ? "Finish and erase faces" : "Finish", solid: matched, fills: true, oneLine: true, action: finish)
        }
        // The one the teacher most likely wants is solid ink, and on top when they stack.
        let stacked = VStack(spacing: 10) {
            if short { BarButton(title: "Scan again", solid: true, fills: true, action: rescan) }
            BarButton(title: matched ? "Finish and erase faces" : "Finish", solid: matched, fills: true, action: finish)
            if !short { BarButton(title: "Scan more", solid: false, fills: true, action: rescan) }
        }
        // Buttons that must stay on screen stop growing at this size, as Start does. Side by side while they fit, so
        // the faces keep the room.
        return ViewThatFits(in: .horizontal) { side; stacked }
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
}

// MARK: Pieces

/// What a tap on Result can do to the count or the grid.
private enum Touch {
    case add, unadd, open, remove, close

    /// How long after this tap another kind of tap on the same spot does not count. Longer after a tap that changed
    /// the count.
    var pause: Double { self == .open ? 0.6 : 1 }
}

/// A button that knows what it covers on screen: taps on Result are judged by where they land.
private struct PlacedButton<Label: View>: View {
    let action: (CGRect) -> Void
    @ViewBuilder let label: Label
    @State private var frame = CGRect.zero

    var body: some View {
        Button { action(frame) } label: { label }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
    }
}

/// On paper both buttons are solid: ink for the likely one, surface for the other.
private struct BarButton: View {
    let title: String
    let solid: Bool
    let fills: Bool
    /// Side by side the titles never wrap. When they do not fit, the bar stacks instead.
    var oneLine = false
    let action: () -> Void

    var body: some View {
        let label = Text(title).fixedSize(horizontal: oneLine, vertical: false).frame(maxWidth: fills ? .infinity : nil)
        if solid {
            Button(action: action) { label }.buttonStyle(SolidCapsule())
        } else {
            Button(action: action) { label }.buttonStyle(SurfaceCapsule())
        }
    }
}

private struct QuietCapsule: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @ScaledMetric(relativeTo: .subheadline) private var pad: CGFloat = 8

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .labelIconToTitleSpacing(5)
            .foregroundStyle(Color.ink.opacity(enabled ? 1 : 0.4))
            .padding(.horizontal, 14)
            .padding(.vertical, pad)
            .frame(minHeight: 36)
            .background(Color.surface, in: .capsule)
            .overlay { Capsule().strokeBorder(Color.hair) }
            .contentShape(.capsule)
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

private struct Pressable: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.snap, value: configuration.isPressed)
    }
}

/// A missing person is an empty place: dashed red, and tapping it adds one by hand.
private struct EmptyPlace<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        Color.clear.aspectRatio(1, contentMode: .fit)
            .overlay { content.foregroundStyle(Color.missing) }
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.missing, style: .init(lineWidth: 1.5, dash: [5, 4]))
            }
            .contentShape(.rect)
    }
}

private struct FaceTile: View {
    let image: CGImage?
    /// Shown large right now; the tile itself is away.
    let lifted: Bool
    let erased: Bool
    let eraseDelay: Double
    let open: (CGRect) -> Void
    @State private var frame = CGRect.zero

    var body: some View {
        Button { open(frame) } label: {
            Color.wash.aspectRatio(1, contentMode: .fit)
                .overlay {
                    if let image {
                        Image(decorative: image, scale: 1).resizable().scaledToFill()
                            .opacity(erased ? 0 : 1)
                            .animation(.easeOut(duration: 0.14).delay(eraseDelay), value: erased)
                    }
                }
                .clipShape(.rect(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(Pressable())
        .opacity(lifted ? 0 : 1)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
    }
}

/// The payoff runs through the grid as a wave, a little later for every tile. On a screen that opens on "everyone
/// counted" the tiles pop in with it. On a grid that is already there they dip and pop.
private struct Wave: ViewModifier {
    let index: Int
    let dips: Int
    let hidden: Bool

    func body(content: Content) -> some View {
        let delay = 0.02 + Double(min(index, 36)) * 0.016
        content
            .keyframeAnimator(initialValue: 1.0, trigger: dips) { tile, scale in
                tile.scaleEffect(scale)
            } keyframes: { _ in
                LinearKeyframe(1.0, duration: delay)
                CubicKeyframe(0.82, duration: 0.07)
                SpringKeyframe(1.0, duration: 0.3, spring: .bouncy)
            }
            .scaleEffect(hidden ? 0.72 : 1)
            .opacity(hidden ? 0 : 1)
            .animation(.travel.delay(delay), value: hidden)
    }
}

/// One face, large, with one clear thing to do about it. It grows out of its tile and goes back into it, over the
/// screen out of focus behind it.
private struct FaceDetail: View {
    let image: CGImage?
    let from: CGRect
    /// Whether a tap counts: not the ones that follow the tap that opened the face on the same spot.
    let allow: (Touch, CGRect) -> Bool
    let remove: () -> Void
    let closed: () -> Void
    @State private var shown = false
    @State private var removed = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        GeometryReader { geo in
            // The portrait is a small crop: at this size it holds up.
            let side = min(geo.size.width - 96, geo.size.height - 300, 220)
            let centre = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2 - 44)
            // With Reduce Motion nothing travels: the face is in its place from the start and only fades.
            let grown = shown || still
            ZStack {
                // Frosted, then washed with paper: the big number and the buttons behind dissolve instead of smudging.
                Rectangle().fill(.regularMaterial)
                    .overlay(Color.paper.opacity(0.62))
                    .opacity(shown ? 1 : 0)
                    .accessibilityHidden(true)
                // In the way of the tiles underneath for as long as it is up, also while it closes.
                Color.clear.contentShape(.rect)
                    .onTapGesture { close(at: geo.frame(in: .global)) }
                    .accessibilityHidden(true)
                Color.wash
                    .overlay {
                        if let image { Image(decorative: image, scale: 1).resizable().scaledToFill() }
                    }
                    .frame(width: grown ? side : from.width, height: grown ? side : from.height)
                    .clipShape(.rect(cornerRadius: grown ? 40 : 14, style: .continuous))
                    .shadow(color: .black.opacity(shown ? 0.18 : 0), radius: 24, y: 10)
                    .scaleEffect(removed ? 0.8 : 1)
                    .opacity(removed || (still && !shown) ? 0 : 1)
                    .position(grown ? centre : CGPoint(x: from.midX, y: from.midY))
                    .accessibilityLabel("Counted face")
                // A pair: the same width as the face, one ink, one surface.
                VStack(spacing: 12) {
                    PlacedButton(action: take) { Text("Remove from count").frame(maxWidth: .infinity) }
                        .buttonStyle(SolidCapsule())
                    PlacedButton(action: close) { Text("Keep").frame(maxWidth: .infinity) }
                        .buttonStyle(SurfaceCapsule())
                }
                .frame(width: side)
                .position(x: centre.x, y: centre.y + side / 2 + 98)
                .opacity(shown ? 1 : 0)
            }
        }
        .ignoresSafeArea()
        .accessibilityAddTraits(.isModal)
        .onAppear {
            withAnimation(still ? .snap : .travel) { shown = true }
        }
    }

    /// Once, and not by the taps that opened the face: a quick second or third tap must not remove anyone.
    private func take(at place: CGRect) {
        guard shown, !removed, allow(.remove, place) else { return }
        remove()
        withAnimation(.snap) { removed = true; shown = false } completion: { closed() }
    }

    private func close(at place: CGRect) {
        guard shown, allow(.close, place) else { return }
        withAnimation(still ? .snap : .travel) { shown = false } completion: { closed() }
    }
}
