import SwiftUI

// MARK: Shutter

/// Ring and disc with one word in it. The same button starts a count and stops it.
struct Shutter: View {
    enum Look { case ink, light }

    let word: String
    var badge = 0
    var look = Look.ink
    var diameter: CGFloat = 108
    let action: () -> Void

    var body: some View {
        // Large text does not fit a disc: fall back to a capsule with the same word.
        ViewThatFits(in: .horizontal) {
            ShutterDisc(word: word, badge: badge, look: look, diameter: diameter, action: action)
            ShutterCapsule(word: word, badge: badge, look: look, action: action)
        }
    }
}

struct ShutterDisc: View {
    let word: String
    var badge = 0
    var look = Shutter.Look.ink
    var diameter: CGFloat = 96
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            DiscFit(diameter: diameter, room: diameter - 34) {
                // "Stop" becoming "Check" must not read as both words at once.
                ZStack {
                    Text(word).font(.system(.title3, weight: .semibold)).fixedSize().id(word).transition(.blurReplace)
                }
            }
        }
        .buttonStyle(DiscStyle(look: look, badge: badge))
    }
}

struct ShutterCapsule: View {
    let word: String
    var badge = 0
    var look = Shutter.Look.ink
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Text(word).id(word).transition(.blurReplace)
                if badge > 0 { CountBadge(count: badge) }
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(look == .ink ? SolidCapsule(fill: .ink, text: .paper) : SolidCapsule(fill: .white, text: .black))
    }
}

/// As wide as the disc while the word fits inside it, and impossibly wide when it does not, so `ViewThatFits` moves on.
private struct DiscFit: Layout {
    let diameter: CGFloat
    let room: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let word = subviews.first?.sizeThatFits(.unspecified).width ?? 0
        return CGSize(width: word <= room ? diameter : 10_000, height: diameter)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center, proposal: .unspecified)
    }
}

private struct DiscStyle: ButtonStyle {
    let look: Shutter.Look
    let badge: Int
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let fill = look == .ink ? Color.ink : .white
        configuration.label
            .foregroundStyle(look == .ink ? Color.paper : .black)
            .background {
                Circle().fill(fill).padding(look == .ink ? 9 : 8)
                    .opacity(enabled ? 1 : 0.3)
                    .scaleEffect(configuration.isPressed ? 0.93 : 1)
            }
            .overlay { Circle().strokeBorder(fill, lineWidth: 3) }
            .overlay(alignment: .topTrailing) {
                if badge > 0 { CountBadge(count: badge).offset(x: 2, y: 2).transition(.scale.combined(with: .opacity)) }
            }
            .contentShape(.circle)
            .animation(.snap, value: configuration.isPressed)
            .animation(.snap, value: badge)
    }
}

/// How many faces wait for an answer.
struct CountBadge: View {
    let count: Int
    var body: some View {
        Text(verbatim: "\(count)")
            .font(.system(.footnote, weight: .bold)).monospacedDigit()
            .foregroundStyle(.black)
            .padding(.horizontal, 7)
            .frame(minWidth: 24, minHeight: 24)
            .background(Color.camUnsure, in: .capsule)
            .rolls(Double(count))
            .accessibilityHidden(true)
    }
}

// MARK: Buttons

/// The main action on paper: a solid capsule. Glass would have nothing to show here.
struct SolidCapsule: ButtonStyle {
    var fill = Color.ink
    var text = Color.paper
    var height: CGFloat = 56
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .multilineTextAlignment(.center)
            .foregroundStyle(text)
            .padding(.horizontal, 22)
            .padding(.vertical, 8)
            .frame(minHeight: height)
            .background(fill.opacity(enabled ? 1 : 0.3), in: .capsule)
            .contentShape(.capsule)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.snap, value: configuration.isPressed)
    }
}

/// Glass is for controls that float over the camera or over scrolling faces, and nothing else.
struct GlassCapsule: ButtonStyle {
    var height: CGFloat = 44
    var font = Font.system(.callout, weight: .semibold)

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(font)
            .multilineTextAlignment(.center)
            .labelIconToTitleSpacing(5)
            .foregroundStyle(Color.ink)
            .padding(.horizontal, height >= 56 ? 22 : 15)
            .padding(.vertical, 6)
            .frame(minHeight: height)
            .glassEffect(.regular.interactive(), in: .capsule)
            .contentShape(.capsule)
    }
}

