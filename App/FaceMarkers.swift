import HeadCountCore
import SwiftUI

/// Loose circles around the faces in view. Each state differs in line and badge as well as colour.
struct FaceMarkers: View {
    let scan: ScanModel
    /// False while Check or Result covers the camera.
    let live: Bool
    /// Where the reading sits. A marker that would reach into it is not drawn at all: never half a ring.
    var quiet = CGRect.null
    /// A ring is a little larger than the face box, so the line does not cut the face.
    static let loose: CGFloat = 1.14
    @State private var awake = true
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let tracker = scan.tracker
        return EveryFrame(paused: !awake) { date in
            Canvas { context, size in
                let now = date.timeIntervalSinceReferenceDate
                #if DEBUG
                FrameMeter.shared.drew()
                #endif
                tracker.step(to: now)
                let tick = context.resolve(symbol("checkmark", 10))
                let ask = context.resolve(symbol("questionmark", 11.5))
                for i in tracker.marks.indices {
                    draw(i, in: &context, size: size, now: now, tick: tick, ask: ask)
                }
            }
        }
        // Redrawn every frame only while there is a face to mark. Once the camera pauses, stops with a problem or
        // sees nobody, the last markers fade and then there is nothing left to redraw.
        .task(id: live && scan.facesInView) {
            if live, scan.facesInView { return awake = true }
            try? await Task.sleep(for: .seconds(0.6))
            if !Task.isCancelled { awake = false }
        }
    }

    private func symbol(_ name: String, _ size: CGFloat) -> Text {
        Text(Image(systemName: name)).font(.system(size: size, weight: .heavy)).foregroundStyle(.black)
    }

    private func draw(_ i: Int, in g: inout GraphicsContext, size: CGSize, now: Double,
                      tick: GraphicsContext.ResolvedText, ask: GraphicsContext.ResolvedText) {
        let tracker = scan.tracker
        let m = tracker.marks[i]
        // Same geometry as the aspect-fill preview underneath.
        let image = tracker.imageSize
        let k = max(size.width / image.width, size.height / image.height)
        let c = CGPoint(x: m.box.midX * k + (size.width - image.width * k) / 2, y: m.box.midY * k + (size.height - image.height * k) / 2)
        var radius = max(m.box.width, m.box.height) * k / 2 * Self.loose
        let since = still ? 1 : now - m.changed
        let bold = contrast == .increased
        // Whole or not at all: a marker that reaches the reading goes, quickly, and comes back when it is clear of it.
        // At rest there is never a faint ring at the edge.
        let reach = CGRect(x: c.x - radius, y: c.y - radius, width: radius * 2, height: radius * 2).insetBy(dx: -6, dy: -6)
        let clear = tracker.clear(i, hidden: reach.intersects(quiet), at: now)
        guard clear > 0 else { return }
        g.opacity = clear * min(1, (now - m.born) / 0.15) * min(1, max(0, 1 - (now - m.seen - 0.25) / 0.2))

        switch m.kind {
        case .looking:
            // Four open arcs that turn slowly: still looking.
            var arcs = Path()
            let turn = still ? 0 : now * 0.6 + m.turn
            for q in 0..<4 {
                let a = turn + Double(q) * .pi / 2 + 0.3
                // Without the move, each arc would be joined to the one before by a line.
                arcs.move(to: CGPoint(x: c.x + radius * cos(a), y: c.y + radius * sin(a)))
                arcs.addArc(center: c, radius: radius, startAngle: .radians(a), endAngle: .radians(a + .pi / 2 - 0.6), clockwise: false)
            }
            stroke(arcs, .white, bold ? 4 : 2.5, in: &g)
        case .counted:
            // Tightens and settles as the person is counted.
            if since < 0.3 { radius *= 1 - 0.06 * sin(.pi * since / 0.3) }
            stroke(Path(ellipseIn: CGRect(x: c.x - radius, y: c.y - radius, width: radius * 2, height: radius * 2)), .camCounted, bold ? 4 : 3, in: &g)
            // In a large group the faces are small. The tick shrinks with the ring, so the picture is not all stickers.
            badge(tick, .camCounted, 18, shrunk: min(1, max(12 / 18, radius * 2 * 0.3 / 18)), on: c, radius, pop: since, width: size.width, in: &g)
        case .unsure:
            let ring = Path(ellipseIn: CGRect(x: c.x - radius, y: c.y - radius, width: radius * 2, height: radius * 2))
            // A whole number of dashes, so the pattern has no seam. The dark ring under it stays closed: this is the loudest marker.
            let period = 2 * .pi * radius / max(4, (2 * .pi * radius / 15).rounded())
            let line: CGFloat = bold ? 4 : 3
            g.stroke(ring, with: .color(.black.opacity(0.55)), lineWidth: line + 2.5)
            g.stroke(ring, with: .color(.camUnsure), style: .init(lineWidth: line, dash: [period * 0.6, period * 0.4]))
            badge(ask, .camUnsure, 20, on: c, radius, pop: since, width: size.width, in: &g)
        }
    }

    /// The dark under-stroke keeps thin lines visible on white shirts and bright windows.
    private func stroke(_ path: Path, _ color: Color, _ width: CGFloat, in g: inout GraphicsContext) {
        g.stroke(path, with: .color(.black.opacity(0.55)), style: .init(lineWidth: width + 2.5, lineCap: .round))
        g.stroke(path, with: .color(color), style: .init(lineWidth: width, lineCap: .round))
    }

    private func badge(_ symbol: GraphicsContext.ResolvedText, _ color: Color, _ d: CGFloat, shrunk: CGFloat = 1, on c: CGPoint, _ radius: CGFloat,
                       pop since: Double, width: CGFloat, in g: inout GraphicsContext) {
        let reach = radius * 0.7071
        // Lower right, or lower left when that would leave the screen.
        let side: CGFloat = c.x + reach + d / 2 > width - 4 ? -1 : 1
        let at = CGPoint(x: c.x + reach * side, y: c.y + reach)
        let u = min(1, max(0, since / 0.3))
        let scale = (1 + 0.9 * exp(-4 * u) * sin(1.5 * .pi * u) - (u < 0.15 ? 1 - u / 0.15 : 0)) * shrunk
        var g = g
        g.translateBy(x: at.x, y: at.y)
        g.scaleBy(x: scale, y: scale)
        g.fill(Path(ellipseIn: CGRect(x: -d / 2 - 1.5, y: -d / 2 - 1.5, width: d + 3, height: d + 3)), with: .color(.black.opacity(0.55)))
        g.fill(Path(ellipseIn: CGRect(x: -d / 2, y: -d / 2, width: d, height: d)), with: .color(color))
        g.draw(symbol, at: .zero)
    }
}

