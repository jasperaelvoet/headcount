import HeadCountCore
import SwiftUI

/// One unsure pair at a time: the same person twice, or two people? There is no Finish here.
struct CheckView: View {
    let scan: ScanModel
    let stage: Stage
    let sweep: Date?
    let wide: Bool
    let back: () -> Void
    let done: () -> Void

    enum Verdict { case same, two }

    /// A question as it is put on screen. Everything it shows is fixed at that moment: the model moves on with the
    /// answer, while the pair, its bars and its place in the row stay for the answer's own animation.
    struct Asked: Identifiable {
        let person: Person
        let new: CGImage?
        let earlier: CGImage?
        let earlierNote: String
        let earlierCounted: Bool
        /// The count the answer bars start from.
        let count: Int
        let number: Int
        let total: Int
        var id: Int { person.id }
    }

    @State private var pair: Asked?
    @State private var verdict: Verdict?
    /// Answers given on this visit, for "2 of 3".
    @State private var answered = 0
    @State private var taps = 0
    @State private var lastAnswer = Date.distantPast
    /// When the pair on screen was put there. Nobody has judged a pair in its first moment.
    @State private var askedAt = Date.distantPast
    /// The answers come in last, once there has been time to look at the faces.
    @State private var ready = false
    /// The last tap that arrived with the screen, left over from the one before.
    @State private var carried = Date.distantPast
    @State private var forward = true
    @AccessibilityFocusState private var onQuestion: Bool
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.dynamicTypeSize) private var textSize
    /// Height of the captions under the faces. Large text wraps them, and the faces make room.
    @State private var captions: CGFloat = 50
    @ScaledMetric(relativeTo: .subheadline) private var disc: CGFloat = 20
    @ScaledMetric(relativeTo: .body) private var ofSize: CGFloat = 17

    private var large: Bool { textSize.isAccessibilitySize }

    var body: some View {
        Group {
            if wide { wideLayout } else { layout }
        }
        .safeAreaBar(edge: .top) { top }
        .sensoryFeedback(.selection, trigger: taps)
        .onAppear { show(scan.unsure.first, animated: false) }
        .task {
            try? await Task.sleep(for: .seconds(0.6))
            withAnimation(.snap) { ready = true }
        }
        // Undo, or anything else that changes the questions while no answer is playing.
        .onChange(of: scan.unsure.map(\.id)) {
            guard verdict == nil else { return }
            show(scan.unsure.first)
        }
    }

    // MARK: Layouts

    private var layout: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    question.padding(.top, 12)
                    Spacer(minLength: 16)
                    faces(most: 180).layoutPriority(1)
                    Spacer(minLength: 16)
                    reading
                }
                .padding(.horizontal, Metrics.margin)
                .padding(.bottom, 8)
                .frame(minHeight: geo.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
            // The answers stand on plain paper: no backdrop and no seam above them.
            .scrollEdgeEffectHidden(true, for: .bottom)
        }
        .safeAreaBar(edge: .bottom) { answers.padding(.horizontal, Metrics.margin).padding(.top, 12).padding(.bottom, 12) }
    }

    /// Unfolded: the faces on the left, and on the right one block that reads top to bottom: the question, its two
    /// answers, and what they do to the count. Both sides share a centre line.
    private var wideLayout: some View {
        HStack(spacing: 40) {
            faces(most: 240)
            VStack(alignment: .leading, spacing: 0) {
                question
                answers.padding(.top, 28)
                reading.padding(.top, 24)
            }
            .frame(maxWidth: 340)
        }
        .padding(.horizontal, Metrics.margin)
        .padding(.vertical, 12)
        // The whole screen, so the top bar sits at the top and not on the block.
        .frame(maxHeight: .infinity)
    }

    private var top: some View {
        let back = Button(action: back) { Label("Scan", systemImage: "chevron.left") }.fixedSize()
        // Undo keeps its place while hidden, so the progress stays in the middle.
        let undo = Button(action: undo) { Label("Undo", systemImage: "arrow.uturn.backward") }
            .fixedSize()
            .opacity(scan.canUndo ? 1 : 0)
            .disabled(!scan.canUndo)
            .accessibilityHidden(!scan.canUndo)
        // With large text the progress gets a row of its own.
        return ViewThatFits(in: .horizontal) {
            // Equal room on both sides: the progress sits in the middle, whatever the widths of the two buttons.
            HStack(spacing: 8) {
                back.frame(maxWidth: .infinity, alignment: .leading)
                progress
                undo.frame(maxWidth: .infinity, alignment: .trailing)
            }
            VStack(spacing: 8) {
                HStack {
                    back
                    Spacer(minLength: 8)
                    undo
                }
                progress
            }
        }
        .buttonStyle(GlassCapsule())
        .padding(.horizontal, 16)
        .padding(.top, stage.topGap)
        .padding(.bottom, 6)
        .animation(.snap, value: scan.canUndo)
    }

    /// The place of the question on screen. It moves on with the next pair, not with the tap.
    private var progress: some View {
        let current = pair?.number ?? 1, total = max(pair?.total ?? 1, 1)
        return VStack(spacing: 6) {
            if (2...8).contains(total) {
                HStack(spacing: 4) {
                    ForEach(1...total, id: \.self) { i in
                        Capsule().fill(i < current ? Color.ink : i == current ? Color.unsureFill : Color.ink3).frame(width: 16, height: 4)
                    }
                }
            }
            Text(verbatim: "\(current) of \(total)")
                .font(.footnote.weight(.semibold)).monospacedDigit()
                .foregroundStyle(Color.ink2)
                .rolls(Double(current))
        }
        .animation(.snap, value: current)
        .animation(.snap, value: total)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Question \(current) of \(total)")
    }

    private var question: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Same person?").font(.largeTitle.bold()).foregroundStyle(Color.ink)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($onQuestion)
            // Large text needs the room for the faces.
            if !large {
                Text("The camera wasn't sure. You decide.").font(.body).foregroundStyle(Color.ink2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: The pair

    private func faces(most: CGFloat) -> some View {
        // The faces are what the question is about: they keep a size at which two people can be told apart.
        let least: CGFloat = large ? 120 : 110
        return GeometryReader { g in
            let d = max(min((g.size.width - 12) / 2, g.size.height - captions - 12, most), least)
            ZStack {
                if let pair {
                    PairView(asked: pair, diameter: d, column: (g.size.width - 12) / 2, verdict: verdict, short: large) { captions = $0 }
                        // One picture before it moves: a face must never part from its ring on the way in.
                        .compositingGroup()
                        .id(pair.id)
                        // The old pair is gone within its first steps and the new one waits for that: two pairs
                        // never show through each other.
                        .transition(still ? .opacity : .asymmetric(
                            insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity).animation(.travel.delay(0.08)),
                            removal: .move(edge: forward ? .leading : .trailing).combined(with: .opacity.animation(.easeOut(duration: 0.1)))))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minHeight: least + 12 + captions, maxHeight: most + captions + 12)
    }

    // MARK: The reading

    private var reading: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Readout(count: scan.counted, expected: scan.expected, style: .checking(small: ofSize))
                    .slot(.readout, of: .checking, on: stage)
                Spacer(minLength: 8)
                if !scan.unsure.isEmpty {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        StateDisc(outcome: .unsure(0), size: disc)
                        Text(verbatim: "\(scan.unsure.count) to check").rolls(Double(scan.unsure.count))
                    }
                    .font(.subheadline.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(Color.unsure)
                    .transition(.opacity)
                }
            }
            // Large text gives the rule's room to the faces. The two numbers say the same.
            if !large {
                scan.rule(.checking, sweep: sweep)
                    .slot(.rule, of: .checking, on: stage)
            }
        }
        .animation(.snap, value: scan.unsure.count)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(scan.counted) of \(scan.expected) counted, \(scan.unsure.count) to check")
    }

    // MARK: Answers

    /// Equal weight: neither answer is the default. They belong to the pair on screen: while its answer plays they
    /// keep its numbers, the one that was tapped stays as it is and the other steps back.
    private var answers: some View {
        let count = pair?.count ?? scan.counted
        return VStack(spacing: 10) {
            AnswerBar(title: "Same person", symbol: "person.fill", effect: "stays", count: count) { answer(.same) }
                .opacity(verdict == .two ? 0.45 : 1)
            AnswerBar(title: "Two people", symbol: "person.2.fill", effect: "makes", count: count + 1) { answer(.two) }
                .opacity(verdict == .same ? 0.45 : 1)
        }
        .opacity(ready ? 1 : 0)
        .offset(y: ready ? 0 : 12)
        .disabled(scan.unsure.isEmpty || verdict != nil || !ready)
        // Each answer stays one line: what large text would add in height belongs to the faces.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        // A tap that lands here before the answers do is remembered: the ones after it in the same run are no answers.
        .overlay {
            if !ready { Color.clear.contentShape(.rect).onTapGesture { carried = .now } }
        }
    }

    private func answer(_ given: Verdict) {
        // A double tap must not answer the next question too, and a screen on its way out answers nothing. Nor does
        // a tap count that was on its way before the pair could be seen: the second tap on the button that led here,
        // or one tap too many at the end of a run of answers.
        guard stage.phase == .checking, verdict == nil, -lastAnswer.timeIntervalSinceNow > 0.35,
              -askedAt.timeIntervalSinceNow > 0.3, let person = scan.unsure.first, person.id == pair?.id else { return }
        // Taps that carry on in the rhythm of the one that led here belong to it, for a moment.
        guard ready, stage.since > 0.9, stage.since > 2.5 || -carried.timeIntervalSinceNow > 0.9 else { return carried = .now }
        lastAnswer = .now
        taps += 1
        answered += 1
        forward = true
        withAnimation(still ? nil : .travel) { verdict = given }
        // The count and the rule change at once; the faces show why for a moment longer.
        withAnimation(.snap) {
            if given == .same { scan.merge(person) } else { scan.confirm(person) }
        }
        Task {
            // The next pair sets off as the number lands.
            try? await Task.sleep(for: .seconds(still ? 0.1 : 0.25))
            if scan.unsure.isEmpty { done() } else { show(scan.unsure.first) }
        }
    }

    private func undo() {
        guard stage.phase == .checking, scan.canUndo else { return }
        taps += 1
        answered = max(answered - 1, 0)
        forward = false
        withAnimation(.snap) { scan.undo() }
    }

    private func show(_ next: Person?, animated: Bool = true) {
        guard let next else { return }
        let earlier = scan.counter.people.first { $0.id == next.possibleDuplicateOf }
        var note = ("Already counted", true)
        if let earlier, earlier.ignored { note = ("Removed earlier", false) }
        else if let earlier, earlier.possibleDuplicateOf != nil { note = ("Not counted yet", false) }
        let asked = Asked(person: next, new: scan.portraits[next.id], earlier: next.possibleDuplicateOf.flatMap { scan.portraits[$0] },
                          earlierNote: note.0, earlierCounted: note.1, count: scan.counted,
                          number: answered + 1, total: answered + scan.unsure.count)
        askedAt = .now
        withAnimation(still || !animated ? nil : .travel) {
            pair = asked
            verdict = nil
        }
        if animated { onQuestion = true }
    }
}

