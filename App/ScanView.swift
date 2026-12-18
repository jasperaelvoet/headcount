import HeadCountCore
import SwiftUI

/// The live camera. Nothing sits over the middle of the picture: the reading is at the bottom, under the thumb.
struct ScanView: View {
    let scan: ScanModel
    let stage: Stage
    /// False while Check or Result is on top.
    let live: Bool
    let sweep: Date?
    let wide: Bool
    let leave: () -> Void
    let stop: () -> Void

    @State private var pops: [Rule.Pop] = []
    @State private var pulse = 0
    @State private var lastPulse = Date.distantPast
    @State private var taps = 0
    /// The whole screen, for the portraits, which fly in screen coordinates.
    @State private var screen = CGSize.zero
    /// The reading and the controls, in screen coordinates.
    @State private var block = CGRect.zero
    /// "Try again" was tapped: the camera gets a moment to come back before the screen says it has not.
    @State private var retrying = false
    /// The zoom a pinch started from, while it lasts.
    @GestureState private var pinchedFrom: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var still

    /// Unfolded, the reading has a column on the trailing side, over a side scrim this wide plus a fade in front.
    private static let column: CGFloat = 320
    private static let fade: CGFloat = 110
    private var scrimWidth: CGFloat { stage.insets.trailing + Metrics.margin + Self.column + 14 }

    /// The count on screen, which waits for the portraits in the air. Everything the screen says goes by it.
    private var shown: Int { stage.shown(scan) }
    private var outcome: Outcome { scan.outcome(showing: shown, said: stage.said) }

    private var word: String { !scan.unsure.isEmpty ? "Check" : outcome.isMatched ? "Done" : "Stop" }

    /// No marker is drawn and no portrait lifts off behind the reading and the controls: rings between the digits
    /// read as clutter. On a narrow screen that is everything from the top of the number down; unfolded, the block
    /// in the side column and nothing else.
    private var quiet: CGRect {
        guard block.height > 0 else { return .null }
        return wide ? block.insetBy(dx: -4, dy: -4) : CGRect(x: -1000, y: block.minY, width: 4000, height: 4000)
    }

    var body: some View {
        #if DEBUG
        let _ = FrameMeter.work("scanBody") {}
        #endif
        ZStack {
            camera
            scrims
            // Under the reading: a portrait passes behind the number and the chip, never over them.
            flights
            Group {
                if wide { wideChrome } else { chrome }
            }
            // Under Check and Result the controls are not there for VoiceOver either.
            .accessibilityHidden(!live)
        }
        // Anywhere on the picture, also over the reading: two fingers never mean anything else here.
        .simultaneousGesture(pinch, isEnabled: live && scan.problem == nil && scan.canZoom)
        .sensoryFeedback(.increase, trigger: pulse)
        .sensoryFeedback(.impact(weight: .medium), trigger: taps)
        // A click on arriving at a lens and at either end.
        .sensoryFeedback(.selection, trigger: scan.zoom == 1 || scan.zoom == scan.zoomRange.lowerBound || scan.zoom == scan.zoomRange.upperBound)
        .onChange(of: scan.arrivals.count) { _, count in
            let new = scan.arrivals[min(stage.seen, count)...]
            stage.seen = count
            // With Reduce Motion, or when the air is full, the tick just fills.
            guard live, !still else { return }
            // Nor does a face behind the reading send one: it has no marker to lift off from.
            let marked = new.filter { !ring($0, in: screen).insetBy(dx: -6, dy: -6).intersects(quiet) }
            stage.flying += marked.prefix(max(6 - stage.flying.count, 0))
        }
        .onChange(of: shown) { old, new in
            guard new > old, live, -lastPulse.timeIntervalSinceNow > 0.3 else { return }
            lastPulse = .now
            pulse += 1
        }
        .onChange(of: live) { stage.flying = [] }
        .animation(.snap, value: outcome)
        .animation(.snap, value: scan.struggling)
        .animation(.snap, value: scan.problem)
        .animation(.snap, value: retrying)
    }