struct GlassCircle: ButtonStyle {
    var size: CGFloat = 46
    /// Lit: the torch is on.
    var lit = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: size * 0.37, weight: .semibold))
            .foregroundStyle(lit ? Color.black : Color.ink)
            .frame(width: size, height: size)
            .glassEffect(lit ? .regular.tint(.white).interactive() : .regular.interactive(), in: .circle)
            .contentShape(.circle)
    }
}

/// The second action on paper: the same capsule in the surface colour, with a hairline. Solid, so nothing shows through.
struct SurfaceCapsule: ButtonStyle {
    var height: CGFloat = 56

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .multilineTextAlignment(.center)
            .foregroundStyle(Color.ink)
            .padding(.horizontal, 22)
            .padding(.vertical, 8)
            .frame(minHeight: height)
            .background(Color.surface, in: .capsule)
            .overlay { Capsule().strokeBorder(Color.hair) }
            .shadow(color: .black.opacity(0.05), radius: 3, y: 2)
            .contentShape(.capsule)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.snap, value: configuration.isPressed)
    }
}

/// A round paper button: minus, plus, keyboard.
struct SurfaceCircle: ButtonStyle {
    var size: CGFloat = 50
    /// Told when a finger goes down on the button and when it lets go.
    var pressing: ((Bool) -> Void)?
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: size * 0.4, weight: .medium))
            // At the end of the range the button says so.
            .foregroundStyle(enabled ? Color.ink : Color.ink3)
            .frame(width: size, height: size)
            .background(Color.surface, in: .circle)
            .overlay { Circle().strokeBorder(Color.hair) }
            .shadow(color: .black.opacity(0.05), radius: 3, y: 2)
            .contentShape(.circle)
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.snap, value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, down in pressing?(down) }
    }
}

/// Minus or plus. A tap steps once; holding it keeps stepping.
struct StepButton: View {
    let symbol: String
    let step: () -> Void
    @State private var repeated = false
    @State private var hold: Task<Void, Never>?

    var body: some View {
        Button {
            // The tap that ends a hold has done its work already.
            if repeated { repeated = false } else { step() }
        } label: { Image(systemName: symbol) }
        .buttonStyle(SurfaceCircle(pressing: { down in
            hold?.cancel()
            hold = Task {
                if down {
                    try? await Task.sleep(for: .seconds(0.4))
                    while !Task.isCancelled {
                        repeated = true
                        step()
                        try? await Task.sleep(for: .seconds(0.08))
                    }
                } else {
                    // Let go beside the button: no tap follows to clear the mark.
                    try? await Task.sleep(for: .seconds(0.2))
                    if !Task.isCancelled { repeated = false }
                }
            }
        }))
        .onDisappear { hold?.cancel() }
    }
}

// MARK: Status

/// A state symbol on a filled disc. States never depend on colour alone.
struct StateDisc: View {
    let outcome: Outcome
    var size: CGFloat = 30
    /// The symbol's own colour; paper on a paper screen, dark over the camera.
    var glyph = Color.paper

    var body: some View {
        Image(systemName: outcome.symbol)
            .symbolRenderingMode(.palette)
            .foregroundStyle(glyph, outcome.color)
            .font(.system(size: size))
            .accessibilityHidden(true)
    }
}

/// Solid, so it reads over any video. Its text sits on the baseline of the line it is put in.
struct StatusChip: View {
    let outcome: Outcome
    /// A size down, for a long chip next to a wide number.
    var compact = false
    @ScaledMetric(relativeTo: .title3) private var disc: CGFloat = 22
    @ScaledMetric(relativeTo: .headline) private var smallDisc: CGFloat = 19

    var body: some View {
        if let text = outcome.chip {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                StateDisc(outcome: outcome, size: compact ? smallDisc : disc, glyph: .pitch)
                Text(text).rolls()
            }
            .font(.system(compact ? .headline : .title3, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(.white)
            .padding(.leading, 6)
            .padding(.trailing, compact ? 10 : 11)
            .padding(.vertical, 6)
            .background(Color.pitch, in: .capsule)
            .fixedSize()
            .transition(.scale(scale: 0.8).combined(with: .opacity))
        }
    }
}
