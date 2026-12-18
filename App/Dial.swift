import SwiftUI

/// A ruler under a fixed needle. Drag it to set the number: one tick per person.
///
/// The scroll view is empty and only supplies native momentum; the ticks are drawn from its offset. That avoids a
/// thousand tick views and a scroll position that fights the number it is bound to.
struct Dial: View {
    @Binding var value: Int
    let range: ClosedRange<Int>

    @State private var position: ScrollPosition
    @State private var offset: CGFloat = 0
    @State private var width: CGFloat = 0
    @State private var phase = ScrollPhase.idle
    private let pitch: CGFloat = 12
    private let base: CGFloat = 50

    init(value: Binding<Int>, range: ClosedRange<Int>) {
        _value = value
        self.range = range
        _position = State(initialValue: ScrollPosition(x: CGFloat(value.wrappedValue - range.lowerBound) * 12))
    }

    /// The number under the needle.
    private var pointed: Int { min(max(Int((offset / pitch).rounded()) + range.lowerBound, range.lowerBound), range.upperBound) }
    private func rest(for value: Int) -> CGFloat { CGFloat(value - range.lowerBound) * pitch }

    var body: some View {
        ScrollView(.horizontal) {
            Color.clear.frame(width: CGFloat(range.count - 1) * pitch + width, height: 74)
        }
        .scrollIndicators(.hidden)
        .scrollPosition($position)
        .scrollTargetBehavior(Detents(pitch: pitch))
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.x } action: { _, x in
            offset = x
            // Only a finger moves the number. Any other scroll is the number moving the dial.
            if phase != .idle, phase != .animating, pointed != value { value = pointed }
        }
        .onScrollPhaseChange { old, new in
            phase = new
            // Coming to rest after a finger. The first report at launch and programmatic scrolls do not count.
            if new == .idle, old != .idle, old != .animating, pointed != value { value = pointed }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        // The content grows with the dial's width; put the number back under the needle once it has.
        .task(id: width) { position.scrollTo(x: rest(for: value)) }
        .onChange(of: value) { _, new in
            // Typed or stepped. When the dial itself set the number it is already there.
            guard pointed != new else { return }
            withAnimation(.snap) { position.scrollTo(x: rest(for: new)) }
        }
        .background { ticks }
        .overlay(alignment: .top) { needle }
        .mask { LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.2),
                                       .init(color: .black, location: 0.8), .init(color: .clear, location: 1)],
                               startPoint: .leading, endPoint: .trailing) }
        .frame(height: 74)
        .accessibilityHidden(true)
    }

    private var ticks: some View {
        Canvas { g, size in
            let mid = size.width / 2
            let first = max(range.lowerBound, Int(((offset - mid) / pitch).rounded(.down)) + range.lowerBound - 1)
            let last = min(range.upperBound, Int(((offset + mid) / pitch).rounded(.up)) + range.lowerBound + 1)
            guard first <= last else { return }
            for v in first...last {
                let x = mid + rest(for: v) - offset
                let h: CGFloat = v % 10 == 0 ? 36 : v % 5 == 0 ? 28 : 20
                let reached = x <= mid + 0.5
                g.fill(Path(roundedRect: CGRect(x: x - 1.25, y: base - h, width: 2.5, height: h), cornerRadius: 1.25),
                       with: .color(reached ? .ink : .ink3))
                // A label that would be cut by the edge is left out.
                if v % 10 == 0, abs(x - mid) < mid - 18 {
                    g.draw(Text(verbatim: "\(v)").font(.system(size: 13, weight: .semibold).width(.condensed).monospacedDigit())
                        .foregroundStyle(reached ? Color.ink2 : .ink3), at: CGPoint(x: x, y: base + 15))
                }
            }
        }
        .allowsHitTesting(false)
    }

    private var needle: some View {
        VStack(spacing: 2) {
            Triangle().fill(Color.ink).frame(width: 14, height: 9)
            Capsule().fill(Color.ink).frame(width: 3.5, height: base - 11)
        }
        .allowsHitTesting(false)
    }
}

private struct Triangle: Shape {
    func path(in rect: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: rect.minX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
            p.closeSubpath()
        }
    }
}

/// Momentum ends on a tick, never between two.
private struct Detents: ScrollTargetBehavior {
    let pitch: CGFloat
    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        target.rect.origin.x = (target.rect.origin.x / pitch).rounded() * pitch
    }
}