/// Camera frames arrive a few times a second and each box wobbles. This keeps one marker per face and eases it toward
/// the latest box, so markers glide instead of jumping.
@MainActor
final class MarkerTracker {
    enum Kind { case looking, counted, unsure }

    struct Mark {
        /// Shown and latest box, in camera-image pixels.
        var box: CGRect
        var goal: CGRect
        var kind: Kind
        var born: Double
        var seen: Double
        /// When it became counted or unsure while in view. Long ago for faces that came into view already known.
        var changed: Double
        let turn = Double.random(in: 0..<(.pi / 2))
        /// Behind the reading, where no marker is drawn, and since when.
        var hidden = false
        var flipped = -1.0
    }

    private(set) var marks: [Mark] = []
    private(set) var imageSize = CGSize(width: 1080, height: 1920)
    private var last = 0.0

    func clear() { marks = [] }

    func take(_ markers: [ScanModel.Marker], in size: CGSize) {
        let now = Date.timeIntervalSinceReferenceDate
        imageSize = size
        var free = Array(marks.indices)
        for marker in markers {
            let kind: Kind = switch marker.status {
            case .counted: .counted
            case .unsure: .unsure
            case .looking, .ignored: .looking
            }
            let b = marker.box
            let goal = CGRect(x: b.minX * size.width, y: b.minY * size.height, width: b.width * size.width, height: b.height * size.height)
            // The nearest marker that no other face in this frame has claimed.
            let near = free.min { distance(marks[$0].goal, goal) < distance(marks[$1].goal, goal) }
            if let i = near, distance(marks[i].goal, goal) < max(goal.width, goal.height) * 1.2 {
                free.removeAll { $0 == i }
                if marks[i].kind != kind { marks[i].changed = now }
                marks[i].goal = goal
                marks[i].kind = kind
                marks[i].seen = now
            } else {
                marks.append(Mark(box: goal, goal: goal, kind: kind, born: now, seen: now, changed: 0))
            }
        }
    }

    /// How much of a marker shows: 1 in the open, 0 behind the reading, and a short fade when it crosses over.
    func clear(_ i: Int, hidden: Bool, at now: Double) -> Double {
        if marks[i].hidden != hidden {
            marks[i].hidden = hidden
            // A face that comes into view behind the reading never shows at all.
            marks[i].flipped = now - marks[i].born < 0.05 ? -1 : now
        }
        let u = min(1, (now - marks[i].flipped) / 0.15)
        return hidden ? 1 - u : u
    }

    func step(to now: Double) {
        let k = 1 - exp(-min(now - last, 0.1) / 0.07)
        last = now
        for i in marks.indices {
            let (b, g) = (marks[i].box, marks[i].goal)
            marks[i].box = CGRect(x: b.minX + (g.minX - b.minX) * k, y: b.minY + (g.minY - b.minY) * k,
                                  width: b.width + (g.width - b.width) * k, height: b.height + (g.height - b.height) * k)
        }
        // Not refreshed for a quarter second: fade, then forget.
        marks.removeAll { now - $0.seen > 0.45 }
    }

    private func distance(_ a: CGRect, _ b: CGRect) -> CGFloat { hypot(a.midX - b.midX, a.midY - b.midY) }
}
