import SwiftUI

/// One question, one number, one button. Set the rule here; the camera fills it.
struct StartView: View {
    /// Centre of the shutter on screen. The scan screen opens out of it.
    @Binding var disc: CGPoint
    /// The scan screen is opening over this one right now.
    let opening: Bool
    let start: (Int) -> Void
    /// Opens "How it works".
    let help: () -> Void

    /// The number between launches. The screen itself runs on `expected`: a change to stored defaults made while the
    /// view updates does not redraw it, which left the dial one key press behind the number.
    @AppStorage("expected") private var saved = 24
    @State private var expected: Int
    @State private var text = ""
    /// Just focused: the whole number is selected, so the first digit replaces it.
    @State private var selected = false
    /// What the dial or a step button just put in the field. That is not a key press and must not be read as one.
    @State private var stepped: String?
    @State private var starts = 0
    /// Heights of the question, the dial, the shutter and the privacy line. The number gets what they leave, so large
    /// text shrinks the number before anything has to scroll.
    @State private var taken: [Int: CGFloat] = [:]
    /// Safe area at the sides: a foldable keeps a strip for the clock there.
    @State private var sides = EdgeInsets()
    @State private var wide = false
    /// Width between the safe-area edges.
    @State private var span: CGFloat = 0
    @FocusState private var typing: Bool
    /// The layout for typing. It follows the focus with an animation of its own: the focus itself changes without one.
    @State private var padUp = false
    /// Start was tapped above the number pad. The pad leaves, but the layout holds still while the scan screen opens
    /// over it, at the height it had: nothing jumps on the way out.
    @State private var held: CGFloat?
    @State private var height: CGFloat = 0
    /// The Start capsule above the number pad, on screen.
    @State private var bar = CGRect.zero
    @Environment(\.dynamicTypeSize) private var textSize
    private let range = 1...999

    init(disc: Binding<CGPoint>, opening: Bool, start: @escaping (Int) -> Void, help: @escaping () -> Void) {
        _disc = disc
        self.opening = opening
        self.start = start
        self.help = help
        // Also reads the `-expected` launch argument.
        let stored = UserDefaults.standard.integer(forKey: "expected")
        _expected = State(initialValue: (1...999).contains(stored) ? stored : 24)
    }

    private var typed: Int? { Int(text).flatMap { range.contains($0) ? $0 : nil } }
    /// The dial follows the saved number, which never holds a half-edited one.
    private var number: Binding<Int> { Binding(get: { expected }, set: { set($0) }) }
    private var large: Bool { textSize.isAccessibilitySize }
    /// Start rides in the bottom bar above the number pad, and with large text, where the word needs a capsule that
    /// must stay on screen whatever scrolls.
    private var barred: Bool { padUp || large }
    /// The number pad sits in the middle of the screen, clock strip or not. While it is up everything shares its
    /// centre line, and on the unfolded screen, where the column is far from the strip, it always does.
    private var shift: CGFloat { wide || padUp ? (sides.trailing - sides.leading) / 2 : 0 }
    /// Width of the column. Moved over to the pad's centre line it must still clear the strip, so it gives up on both
    /// sides what the strip takes on one. On the closed iPhone Duo that is the difference between a plus button
    /// beside the clock and one underneath it.
    private var column: CGFloat { span > 0 ? min(480, span - 2 * abs(shift)) : 480 }
    /// Narrowed like that, the column has the width of the strip as a margin on either side already.
    private var margin: CGFloat { span > 0 && column < min(480, span) ? 16 : Metrics.margin }

