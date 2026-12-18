import SwiftUI

/// Four moving pictures before the first count, and again from the question mark on Start. They are drawings in a
/// frame, with none of the app's own controls in them: nobody should take one for a scan that has started.
struct IntroView: View {
    /// Before the first count. Later it was asked for, and ends with "Done".
    let first: Bool
    let done: () -> Void

    @State private var page = 0

    private static let titles: [LocalizedStringKey] = [
        "Sweep past your group", "It asks when it isn't sure", "See who is missing", "Faces stay on your iPhone",
    ]
    private static let texts: [LocalizedStringKey] = [
        "Move your iPhone slowly across everyone. Each face is counted once, even when you pass it again.",
        "If two faces look alike, you see both and decide. Nobody is counted on a guess.",
        "You know at once whether everyone is here, or how many are still missing.",
        "Nothing is saved or sent anywhere. Every face is erased when you finish.",
    ]
    private var last: Bool { page == Self.titles.count - 1 }

    var body: some View {
        VStack(spacing: 0) {
            top
            TabView(selection: $page) {
                ForEach(Self.titles.indices, id: \.self) { i in
                    sheet(i).tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            Button {
                if last { done() } else { withAnimation(.travel) { page += 1 } }
            } label: {
                Text(last ? (first ? "Start counting" : "Done") : "Continue")
                    .contentTransition(.opacity)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(SolidCapsule())
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 12)
        }
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity)
        .background { Color.paper.ignoresSafeArea() }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .sensoryFeedback(.selection, trigger: page)
    }

    private var top: some View {
        HStack {
            Text("How it works")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.ink2)
            HStack(spacing: 4) {
                ForEach(Self.titles.indices, id: \.self) { i in
                    Capsule().fill(i == page ? Color.ink : Color.ink3).frame(width: 16, height: 4)
                }
            }
            .animation(.snap, value: page)
            .padding(.leading, 6)
            .accessibilityElement()
            .accessibilityLabel("Page \(page + 1) of \(Self.titles.count)")
            Spacer(minLength: 8)
            Button("Skip", action: done)
                .font(.callout.weight(.semibold))
                .foregroundStyle(Color.ink2)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
                .opacity(last ? 0 : 1)
                .disabled(last)
        }
        .frame(height: 44)
        .padding(.horizontal, Metrics.margin)
        .padding(.top, 4)
    }

