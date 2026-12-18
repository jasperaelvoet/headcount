import SwiftUI

/// The count and "of N". The same reading on every screen; only its size and its ground change, and both animate.
struct Readout: View, Animatable {
    struct Style: Equatable {
        var size: CGFloat
        var small: CGFloat
        /// 0 over the camera, 1 on paper.
        var tone: CGFloat
    }

    var count: Int
    var expected: Int
    var style: Style
    /// Over the camera the number changes several times a second. It rolls faster there, so it is sharp in between.
    var brisk = false
    /// The number on screen while it is brisk. Several people counted in one moment would each start a roll on top
    /// of the last, and large digits rolling over each other cost more than a display refresh. One roll at a time:
    /// the number waits out the roll in progress and then goes straight to the latest count.
    @State private var held: Int?
    @State private var rolled = Date.distantPast
    private static let roll = 0.18

    nonisolated var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get { .init(style.size, .init(style.small, style.tone)) }
        set { style = Style(size: newValue.first, small: newValue.second.first, tone: newValue.second.second) }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: style.size * 0.07) {
            Text(verbatim: "\(number)")
                .numeral(style.size)
                .foregroundStyle(Color.white.mix(with: .ink, by: style.tone))
                .rolls(Double(number))
            Text(verbatim: "of \(expected)")
                .font(.system(size: style.small, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(Color.white.mix(with: .ink2, by: style.tone))
        }
        .fixedSize()
        // A soft shadow under white digits, for a bright wall or a row of white shirts. None on paper.
        .shadow(color: .black.opacity(0.35 * (1 - style.tone)), radius: 12)
        .animation(brisk ? .snap.speed(1.7) : .snap, value: number)
        .task(id: brisk ? count : nil) {
            guard brisk else { return held = nil }
            let wait = Self.roll + rolled.timeIntervalSinceNow
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            guard !Task.isCancelled else { return }
            held = count
            rolled = .now
        }
    }

    private var number: Int { brisk ? held ?? count : count }
}

extension Readout.Style {
    /// Three digits get a smaller face, so "137 of 150" still fits a phone.
    static func scanning(_ expected: Int) -> Self { .init(size: expected > 99 ? 112 : 128, small: 30, tone: 0) }
    /// "of N" grows with the text size, up to a point; the number does not.
    static func checking(small: CGFloat = 17) -> Self { .init(size: 44, small: min(small, 28), tone: 1) }
    /// With large text the number gives some of its height to the faces below.
    static func result(_ expected: Int, largeText: Bool = false) -> Self {
        .init(size: largeText ? 128 : expected > 99 ? 150 : 190, small: expected > 99 || largeText ? 28 : 34, tone: 1)
    }
}

/// A number rolls when it changes. With Reduce Motion it just changes.
private struct Rolls: ViewModifier {
    let value: Double?
    @Environment(\.accessibilityReduceMotion) private var still

    func body(content: Content) -> some View {
        content.contentTransition(still ? .identity : value.map { .numericText(value: $0) } ?? .numericText())
    }
}

extension View {
    /// Every rolling number in the app goes through here, so Reduce Motion stops them all.
    func rolls(_ value: Double? = nil) -> some View { modifier(Rolls(value: value)) }
}