    private var pinch: some Gesture {
        MagnifyGesture()
            .updating($pinchedFrom) { _, from, _ in from = from ?? scan.zoom }
            .onChanged { scan.setZoom((pinchedFrom ?? scan.zoom) * $0.magnification) }
    }

    // MARK: Picture

    private var camera: some View {
        ZStack {
            Color.black
            // Opens onto black; the picture fades in with the first frame, so a slow camera never looks like a hole.
            scan.source.preview()
                // A new frame replaces the old one. It must never cross-fade because a chip animates in the same moment.
                .transaction { $0.animation = nil }
                .overlay { FaceMarkers(scan: scan, live: live, quiet: quiet) }
                .opacity(!scan.started ? 0 : scan.problem == nil ? 1 : 0.25)
                .animation(.easeOut(duration: 0.35), value: scan.started)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    /// The only gradients in the app: they keep the reading legible over any picture.
    private var scrims: some View {
        GeometryReader { geo in
            ZStack {
                LinearGradient(colors: [.black.opacity(0.55), .black.opacity(0.2), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 130)
                    .frame(maxHeight: .infinity, alignment: .top)
                if wide {
                    // A scrim, like the one at the bottom of a narrow screen, not a panel: the picture and its markers
                    // carry on under it.
                    let width = scrimWidth + Self.fade
                    LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black.opacity(0.5), location: Self.fade / width),
                                           .init(color: .black.opacity(0.65), location: 1)], startPoint: .leading, endPoint: .trailing)
                        .frame(width: width)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    // Darker only right behind the reading and the controls, soft at the edge: they hold over a white wall.
                    if block.height > 0 {
                        RoundedRectangle(cornerRadius: 56, style: .continuous).fill(.black.opacity(0.6))
                            .frame(width: block.width + 40, height: block.height + 40)
                            .blur(radius: 30)
                            .position(x: block.midX, y: block.midY)
                    }
                } else {
                    // It starts well above the number, wherever the layout puts it: half black at the top of the
                    // digits and steeply darker below, so white digits hold over a bright wall too.
                    let digits = stage.frames[Slot(phase: .scanning, part: .readout)] ?? CGRect(x: 0, y: geo.size.height - 337, width: 0, height: 92)
                    let runUp: CGFloat = 96
                    let height = max(geo.size.height - digits.minY + runUp, 1)
                    LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black.opacity(0.5), location: runUp / height),
                                           .init(color: .black.opacity(0.8), location: min((runUp + digits.height + 10) / height, 0.9)),
                                           .init(color: .black.opacity(0.92), location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: height)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    // MARK: Layouts

    private var chrome: some View {
        VStack(alignment: .leading, spacing: 0) {
            top
            Spacer(minLength: 12)
            if let problem {
                ProblemView(problem: problem, starting: retrying, retry: retry)
                Spacer(minLength: 12)
            }
            VStack(alignment: .leading, spacing: 20) {
                reading(beside: true)
                controls
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { block = $0 }
        }
        .padding(.horizontal, Metrics.margin)
        .padding(.top, stage.topGap)
        .padding(.bottom, Metrics.shutterLift - 48)
    }

    /// Unfolded: the reading and the controls form a column under the right thumb, and the picture keeps the rest.
    private var wideChrome: some View {
        HStack(spacing: 24) {
            VStack(spacing: 0) {
                top
                Spacer(minLength: 12)
                if let problem {
                    ProblemView(problem: problem, starting: retrying, retry: retry)
                    Spacer(minLength: 12)
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                reading(beside: false)
                controls.padding(.top, 28)
            }
            .frame(width: Self.column)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { block = $0 }
        }
        .padding(.horizontal, Metrics.margin)
        .padding(.top, stage.topGap)
        .padding(.bottom, 16)
    }

    /// The problem on screen. While the camera is asked to try again it stays up, so the tap visibly did something.
    private var problem: ScanModel.Problem? { retrying ? .stopped : scan.problem }

    private func retry() {
        guard !retrying else { return }
        retrying = true
        Task {
            async let moment: Void? = try? Task.sleep(for: .seconds(0.7))
            await scan.start()
            _ = await moment
            retrying = false
        }
    }

    private var top: some View {
        let close = Button(action: leave) { Image(systemName: "xmark") }
            .buttonStyle(GlassCircle())
            .accessibilityLabel("Close")
            .frame(maxWidth: .infinity, alignment: .leading)
        // The hint sits at the top centre, never on the number. On a narrow screen it drops under the close button.
        return ViewThatFits(in: .horizontal) {
            ZStack {
                close
                if scan.struggling { hint.fixedSize().padding(.horizontal, 58) }
            }
            VStack(spacing: 10) {
                close
                if scan.struggling { hint }
            }
        }
        // Controls sit 16 pt from the edge, as "Scan" and "Undo" do on the next screens; the reading keeps the margin.
        .padding(.horizontal, 16 - Metrics.margin)
    }

    private var hint: some View {
        Label(scan.advice, systemImage: "viewfinder")
            .font(.subheadline.weight(.semibold))
            .labelIconToTitleSpacing(7)
            .foregroundStyle(.white)
            .padding(.horizontal, 15)
            .padding(.vertical, 9)
            .glassEffect()
            .transition(.blurReplace)
    }

    private func reading(beside: Bool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if beside {
                // One place for every chip: on the number's baseline, at the trailing edge. A long one gets tighter
                // before it gives up; only large text or a very narrow screen sends it above the number.
                ViewThatFits(in: .horizontal) {
                    row(compact: false)
                    row(compact: true)
                    VStack(alignment: .leading, spacing: 12) {
                        StatusChip(outcome: outcome)
                        readout
                    }
                }
            } else {
                // The side column is too narrow for both. The chip's place above the number is kept free, so the number
                // and the shutter do not move under the thumb when it appears.
                VStack(alignment: .leading, spacing: 12) {
                    ZStack(alignment: .leading) {
                        StatusChip(outcome: .matched(0)).hidden()
                        StatusChip(outcome: outcome)
                    }
                    readout
                }
            }
            scan.rule(.scanning, sweep: sweep, counted: shown, said: stage.said, pops: pops)
                .slot(.rule, of: .scanning, on: stage)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(scan.counted) of \(scan.expected) counted" + (scan.unsure.isEmpty ? "" : ", \(scan.unsure.count) unsure"))
    }

    private func row(compact: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            readout
            Spacer(minLength: 6)
            StatusChip(outcome: outcome, compact: compact)
        }
    }

    private var readout: some View {
        Readout(count: shown, expected: scan.expected, style: .scanning(scan.expected), brisk: true)
            .slot(.readout, of: .scanning, on: stage)
    }

    private var controls: some View {
        let sides = HStack {
            if scan.problem == nil {
                if scan.canZoom {
                    LensSwitch(zoom: scan.zoom, hasWide: scan.hasWideLens, toggle: { scan.toggleLens() }, step: { scan.setZoom(scan.zoom * $0, smoothly: true) })
                }
                Spacer(minLength: 0)
                if scan.source.hasTorch {
                    Button { scan.toggleLight() } label: {
                        Image(systemName: scan.light ? "flashlight.on.fill" : "flashlight.off.fill")
                    }
                    .buttonStyle(GlassCircle(size: 52, lit: scan.light))
                    .accessibilityLabel("Light")
                    .accessibilityValue(scan.light ? "On" : "Off")
                }
            }
        }
        let press = { taps += 1; stop() }
        let label = scan.unsure.isEmpty ? word : "Check \(scan.unsure.count) unsure"
        // The word tells the next step. Large text does not fit the disc and gets a capsule instead.
        // Full width whatever is in it: with the lens and the light gone, the shutter still sits in the centre.
        return ViewThatFits(in: .horizontal) {
            ZStack {
                sides
                ShutterDisc(word: word, badge: scan.unsure.count, look: .light, action: press).accessibilityLabel(label)
            }
            .frame(maxWidth: .infinity)
            VStack(spacing: 14) {
                sides
                ShutterCapsule(word: word, badge: scan.unsure.count, look: .light, action: press).accessibilityLabel(label)
            }
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: A counted face flies to the rule

    private var flights: some View {
        GeometryReader { geo in
            ForEach(stage.flying) { arrival in
                FlyingPortrait(image: arrival.portrait, from: origin(arrival, in: geo.size), to: target(arrival)) { land(arrival) }
            }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { screen = $0 }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Same geometry as the aspect-fill preview.
    private func origin(_ a: ScanModel.Arrival, in size: CGSize) -> CGPoint {
        let image = scan.imageSize
        let k = max(size.width / image.width, size.height / image.height)
        return CGPoint(x: a.box.midX * image.width * k + (size.width - image.width * k) / 2,
                       y: a.box.midY * image.height * k + (size.height - image.height * k) / 2)
    }

    /// The marker around a face, as `FaceMarkers` draws it.
    private func ring(_ a: ScanModel.Arrival, in size: CGSize) -> CGRect {
        let image = scan.imageSize
        let k = max(size.width / image.width, size.height / image.height)
        let c = origin(a, in: size), r = max(a.box.width * image.width, a.box.height * image.height) * k / 2 * FaceMarkers.loose
        return CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
    }

    private func tick(_ a: ScanModel.Arrival) -> Int { min(a.number, max(scan.expected, scan.counted)) - 1 }

    private func target(_ a: ScanModel.Arrival) -> CGPoint {
        guard let frame = stage.frames[Slot(phase: .scanning, part: .rule)] else { return .zero }
        let total = max(scan.expected, scan.counted + scan.unsure.count, 1)
        let p = RuleLayout(total: total, width: frame.width).centre(max(tick(a), 0))
        return CGPoint(x: frame.minX + p.x, y: frame.minY + p.y)
    }

    private func land(_ a: ScanModel.Arrival) {
        guard stage.flying.contains(where: { $0.id == a.id }) else { return }
        withAnimation(.snap) { stage.flying.removeAll { $0.id == a.id } }
        pops = pops.filter { -$0.at.timeIntervalSinceNow < 1 } + [Rule.Pop(tick: max(tick(a), 0), at: .now)]
    }
}

/// A small round copy of the face. It lifts off, arcs down to its tick and shrinks to tick size on the way.
private struct FlyingPortrait: View {
    let image: CGImage?
    let from: CGPoint
    let to: CGPoint
    let landed: () -> Void
    @State private var progress: CGFloat = 0
    fileprivate static let size: CGFloat = 44

    var body: some View {
        Circle().fill(.white)
            .overlay {
                if let image { Image(decorative: image, scale: 1).resizable().scaledToFill() }
            }
            .clipShape(.circle)
            .overlay { Circle().strokeBorder(.white, lineWidth: 2) }
            .frame(width: Self.size, height: Self.size)
            .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
            // Room for the shadow, then drawn once into a picture. From here on the portrait is only moved and
            // shrunk, which costs nothing however many are in the air.
            .padding(14)
            .drawingGroup()
            .modifier(Arc(from: from, to: to, progress: progress, landed: landed))
            .onAppear { withAnimation(.travel) { progress = 1 } }
    }

    private struct Arc: ViewModifier, Animatable {
        let from: CGPoint
        let to: CGPoint
        var progress: CGFloat
        let landed: () -> Void

        nonisolated var animatableData: CGFloat {
            get { progress }
            set { progress = newValue }
        }

        func body(content: Content) -> some View {
            // The spring rushes off and creeps in. Bent a little, it lifts off gently and keeps its pace into the tick,
            // which it reaches after about 0.3 s; what the spring does beyond is not shown.
            let p = min(max(progress, 0), 1)
            let t = pow(p, 1.5)
            let lift = CGPoint(x: from.x + (to.x - from.x) * 0.2, y: min(from.y, to.y) - 120)
            let u = 1 - t
            // A face for most of the way; it only shrinks to tick size on the last stretch.
            let shrink = max(0, (t - 0.6) / 0.4)
            let size = FlyingPortrait.size - 37 * shrink * shrink
            content
                .scaleEffect(size / FlyingPortrait.size)
                .opacity(min(1, p * 8))
                .offset(x: 2 * u * t * (lift.x - from.x) + t * t * (to.x - from.x),
                        y: 2 * u * t * (lift.y - from.y) + t * t * (to.y - from.y))
                .position(from)
                .onChange(of: progress >= 1) { _, there in
                    if there { landed() }
                }
        }
    }
}

/// Both lenses are always visible. The one in use is filled, and shows how far a pinch has zoomed.
private struct LensSwitch: View {
    let zoom: CGFloat
    let hasWide: Bool
    let toggle: () -> Void
    /// Zoom by this factor, for VoiceOver's swipe up and down.
    let step: (CGFloat) -> Void

    private var wide: Bool { zoom < 1 }

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 0) {
                if hasWide { segment(wide ? Self.text(zoom) : ".5", on: wide) }
                segment(wide ? "1×" : Self.text(zoom), on: !wide)
            }
            .padding(4)
            .glassEffect(.regular.interactive(), in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .animation(.snap, value: wide)
        .accessibilityLabel("Zoom")
        .accessibilityValue("\(Double(zoom).formatted(.number.precision(.fractionLength(0...1)))) times")
        .accessibilityHint("Pinch the picture to zoom")
        .accessibilityAdjustableAction { step($0 == .increment ? 1.25 : 0.8) }
    }

    /// ".5", ".7", "1×", "1.6×", "3×"
    static func text(_ zoom: CGFloat) -> String {
        let tenths = Int((zoom * 10).rounded())
        if tenths < 10 { return ".\(tenths)" }
        return tenths % 10 == 0 ? "\(tenths / 10)×" : "\(tenths / 10).\(tenths % 10)×"
    }

    private func segment(_ text: String, on: Bool) -> some View {
        Text(text)
            .font(.system(size: 15, weight: .semibold)).monospacedDigit()
            .foregroundStyle(on ? Color.black : .white)
            .frame(width: 42, height: 44)
            .background { if on { Capsule().fill(.white) } }
    }
}

/// The camera cannot count right now. Still on the dark screen, with the reading and the close button usable.
private struct ProblemView: View {
    let problem: ScanModel.Problem
    /// The camera was just asked to try again.
    let starting: Bool
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            // The same places for both states, so nothing moves when one takes over from the other.
            ZStack {
                Image(systemName: symbol).font(.system(size: 52, weight: .medium)).opacity(starting ? 0 : 1)
                if starting { ProgressView().controlSize(.large).tint(.white) }
            }
            Text(starting ? "Starting…" : line).font(.title3.weight(.semibold)).multilineTextAlignment(.center)
            Group {
                switch problem {
                case .denied:
                    Button("Open Settings") { UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) }
                case .stopped:
                    Button("Try again", action: retry)
                case .unavailable:
                    EmptyView()
                }
            }
            .opacity(starting ? 0 : 1)
            .disabled(starting)
        }
        .buttonStyle(SolidCapsule(fill: .white, text: .black, height: 50))
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity)
        .transition(.opacity)
    }

    private var symbol: String {
        switch problem {
        case .denied: "camera.fill"
        case .unavailable: "video.slash.fill"
        case .stopped: "exclamationmark.triangle.fill"
        }
    }

    private var line: String {
        switch problem {
        case .denied: "Camera is off. Allow it in Settings."
        case .unavailable: "Can't scan here. Count by hand."
        case .stopped: "Scanning stopped."
        }
    }
}