    private func sheet(_ i: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Picture(kind: i, playing: page == i)
                .frame(minHeight: 150, maxHeight: 400)
                .padding(.horizontal, 16)
                .padding(.top, 6)
            VStack(alignment: .leading, spacing: 6) {
                Text(Self.titles[i]).font(.largeTitle.bold()).foregroundStyle(Color.ink)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                    .accessibilityAddTraits(.isHeader)
                Text(Self.texts[i]).font(.body).foregroundStyle(Color.ink2)
                    .lineLimit(3, reservesSpace: true)
                    .minimumScaleFactor(0.8)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, Metrics.margin)
            .padding(.top, 22)
            .padding(.bottom, 10)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: The pictures

/// One picture in its frame. Its drawing is a function of the time since the page came up, so it loops by itself and
/// starts over whenever the page is turned to.
private struct Picture: View {
    let kind: Int
    let playing: Bool
    @State private var start = Date.now
    @Environment(\.accessibilityReduceMotion) private var still
    /// With Reduce Motion each picture rests at the moment that says the most.
    private static let rest = [4.2, 3.0, 4.0, 5.0]

    var body: some View {
        GeometryReader { g in
            EveryFrame(paused: !playing || still) { now in
                let t = still ? Self.rest[kind] : max(now.timeIntervalSince(start), 0)
                switch kind {
                case 0: SweepPicture(t: t, size: g.size)
                case 1: AskPicture(t: t, size: g.size)
                case 2: ResultPicture(t: t, size: g.size)
                default: ErasePicture(t: t, size: g.size)
                }
            }
        }
        .background { LinearGradient(colors: [Color(white: 0.56), Color(white: 0.40)], startPoint: .top, endPoint: .bottom) }
        .clipShape(.rect(cornerRadius: 32, style: .continuous))
        .onAppear { start = .now }
        .onChange(of: playing) { if playing { start = .now } }
        // The words in a picture are part of the drawing. They keep its scale.
        .dynamicTypeSize(.large)
        .accessibilityHidden(true)
    }
}

private enum Mark { case none, looking, counted, unsure }

/// A phone passes over the group and back. What it has seen keeps its tick, and the number does not rise twice.
private struct SweepPicture: View {
    let t: Double
    let size: CGSize
    private static let loop = 10.0

    private var w: CGFloat { size.width }
    private var h: CGFloat { size.height }
    private var tau: Double { t.truncatingRemainder(dividingBy: Self.loop) }
    private var phoneWidth: CGFloat { min(w * 0.3, h * 0.4) }
    private var phoneHeight: CGFloat { min(h * 0.66, phoneWidth * 1.9) }
    private var left: CGFloat { w * 0.17 }
    private var right: CGFloat { w * 0.83 }

    private func front(_ i: Int) -> Bool { i % 2 == 1 }
    private func side(_ i: Int) -> CGFloat { min(w * 0.34, h * 0.56) * (front(i) ? 1 : 0.86) }
    private func head(_ i: Int) -> CGPoint {
        CGPoint(x: w * (0.11 + 0.78 * CGFloat(i) / CGFloat(Crowd.people.count - 1)), y: h * (front(i) ? 0.62 : 0.51))
    }

    /// Where the phone is: out over 3.4 s, a breath, back over 3 s.
    private var phone: CGFloat {
        func ease(_ u: Double) -> CGFloat { CGFloat((1 - cos(.pi * min(max(u, 0), 1))) / 2) }
        if tau < 4.5 { return left + (right - left) * ease((tau - 0.6) / 3.4) }
        return right - (right - left) * ease((tau - 4.5) / 3)
    }

    /// The moment the phone first has this face in its frame.
    private func seen(_ i: Int) -> Double {
        let e = Double(min(max((head(i).x - (phoneWidth / 2 - 4) - left) / (right - left), 0), 1))
        return 0.6 + 3.4 * acos(1 - 2 * e) / .pi
    }

    private func mark(_ i: Int) -> Mark {
        let since = tau - seen(i)
        if tau > 9.4 || since < 0.1 { return .none }
        if since < 0.5 { return .looking }
        return i == Crowd.twin ? .unsure : .counted
    }

    var body: some View {
        let marks = Crowd.people.indices.map(mark)
        let count = marks.count { $0 == .counted }
        let centre = CGPoint(x: phone, y: h * 0.565)
        let frame = CGRect(x: centre.x - phoneWidth / 2, y: centre.y - phoneHeight / 2, width: phoneWidth, height: phoneHeight)
        ZStack(alignment: .topLeading) {
            // The back row first, so the front row stands before it.
            ForEach(Crowd.people.indices.sorted { !front($0) && front($1) }, id: \.self) { i in
                let s = side(i), top = head(i).y - s * Bust.head.y
                Bust(who: Crowd.people[i])
                    .frame(width: s, height: h - top)
                    .position(x: head(i).x, y: (top + h) / 2)
            }
            // Everything the phone is not looking at is a little darker.
            Path { p in
                p.addRect(CGRect(origin: .zero, size: size))
                p.addRoundedRect(in: frame, cornerSize: CGSize(width: phoneWidth * 0.2, height: phoneWidth * 0.2))
            }
            .fill(Color.black.opacity(0.3), style: FillStyle(eoFill: true))
            ForEach(Crowd.people.indices, id: \.self) { i in
                let d = side(i) * Bust.radius * 2 * 1.22
                Ring(mark: marks[i], diameter: d, badge: 15)
                    .frame(width: d, height: d)
                    .position(head(i))
            }
            RoundedRectangle(cornerRadius: phoneWidth * 0.2, style: .continuous)
                .strokeBorder(.white, lineWidth: 3)
                .frame(width: phoneWidth, height: phoneHeight)
                .position(centre)
            Text(verbatim: "\(count)")
                .font(Numeral.font(26))
                .foregroundStyle(.white)
                .rolls(Double(count))
                .animation(.snap, value: count)
                .frame(minWidth: 26)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Color.pitch, in: .capsule)
                .position(x: centre.x, y: frame.minY - 24)
        }
        .frame(width: w, height: h, alignment: .topLeading)
    }
}

/// The marker of the scan screen: a white ring while looking, green and ticked once counted, dashed amber while unsure.
private struct Ring: View {
    let mark: Mark
    let diameter: CGFloat
    var badge: CGFloat = 20

