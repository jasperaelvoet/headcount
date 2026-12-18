import SwiftUI

/// Where the ticks of a rule sit. Shared with the flying portraits, which land on a tick.
struct RuleLayout {
    let total: Int
    let width: CGFloat

    static let tall: CGFloat = 26
    private static let gap: CGFloat = 8

    /// Past 200 people single ticks would be hairs: a graduated bar instead.
    var bar: Bool { total > 200 }
    private var perRow: Int { total <= 60 ? max(total, 1) : 50 }
    private var rows: Int { bar ? 1 : (max(total, 1) - 1) / perRow + 1 }
    /// Small groups keep a ruler's spacing instead of spreading over the whole width.
    private var pitch: CGFloat { min(width / CGFloat(perRow), 14) }
    var height: CGFloat { CGFloat(rows) * Self.tall + CGFloat(rows - 1) * Self.gap }
    /// About 12 ms per tick, capped so a big group does not wait.
    var sweepStep: Double { min(0.012, 0.6 / Double(max(total, 1))) }
    var sweepTime: Double { sweepStep * Double(total) }

    func x(_ i: Int) -> CGFloat {
        bar ? (CGFloat(i) + 0.5) / CGFloat(total) * width : (CGFloat(i % perRow) + 0.5) * pitch
    }
    func base(_ i: Int) -> CGFloat { bar ? Self.tall : CGFloat(i / perRow) * (Self.tall + Self.gap) + Self.tall }
    func tick(_ i: Int) -> CGFloat { (i + 1) % 10 == 0 ? 26 : (i + 1) % 5 == 0 ? 21 : 16 }
    func centre(_ i: Int) -> CGPoint { CGPoint(x: x(i), y: base(i) - (bar ? 4 : tick(i) / 2)) }
}

/// The one scale of the app: a tick for every expected person. Decorative for VoiceOver; the readout carries the value.
struct Rule: View, Animatable {
    struct Pop: Equatable {
        let tick: Int
        let at: Date
    }

    var expected: Int
    var counted: Int
    var unsure = 0
    /// Counted, but drawn amber: people past the expected number, or added by hand and due a recheck.
    var flagged = 0..<0
    /// On the result, people who were not found are hollow red instead of faint.
    var missing = false
    /// The tick the question is about.
    var pointer: Int?
    /// When everyone got counted. From then the ticks turn green one after another.
    var sweep: Date?
    /// Ticks a portrait just landed on.
    var pops: [Pop] = []
    /// 0 over the camera, 1 on paper.
    var tone: CGFloat = 1

    @State private var busy = false
    @Environment(\.accessibilityReduceMotion) private var still

    nonisolated var animatableData: CGFloat {
        get { tone }
        set { tone = newValue }
    }

    private var total: Int { max(expected, counted + unsure, 1) }
    private var headroom: CGFloat { pointer == nil ? 0 : 12 }
    private var lastMove: Date? { [sweep, pops.last?.at].compactMap { $0 }.max() }

    var body: some View {
        EveryFrame(paused: !busy) { date in
            Canvas { context, size in
                draw(&context, RuleLayout(total: total, width: size.width), at: busy ? date : .now)
            }
        }
        .frame(height: RuleLayout(total: total, width: 0).height + headroom)
        // Redraws every frame only while a sweep or a pop is running.
        .task(id: lastMove) {
            let end = (lastMove ?? .distantPast).addingTimeInterval(RuleLayout(total: total, width: 0).sweepTime + 0.5)
            guard !still, end > .now else { return busy = false }
            busy = true
            try? await Task.sleep(for: .seconds(end.timeIntervalSinceNow))
            if !Task.isCancelled { busy = false }
        }
        .accessibilityHidden(true)
    }