/// The new face and the one it resembles, side by side.
private struct PairView: View {
    let asked: CheckView.Asked
    let diameter: CGFloat
    /// Width of a caption: half the row, even under a small face, so large text wraps less.
    let column: CGFloat
    let verdict: CheckView.Verdict?
    /// Large text: one line under each face. The rings already say which one is counted.
    let short: Bool
    let captions: (CGFloat) -> Void

    var body: some View {
        let same = verdict == .same, two = verdict == .two
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                Portrait(image: asked.new, ring: two ? .counted : .unsure, diameter: diameter)
                    // Same person: the new face slides onto the earlier one and they become one.
                    .offset(x: same ? diameter + 12 : two ? -8 : 0)
                    .scaleEffect(same ? 0.94 : 1)
                    .opacity(same ? 0 : 1)
                    .zIndex(1)
                    .accessibilityElement()
                    .accessibilityLabel("New face")
                Portrait(image: asked.earlier, ring: asked.earlierCounted || two ? .counted : .plain, diameter: diameter)
                    .offset(x: two ? 8 : 0)
                    .accessibilityElement()
                    .accessibilityLabel("Earlier face")
            }
            .overlay {
                // Where they meet. Gone as soon as the question is answered.
                Image(systemName: "questionmark")
                    .font(.system(size: 19, weight: .heavy))
                    .foregroundStyle(.black)
                    .frame(width: 40, height: 40)
                    .background(Color.unsureFill, in: .circle)
                    .overlay { Circle().strokeBorder(Color.paper, lineWidth: 5).padding(-5) }
                    .scaleEffect(verdict == nil ? 1 : 0.4)
                    .opacity(verdict == nil ? 1 : 0)
                    .accessibilityHidden(true)
            }
            HStack(alignment: .top, spacing: 12) {
                caption("New face", "Not counted yet", .unsure, after: two ? "Counted" : nil)
                    .opacity(same ? 0 : 1)
                caption("Earlier face", asked.earlierNote, asked.earlierCounted ? .here : .ink2)
            }
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }, action: captions)
        }
    }

    /// `after` takes the note's place once the answer is "Two people". Two texts that swap, not one that changes: a
    /// changed text drops out of a pair that is leaving the screen.
    private func caption(_ title: String, _ note: String, _ color: Color, after: String? = nil) -> some View {
        VStack(spacing: 2) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
            if !short {
                // One goes before the other comes: crossing in place they read "NotCounted yet".
                ZStack {
                    Text(note).foregroundStyle(color).opacity(after == nil ? 1 : 0)
                        .animation(.easeOut(duration: 0.07), value: after == nil)
                    Text("Counted").foregroundStyle(Color.here).opacity(after == nil ? 0 : 1)
                        .animation(.easeOut(duration: 0.12).delay(after == nil ? 0 : 0.07), value: after == nil)
                }
                .font(.footnote)
            }
        }
        .multilineTextAlignment(.center)
        .frame(width: column)
        .accessibilityHidden(true)
    }
}