    private var color: Color { mark == .counted ? .camCounted : mark == .unsure ? .camUnsure : .white }

    var body: some View {
        ZStack {
            if mark != .none {
                Circle()
                    .strokeBorder(color, style: StrokeStyle(lineWidth: mark == .looking ? 2 : 3, lineCap: .round,
                                                            dash: mark == .unsure ? [6, 5] : []))
                    .transition(.scale(scale: 1.3).combined(with: .opacity))
            }
            if badge > 0, mark == .counted || mark == .unsure {
                Image(systemName: mark == .counted ? "checkmark" : "questionmark")
                    .font(.system(size: badge * 0.5, weight: .heavy))
                    .foregroundStyle(.black)
                    .frame(width: badge, height: badge)
                    .background(color, in: .circle)
                    // On the ring, lower right.
                    .offset(x: diameter * 0.354, y: diameter * 0.354)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .animation(.snap, value: mark)
    }
}

/// Two faces that look alike, and the two answers. One is picked, turn about: they stay two, or become one.
private struct AskPicture: View {
    let t: Double
    let size: CGSize
    private static let loop = 6.6

    var body: some View {
        let tau = t.truncatingRemainder(dividingBy: Self.loop)
        let two = Int(t / Self.loop) % 2 == 0
        let answered = tau >= 2.1 && tau < 6.0
        let pressed = tau >= 1.8 && tau < 6.0
        let d = min(size.width * 0.36, size.height * 0.48)
        let apart = d / 2 + 8
        let merged = answered && !two
        ZStack {
            face(Crowd.twin, d, ring: answered ? .counted : .unsure)
                .offset(x: merged ? 0 : -apart)
                .opacity(merged ? 0 : 1)
            face(Crowd.earlier, d, ring: .counted)
                .offset(x: merged ? 0 : apart)
            Image(systemName: "questionmark")
                .font(.system(size: 16, weight: .heavy))
                .foregroundStyle(.black)
                .frame(width: 36, height: 36)
                .background(Color.camUnsure, in: .circle)
                .scaleEffect(answered ? 0.01 : 1)
                .opacity(answered ? 0 : 1)
        }
        .animation(.travel, value: answered)
        .position(x: size.width / 2, y: size.height * 0.41)
        HStack(spacing: 10) {
            chip("Same person", "person.fill", picked: pressed && !two, ripple: tau - 1.8)
            chip("Two people", "person.2.fill", picked: pressed && two, ripple: tau - 1.8)
        }
        .animation(.snap, value: pressed)
        .position(x: size.width / 2, y: size.height * 0.85)
    }

    private func face(_ who: Int, _ d: CGFloat, ring: Mark) -> some View {
        Portrait(who: Crowd.people[who])
            .clipShape(.circle)
            .padding(7)
            .overlay { Ring(mark: ring, diameter: d, badge: ring == .unsure ? 0 : 24) }
            .frame(width: d, height: d)
    }

    private func chip(_ title: LocalizedStringKey, _ symbol: String, picked: Bool, ripple: Double) -> some View {
        Label(title, systemImage: symbol)
            .font(.subheadline.weight(.semibold))
            .labelIconToTitleSpacing(6)
            .foregroundStyle(picked ? .black : .white)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(picked ? AnyShapeStyle(.white) : AnyShapeStyle(Color.pitch.opacity(0.55)), in: .capsule)
            .fixedSize()
            .overlay {
                // The touch that picks it.
                if picked, ripple > 0, ripple < 0.5 {
                    Circle().stroke(.white, lineWidth: 2)
                        .frame(width: 44, height: 44)
                        .scaleEffect(0.5 + ripple * 3)
                        .opacity(1 - ripple * 2)
                }
            }
    }
}

/// The count climbs to the number expected. Until it gets there, the people who are short are red.
private struct ResultPicture: View {
    let t: Double
    let size: CGSize
    private static let loop = 7.4
    private var expected: Int { Crowd.people.count }

    var body: some View {
        let tau = t.truncatingRemainder(dividingBy: Self.loop)
        let count = tau < 1.3 ? 6 : tau < 2.6 ? 7 : tau < 6.9 ? 8 : 6
        let all = count == expected
        let outcome: Outcome = all ? .matched(expected) : .short(expected - count)
        VStack(spacing: size.height * 0.07) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: "\(count)")
                    .numeral(min(size.height * 0.4, 150))
                    .rolls(Double(count))
                Text(verbatim: "of \(expected)").font(.system(size: 24, weight: .medium)).opacity(0.72)
            }
            .foregroundStyle(.white)
            HStack(alignment: .bottom, spacing: 9) {
                ForEach(0..<expected, id: \.self) { i in
                    Capsule()
                        .fill(i < count ? (all ? Color.camCounted : .white) : .clear)
                        .overlay { if i >= count { Capsule().strokeBorder(Color.missing, lineWidth: 1.5) } }
                        .frame(width: 5, height: i == 4 ? 30 : 22)
                        // Green runs along the rule once everyone is there.
                        .animation(.snap.delay(all ? Double(i) * 0.04 : 0), value: all)
                }
            }
            HStack(spacing: 7) {
                StateDisc(outcome: outcome, size: 22, glyph: .pitch)
                Text(outcome.headline).font(.headline).foregroundStyle(.white)
                    .contentTransition(.opacity)
            }
            .padding(.leading, 8)
            .padding(.trailing, 14)
            .padding(.vertical, 8)
            .background(Color.pitch, in: .capsule)
        }
        .animation(.snap, value: count)
        .frame(width: size.width, height: size.height)
    }
}