    private func draw(_ g: inout GraphicsContext, _ layout: RuleLayout, at now: Date) {
        let solid = Color.white.mix(with: .ink, by: tone)
        let faint = Color.white.opacity(0.5).mix(with: .ink3, by: tone)
        let amber = Color.camUnsure.mix(with: .unsureFill, by: tone)
        let green = Color(0x3BD671, dark: 0x3BD671).mix(with: .here, by: tone)
        // Unreached ticks would vanish against a white wall without a dark edge.
        let edge = Color.black.opacity(0.45 * (1 - tone))
        let swept = sweep.map { still ? Int.max : Int((now.timeIntervalSince($0) / layout.sweepStep).rounded(.down)) } ?? -1

        if let pointer, pointer < total {
            let x = layout.x(pointer), y = layout.base(pointer) + headroom - layout.tick(pointer) - 12
            var mark = Path()
            mark.move(to: CGPoint(x: x - 5.5, y: y))
            mark.addLine(to: CGPoint(x: x + 5.5, y: y))
            mark.addLine(to: CGPoint(x: x, y: y + 7.5))
            mark.closeSubpath()
            g.fill(mark, with: .color(amber))
        }
        if layout.bar { return drawBar(&g, layout, solid: swept >= 0 ? green : solid, faint: faint, amber: amber, edge: edge, now: now) }

        for i in 0..<total {
            let x = layout.x(i), base = layout.base(i) + headroom
            var h = layout.tick(i), w: CGFloat = 3
            if let pop = pops.last(where: { $0.tick == i }) {
                let u = now.timeIntervalSince(pop.at) / 0.35
                if u >= 0, u < 1 {
                    let f = 1 + 0.9 * exp(-4 * u) * sin(1.5 * .pi * u)
                    h *= f
                    w += (f - 1) * 4
                }
            }
            if i == swept, i < counted { h += 5 }
            let bar = Path(roundedRect: CGRect(x: x - w / 2, y: base - h, width: w, height: h), cornerRadius: 1.5)
            if i < counted {
                g.fill(bar, with: .color(i <= swept ? green : flagged.contains(i) ? amber : solid))
            } else if i < counted + unsure {
                // Split, so an unsure tick differs from a counted one in shape as well as colour.
                g.fill(Path(roundedRect: CGRect(x: x - w / 2, y: base - h, width: w, height: h - 7), cornerRadius: 1.5), with: .color(amber))
                g.fill(Path(roundedRect: CGRect(x: x - w / 2, y: base - 4, width: w, height: 4), cornerRadius: 1.5), with: .color(amber))
            } else if missing {
                // Red belongs to the paper. On the way to or from the camera it comes and goes with it.
                if tone < 1 {
                    g.stroke(bar, with: .color(edge), lineWidth: 2)
                    g.fill(bar, with: .color(Color.white.opacity(0.5 * (1 - tone))))
                }
                g.fill(bar, with: .color(Color.missing.opacity(0.22 * tone)))
                g.stroke(Path(roundedRect: CGRect(x: x - w / 2 + 0.6, y: base - h + 0.6, width: w - 1.2, height: h - 1.2), cornerRadius: 1),
                         with: .color(Color.missing.opacity(tone)), lineWidth: 1.2)
            } else {
                if tone < 1 { g.stroke(bar, with: .color(edge), lineWidth: 2) }
                g.fill(bar, with: .color(faint))
            }
        }
    }

    /// A solid bar that fills, with a mark every 10 and a taller one every 50.
    private func drawBar(_ g: inout GraphicsContext, _ layout: RuleLayout, solid: Color, faint: Color, amber: Color, edge: Color, now: Date) {
        let w = layout.width, base = RuleLayout.tall + headroom
        let track = CGRect(x: 0, y: base - 8, width: w, height: 8)
        func part(_ from: Int, _ to: Int) -> Path {
            Path(CGRect(x: w * CGFloat(from) / CGFloat(total), y: track.minY, width: w * CGFloat(to - from) / CGFloat(total), height: 8))
        }
        g.drawLayer { g in
            g.clip(to: Path(roundedRect: track, cornerRadius: 3))
            if tone < 1 { g.fill(Path(track), with: .color(edge)) }
            g.fill(Path(track), with: .color(missing ? Color.white.opacity(0.5).mix(with: Color.missing.opacity(0.3), by: tone) : faint))
            g.fill(part(0, counted), with: .color(solid))
            if !flagged.isEmpty { g.fill(part(flagged.lowerBound, flagged.upperBound), with: .color(amber)) }
            g.fill(part(counted, counted + unsure), with: .color(amber))
        }
        for i in stride(from: 9, to: total, by: 10) {
            let h: CGFloat = (i + 1) % 50 == 0 ? 14 : 7
            let mark = Path(roundedRect: CGRect(x: layout.x(i) - 0.75, y: track.minY - 3 - h, width: 1.5, height: h), cornerRadius: 0.75)
            g.fill(mark, with: .color(i < counted ? solid : faint))
        }
    }
}