/// A large round face inside a ring that tells its state: dashed amber for not counted yet, solid green for counted.
private struct Portrait: View {
    enum Ring { case unsure, counted, plain }
    let image: CGImage?
    let ring: Ring
    let diameter: CGFloat

    var body: some View {
        Circle().fill(Color.wash)
            .overlay {
                if let image { Image(decorative: image, scale: 1).resizable().scaledToFill() }
            }
            .clipShape(.circle)
            .padding(8)
            .overlay {
                Circle().inset(by: 1.5).stroke(Color.unsureFill, style: .init(lineWidth: 3, lineCap: .round, dash: [9, 8]))
                    .opacity(ring == .unsure ? 1 : 0)
                Circle().inset(by: 1.5).stroke(ring == .plain ? Color.ink3 : Color.here, lineWidth: 3)
                    .opacity(ring == .unsure ? 0 : 1)
            }
            .frame(width: diameter, height: diameter)
    }
}

/// A full-width answer in thumb reach, with what it does to the count.
private struct AnswerBar: View {
    let title: String
    let symbol: String
    let effect: String
    let count: Int
    let action: () -> Void
    @ScaledMetric(relativeTo: .headline) private var glyph: CGFloat = 19

    var body: some View {
        Button(action: action) {
            // The symbol grows with the text. When the two no longer fit one line, the symbol goes before the words wrap.
            ViewThatFits(in: .horizontal) {
                line(symbol: true, wraps: false)
                line(symbol: false, wraps: false)
                line(symbol: false, wraps: true)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 64)
        }
        .buttonStyle(Style())
        .accessibilityLabel("\(title), \(effect) \(count)")
    }

    private func line(symbol shown: Bool, wraps: Bool) -> some View {
        HStack(spacing: 12) {
            if shown { Image(systemName: symbol).font(.system(size: glyph, weight: .semibold)).frame(width: glyph * 1.8) }
            Text(title).font(.headline).fixedSize(horizontal: !wraps, vertical: false)
            Spacer(minLength: 8)
            Text("\(Text(effect).foregroundStyle(Color.paper.opacity(0.62))) \(Text(verbatim: "\(count)").fontWeight(.semibold))")
                .font(.callout).monospacedDigit()
                .rolls(Double(count))
                .fixedSize(horizontal: !wraps, vertical: false)
        }
    }

    private struct Style: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .foregroundStyle(Color.paper)
                .background(Color.ink, in: .rect(cornerRadius: 22, style: .continuous))
                .opacity(configuration.isPressed ? 0.8 : 1)
                .scaleEffect(configuration.isPressed ? 0.98 : 1)
                .animation(.snap, value: configuration.isPressed)
        }
    }
}