/// The counted faces go, one after another, and a lock is all that is left.
private struct ErasePicture: View {
    let t: Double
    let size: CGSize
    private static let loop = 7.2

    var body: some View {
        let tau = t.truncatingRemainder(dividingBy: Self.loop)
        let gap: CGFloat = 8
        let tile = min((size.width - 48 - gap * 3) / 4, (size.height * 0.7 - gap) / 2)
        let locked = tau > 3.3 && tau < 6.7
        ZStack {
            VStack(spacing: gap) {
                ForEach(0..<2, id: \.self) { row in
                    HStack(spacing: gap) {
                        ForEach(0..<4, id: \.self) { column in
                            let i = row * 4 + column
                            let gone = tau > 1.2 + Double(i) * 0.22 && tau < 6.7
                            Color.white.opacity(0.14)
                                .frame(width: tile, height: tile)
                                .overlay {
                                    Portrait(who: Crowd.people[(i * 3) % Crowd.people.count])
                                        .opacity(gone ? 0 : 1)
                                        .blur(radius: gone ? 6 : 0)
                                        .animation(.easeOut(duration: 0.35), value: gone)
                                }
                                .clipShape(.rect(cornerRadius: tile * 0.2, style: .continuous))
                        }
                    }
                }
            }
            Image(systemName: "lock.fill")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 72, height: 72)
                .background(Color.pitch, in: .circle)
                .scaleEffect(locked ? 1 : 0.5)
                .opacity(locked ? 1 : 0)
                .animation(.travel, value: locked)
        }
        .frame(width: size.width, height: size.height)
    }
}

// MARK: The people

/// Eight people in greys: in this app colour only ever means a state. Two of them look alike.
private enum Crowd {
    static let earlier = 1
    static let twin = 6
    static let people: [Doodle] = [
        Doodle(hair: .short, skin: 0.93, locks: 0.10, top: 0.20),
        Doodle(hair: .long, skin: 0.87, locks: 0.14, top: 0.90),
        Doodle(hair: .curly, skin: 0.36, locks: 0.07, top: 0.66),
        Doodle(hair: .beard, skin: 0.92, locks: 0.74, top: 0.14, glasses: true),
        Doodle(hair: .bun, skin: 0.78, locks: 0.12, top: 0.28),
        Doodle(hair: .side, skin: 0.94, locks: 0.76, top: 0.22),
        Doodle(hair: .long, skin: 0.87, locks: 0.14, top: 0.90),
        Doodle(hair: .bob, skin: 0.52, locks: 0.07, top: 0.16),
    ]
}

private struct Doodle {
    enum Hair { case short, long, curly, beard, bun, side, bob }
    let hair: Hair
    /// Greys, 0 black to 1 white.
    let skin: Double
    let locks: Double
    let top: Double
    var glasses = false
}

/// Head and shoulders. The head is placed by the width; in a taller frame the body runs on down to the bottom.
private struct Bust: View {
    let who: Doodle
    /// Centre and radius of the head, in parts of the square's side.
    static let head = CGPoint(x: 0.5, y: 0.36)
    static let radius: CGFloat = 0.19