    var body: some View {
        GeometryReader { geo in
            let height = held ?? geo.size.height
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(spacing: 0) {
                        question.measured { taken[0] = $0 }
                        Spacer(minLength: padUp ? 24 : 16)
                        hero(height: room(in: height)).id("number")
                        Spacer(minLength: padUp ? 12 : 16)
                        dial.measured { taken[1] = $0 }
                        Spacer(minLength: barred ? 12 : 16)
                        if !barred {
                            // Gone before the capsule shows above the number pad: never two Start buttons at once.
                            shutter.measured { taken[2] = $0 }
                                .transition(.asymmetric(insertion: .opacity, removal: .opacity.animation(.easeOut(duration: 0.08))))
                        } else if !padUp {
                            privacy.padding(.bottom, 12).measured { taken[3] = $0 }
                        }
                    }
                    .padding(.horizontal, margin)
                    .frame(maxWidth: column)
                    .frame(maxWidth: .infinity, minHeight: height, alignment: .top)
                    .padding(.leading, shift)
                    .padding(.trailing, -shift)
                    // A tap on empty paper puts the number pad away.
                    .contentShape(.rect)
                    .onTapGesture { typing = false }
                }
                // Bounces only while typing, where a pull down takes the number pad with it.
                .scrollBounceBehavior(typing ? .always : .basedOnSize)
                .scrollDismissesKeyboard(.interactively)
                .scrollIndicators(.hidden)
                .scrollEdgeEffectHidden(true, for: .bottom)
                .onChange(of: typing) { _, now in
                    guard now else { return }
                    // Where the pad leaves too little room, the number and the dial are what stays in sight.
                    Task {
                        try? await Task.sleep(for: .seconds(0.45))
                        withAnimation(.snap) { scroll.scrollTo("number", anchor: .top) }
                    }
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .background { Color.paper.ignoresSafeArea() }
        .safeAreaBar(edge: .bottom) {
            if barred {
                Button(action: go) { Text("Start").frame(maxWidth: .infinity) }
                    .buttonStyle(SolidCapsule())
                    .disabled(typed == nil)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                    .reportsFrame { frame in
                        disc = CGPoint(x: frame.midX, y: frame.midY)
                        if held == nil { bar = frame }
                    }
                    // The pad takes the bar down with it at once. The scan screen opens out of the copy below.
                    .opacity(held == nil ? 1 : 0)
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                    .padding(.bottom, 10)
                    .frame(maxWidth: column)
                    .frame(maxWidth: .infinity)
                    // On the same centre line as the column above it and the number pad below it.
                    .padding(.leading, shift)
                    .padding(.trailing, -shift)
                    // It comes in once the round Start has gone.
                    .transition(.asymmetric(insertion: .opacity.animation(.snap.delay(0.1)), removal: .opacity))
            }
        }
        .overlay {
            // The capsule that was tapped, where it was tapped, until the scan screen has opened out of it.
            if held != nil {
                GeometryReader { g in
                    let origin = g.frame(in: .global).origin
                    Text("Start").font(.headline).foregroundStyle(Color.paper)
                        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                        .frame(width: bar.width, height: bar.height)
                        .background(Color.ink, in: .capsule)
                        .position(x: bar.midX - origin.x, y: bar.midY - origin.y)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .transition(.identity)
            }
        }
        .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { sides = $0 }
        .onGeometryChange(for: Bool.self) { $0.size.width > Metrics.wide } action: { wide = $0 }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { span = $0 }
        .animation(.snap, value: wide)
        // Covered by the scan screen: back to rest, unseen, so the way back from the scan leads into the round Start.
        .onChange(of: opening) { _, now in
            guard !now else { return }
            held = nil
            padUp = typing
        }
        .sensoryFeedback(.selection, trigger: text)
        .sensoryFeedback(.impact(weight: .medium), trigger: starts)
        .onAppear { text = String(expected) }
        .onChange(of: expected) { saved = expected }
        .onChange(of: text) { old, new in edit(from: old, to: new) }
        .onChange(of: typing) { _, now in
            selected = now && typed != nil
            // Left empty: back to the last good number.
            if !now, typed == nil { text = String(expected) }
            // Not while the scan screen opens out of the capsule: then the layout holds still.
            if now || held == nil { withAnimation(.snap) { padUp = now } }
        }
    }

    /// Height for the number: what the other blocks and the gaps between them leave.
    private func room(in height: CGFloat) -> CGFloat {
        let below = barred ? (padUp ? 0 : taken[3] ?? 0) : taken[2] ?? 0
        let gaps: CGFloat = padUp ? 48 : barred ? 44 : 48
        return height - (taken[0] ?? 0) - (taken[1] ?? 0) - below - gaps
    }

    private var question: some View {
        VStack(spacing: 6) {
            Text("How many people?").font(.title2.weight(.semibold)).foregroundStyle(Color.ink)
                .frame(maxWidth: .infinity)
                .overlay(alignment: .trailing) {
                    // On the line of the question, at the edge of the column. A bare glyph: the largest text leaves
                    // the question little more than its width on either side.
                    Button {
                        typing = false
                        help()
                    } label: {
                        Image(systemName: "questionmark.circle").font(.system(size: 22)).foregroundStyle(Color.ink2)
                            .frame(width: 44, height: 44)
                            .contentShape(.rect)
                    }
                    .offset(x: 11)
                    .accessibilityLabel("How it works")
                }
            // Large text and the number pad together leave no room for a second sentence.
            if !(large && padUp) {
                Text("Count the adults too, but not yourself.").font(.subheadline).foregroundStyle(Color.ink2)
            }
        }
        .multilineTextAlignment(.center)
        .padding(.top, barred ? 16 : 24)
        // The number is the hero at every text size. The words stop growing before they crowd it.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    // MARK: The number

    /// A drawn number over an invisible field. An editing field cannot hold a 296 pt numeral without clipping or
    /// jumping, and it would bring its own caret and selection handles.
    private func hero(height: CGFloat) -> some View {
        let tallest = Numeral.cap * (padUp ? 232 : 296)
        // Never a small number: below this the screen scrolls instead.
        let least = padUp ? 100 : Numeral.cap * 220
        return GeometryReader { g in
            let digits = typing && text.isEmpty ? "0" : text.isEmpty ? String(expected) : text
            // One and two digits share a size; three shrink to stay inside the margins.
            let size = min(g.size.height / Numeral.cap,
                           Numeral.size(fitting: g.size.width - (padUp ? 60 : 12), digits: max(digits.count, 2), max: 296))
            Text(verbatim: digits)
                .numeral(size)
                .foregroundStyle(typing && text.isEmpty ? Color.ink3 : Color.ink)
                .rolls(Double(typed ?? 0))
                .background {
                    // Selected: a quiet grey that hugs the digits. Colour is kept for states.
                    if selected {
                        RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.ink.opacity(0.08))
                            .padding(.horizontal, -2)
                            .padding(.vertical, -6)
                    }
                }
                .overlay(alignment: .trailing) {
                    if typing, !selected { Caret(height: Numeral.cap * size).offset(x: size * 0.07 + 5) }
                }
                .fixedSize()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .animation(.snap, value: digits)
                .animation(.snap, value: selected)
        }
        .frame(height: min(max(height, least), tallest))
        .background {
            TextField("", text: $text)
                .keyboardType(.numberPad)
                .focused($typing)
                .frame(width: 1, height: 1)
                .opacity(0)
                .accessibilityHidden(true)
        }
        .contentShape(.rect)
        .onTapGesture { typing = true }
        .accessibilityElement()
        .accessibilityLabel("People expected")
        .accessibilityValue("\(typed ?? expected)")
        .accessibilityHint("Swipe up or down to change. Double tap to type.")
        .accessibilityAdjustableAction { direction in
            set((typed ?? expected) + (direction == .increment ? 1 : -1))
        }
        .accessibilityAction { typing = true }
    }

    /// The number pad only appends and deletes, so "selected" is enough to make typing replace the old number.
    private func edit(from old: String, to new: String) {
        // Set by the dial or a step button: nothing was typed, and a selected number stays selected.
        if new == stepped { return stepped = nil }
        stepped = nil
        var digits = new.filter { ("0"..."9").contains($0) }
        if selected, typing {
            if digits.count > old.count, digits.hasPrefix(old) {
                digits.removeFirst(old.count)
                selected = false
            } else if digits.count < old.count {
                digits = ""
                selected = false
            }
        }
        digits = String(digits.drop(while: { $0 == "0" }).prefix(3))
        if digits != new { text = digits }
        if let n = Int(digits), range.contains(n) { expected = n }
    }

    /// The dial, the step buttons and VoiceOver set the number directly.
    private func set(_ n: Int) {
        guard range.contains(n) else { return }
        expected = n
        let digits = String(n)
        guard text != digits else { return }
        stepped = digits
        text = digits
    }

    // MARK: The dial

    private var dial: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                step(-1, "minus", "One fewer")
                Dial(value: number, range: range)
                step(1, "plus", "One more")
            }
            // Typing has to be findable without a caption.
            Button { typing.toggle() } label: {
                // One fades into the other. A symbol replacement leaves the button blank halfway.
                ZStack {
                    Image(systemName: "keyboard").opacity(padUp ? 0 : 1)
                    Image(systemName: "keyboard.chevron.compact.down").opacity(padUp ? 1 : 0)
                }
            }
            .buttonStyle(SurfaceCircle(size: 44))
            .accessibilityLabel(typing ? "Hide the number pad" : "Type the number")
        }
    }

    private func step(_ by: Int, _ symbol: String, _ label: String) -> some View {
        // Read when it fires, not when it was drawn: a held button steps on from the number it has reached.
        StepButton(symbol: symbol) { set((typed ?? expected) + by) }
            .disabled(!range.contains((typed ?? expected) + by))
            .accessibilityLabel(label)
    }

    // MARK: Start

    private var shutter: some View {
        VStack(spacing: 0) {
            Shutter(word: "Start", action: go)
                .disabled(typed == nil)
                .reportsFrame { disc = CGPoint(x: $0.midX, y: $0.midY) }
            privacy
                .padding(.vertical, 6)
                // With the 108 pt ring this puts the disc where the scan screen has its own.
                .frame(minHeight: Metrics.shutterLift - 54)
        }
    }

    private var privacy: some View {
        Label("Faces stay on this iPhone. Erased when you finish.", systemImage: "lock")
            .font(.footnote)
            .labelIconToTitleSpacing(5)
            .foregroundStyle(Color.ink2)
            .multilineTextAlignment(.center)
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    private func go() {
        guard let typed else { return }
        starts += 1
        // From above the number pad the scan screen opens out of the capsule, over a layout that keeps still.
        if typing { held = height }
        typing = false
        start(typed)
    }
}

private extension View {
    func measured(_ height: @escaping (CGFloat) -> Void) -> some View {
        onGeometryChange(for: CGFloat.self, of: { $0.size.height }, action: height)
    }

    /// Where the Start button is on screen, whichever shape it has: the scan screen opens out of its centre.
    func reportsFrame(_ frame: @escaping (CGRect) -> Void) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame($0) }
    }
}

/// The green caret of the hero number.
private struct Caret: View {
    let height: CGFloat
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        Capsule().fill(Color.here)
            .frame(width: 5, height: height)
            .phaseAnimator(still ? [1.0] : [1.0, 0.0]) { caret, opacity in
                caret.opacity(opacity)
            } animation: { _ in .easeInOut(duration: 0.5) }
    }
}