    var body: some View {
        Canvas { g, size in
            let b = size.width, r = b * Self.radius
            let c = CGPoint(x: b * Self.head.x, y: b * Self.head.y)
            let skin = GraphicsContext.Shading.color(white: who.skin)
            let hair = GraphicsContext.Shading.color(white: who.locks)
            let ink = GraphicsContext.Shading.color(white: who.skin > 0.6 ? 0.08 : 0.96)
            func disc(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) -> Path {
                Path(ellipseIn: CGRect(x: c.x + x * r - radius * r, y: c.y + y * r - radius * r, width: radius * r * 2, height: radius * r * 2))
            }
            /// The part of the head between two angles, closed with a straight line: a fringe, or a beard.
            func cap(_ from: Double, _ to: Double) -> Path {
                var p = Path()
                p.addArc(center: c, radius: r * 1.04, startAngle: .degrees(from), endAngle: .degrees(to), clockwise: false)
                p.closeSubpath()
                return p
            }

            // Hair that falls behind the head.
            switch who.hair {
            case .long:
                g.fill(Path(roundedRect: CGRect(x: c.x - r * 1.2, y: c.y - r * 1.02, width: r * 2.4, height: r * 2.95), cornerRadius: r * 0.95), with: hair)
            case .bob:
                g.fill(Path(roundedRect: CGRect(x: c.x - r * 1.22, y: c.y - r * 1.05, width: r * 2.44, height: r * 2.25), cornerRadius: r * 0.8), with: hair)
            case .curly:
                g.fill(disc(0, -0.28, 1.38), with: hair)
            case .bun:
                g.fill(disc(0, -1.18, 0.44), with: hair)
            default: break
            }
            // Shoulders and neck.
            g.fill(Path(roundedRect: CGRect(x: b * 0.1, y: c.y + r * 1.3, width: b * 0.8, height: size.height), cornerRadius: b * 0.27),
                   with: .color(white: who.top))
            g.fill(Path(CGRect(x: c.x - r * 0.4, y: c.y + r * 0.5, width: r * 0.8, height: r * 1.0)), with: .color(white: who.skin * 0.88))
            g.fill(disc(0, 0, 1), with: skin)
            // Hair on the head.
            switch who.hair {
            case .short, .bun, .curly: g.fill(cap(207, 333), with: hair)
            case .long, .bob: g.fill(cap(200, 340), with: hair)
            case .side: g.fill(cap(222, 356), with: hair)
            case .beard:
                g.fill(cap(212, 328), with: hair)
                g.fill(cap(22, 158), with: hair)
            }
            // The face.
            for x in [-0.38, 0.38] { g.fill(disc(x, 0.1, 0.09), with: ink) }
            if who.glasses {
                for x in [-0.38, 0.38] { g.stroke(disc(x, 0.1, 0.27), with: ink, lineWidth: r * 0.07) }
                g.stroke(Path { $0.move(to: CGPoint(x: c.x - r * 0.11, y: c.y + r * 0.1)); $0.addLine(to: CGPoint(x: c.x + r * 0.11, y: c.y + r * 0.1)) },
                         with: ink, lineWidth: r * 0.07)
            }
            if who.hair != .beard {
                var smile = Path()
                smile.addArc(center: CGPoint(x: c.x, y: c.y + r * 0.26), radius: r * 0.34, startAngle: .degrees(28), endAngle: .degrees(152), clockwise: false)
                g.stroke(smile, with: ink, style: StrokeStyle(lineWidth: r * 0.09, lineCap: .round))
            }
        }
        .accessibilityHidden(true)
    }
}

private extension GraphicsContext.Shading {
    static func color(white: Double) -> Self { .color(Color(white: white)) }
}

/// A face cut out of the picture, the way the app keeps one for each person it counted.
private struct Portrait: View {
    let who: Doodle

    var body: some View {
        Color(white: 0.5)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                GeometryReader { g in
                    let side = g.size.width * 1.5
                    Bust(who: who)
                        .frame(width: side, height: side)
                        .position(x: g.size.width / 2, y: g.size.height / 2 + side * (0.5 - Bust.head.y) + g.size.height * 0.04)
                }
            }
            .clipped()
    }
}
