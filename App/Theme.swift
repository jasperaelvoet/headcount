import SwiftUI

// Ink on paper. There is no brand colour: colour only ever means a state.
extension Color {
    static let paper = Color(0xF4F3EF, dark: 0x000000)
    static let surface = Color(0xFFFFFF, dark: 0x1C1C1E)
    static let ink = Color(0x0C0C0D, dark: 0xFFFFFF)
    static let ink2 = Color(0x0C0C0D, 0.60, dark: 0xEBEBF5, 0.64)
    static let ink3 = Color(0x0C0C0D, 0.24, dark: 0xEBEBF5, 0.28)
    static let hair = Color(0x0C0C0D, 0.10, dark: 0xFFFFFF, 0.15)
    /// Empty tiles and quiet wells.
    static let wash = Color(0x0C0C0D, 0.06, dark: 0xFFFFFF, 0.11)
    static let here = Color(0x0A7D48, dark: 0x3BD671)
    /// Unsure, too many, recheck. The text shade is darker than the fill so it stays readable on paper.
    static let unsure = Color(0xB25B00, dark: 0xFFB326)
    static let unsureFill = Color(0xE08A00, dark: 0xFFB326)
    static let missing = Color(0xCF271D, dark: 0xFF5247)

    /// Over live video the colours never follow the system appearance.
    static let camCounted = Color(0x46E083, dark: 0x46E083)
    static let camUnsure = Color(0xFFB326, dark: 0xFFB326)
    /// The solid chip and bars that must read over any picture.
    static let pitch = Color(0x0C0C0D, dark: 0x0C0C0D)

    init(_ light: UInt32, _ lightAlpha: CGFloat = 1, dark: UInt32, _ darkAlpha: CGFloat = 1) {
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(dark, darkAlpha) : UIColor(light, lightAlpha) })
    }
}

private extension UIColor {
    convenience init(_ hex: UInt32, _ alpha: CGFloat) {
        self.init(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}

// Exactly two springs, everywhere.
extension Animation {
    /// Anything that moves across the screen.
    static let travel = Animation.spring(duration: 0.55, bounce: 0.18)
    /// Digits, ticks and small state changes.
    static let snap = Animation.snappy(duration: 0.25)
}

/// The condensed numerals: tall enough to be read from arm's length and still fit three digits.
enum Numeral {
    private static let face = UIFont.systemFont(ofSize: 100, weight: .semibold, width: .condensed)
    /// Height of a digit per point of font size. Frames are cut to it, so layouts measure ink and not line spacing.
    static let cap = face.capHeight / 100
    /// Width of one tabular digit per point of font size.
    static let advance: CGFloat = "0123456789".map { (String($0) as NSString).size(withAttributes: [.font: face]).width }.max()! / 100

    static func font(_ size: CGFloat) -> Font {
        .system(size: size, weight: .semibold).width(.condensed).monospacedDigit()
    }

    /// Largest size at which `digits` digits fit `width`.
    static func size(fitting width: CGFloat, digits: Int, max: CGFloat) -> CGFloat {
        min(max, width / (CGFloat(Swift.max(digits, 1)) * advance))
    }
}

extension View {
    /// A number in the condensed face, in a frame exactly as tall as its digits.
    func numeral(_ size: CGFloat) -> some View {
        font(Numeral.font(size)).frame(height: Numeral.cap * size)
    }
}

enum Metrics {
    static let margin: CGFloat = 24
    /// The shutter sits here on Start and on Scan, so the opening circle leaves it in place.
    static let shutterLift: CGFloat = 96
    /// Above this width the layouts go side by side (an unfolded iPhone Duo).
    static let wide: CGFloat = 600
}

/// iOS saves a picture of the app when it goes to the background. Cover it first, so no face ever reaches the disk.
///
/// Only then: pulling down Control Center or lifting the app into the switcher leaves the screen as it is. Those
/// show the live app and save nothing.
private struct FaceShield: ViewModifier {
    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in FaceCover.put() }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in FaceCover.lift() }
            .onDisappear { FaceCover.lift() }
    }
}

/// Put straight onto the window, in the same moment the app is told it is leaving: iOS takes its picture right after.
@MainActor
private enum FaceCover {
    private static var view: UIView?

    static func put() {
        let windows = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }
        guard view == nil, let window = windows.first else { return }
        let cover = UIView(frame: window.bounds)
        cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        cover.backgroundColor = UIColor(Color.paper)
        // Says why, so it does not look like a screen that broke.
        let mark = UIImageView(image: UIImage(systemName: "eye.slash", withConfiguration: UIImage.SymbolConfiguration(pointSize: 28, weight: .medium)))
        let words = UILabel()
        words.text = String(localized: "Faces hidden")
        words.font = .preferredFont(forTextStyle: .headline)
        let stack = UIStackView(arrangedSubviews: [mark, words])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        for part in [mark, words] as [UIView] { part.tintColor = UIColor(Color.ink2) }
        words.textColor = UIColor(Color.ink2)
        cover.addSubview(stack)
        NSLayoutConstraint.activate([stack.centerXAnchor.constraint(equalTo: cover.centerXAnchor),
                                     stack.centerYAnchor.constraint(equalTo: cover.centerYAnchor)])
        window.addSubview(cover)
        cover.layoutIfNeeded()
        // On screen before this returns, whatever else the app is in the middle of.
        CATransaction.flush()
        view = cover
    }

    static func lift() {
        guard let cover = view else { return }
        view = nil
        UIView.animate(withDuration: 0.15) { cover.alpha = 0 } completion: { _ in cover.removeFromSuperview() }
    }
}

extension View {
    func hidesFacesWhenInactive() -> some View { modifier(FaceShield()) }
}

/// What the count means right now. One answer drives every screen, so they can never disagree.
enum Outcome: Equatable {
    case unsure(Int), over(Int), matched(Int), short(Int)
    /// The total fits, but faces were added after someone was counted by hand. They may be the same person.
    case recheck(Int)

    var isMatched: Bool { if case .matched = self { true } else { false } }
    var isShort: Bool { if case .short = self { true } else { false } }

    var symbol: String {
        switch self {
        case .unsure: "questionmark.circle.fill"
        case .over: "plus.circle.fill"
        case .matched: "checkmark.circle.fill"
        case .short: "exclamationmark.circle.fill"
        case .recheck: "hand.raised.circle.fill"
        }
    }

    var color: Color {
        switch self {
        case .unsure, .over, .recheck: .unsureFill
        case .matched: .here
        case .short: .missing
        }
    }

    /// While scanning, people not seen yet are "to go". Once the teacher stops, they are missing.
    func title(scanning: Bool) -> String {
        switch self {
        case .unsure(let n): "\(n) unsure"
        case .over(let n): "\(n) too many"
        case .matched(let n): "All \(n) counted"
        case .recheck(let n): "Recheck \(n) by hand"
        case .short(let n): scanning ? "\(n) to go" : "\(n) missing"
        }
    }

    /// The few words that fit the chip over the camera. Nothing while simply counting.
    var chip: String? {
        switch self {
        case .unsure(let n): "\(n) unsure"
        case .over(let n): "\(n) too many"
        case .matched: "Everyone"
        case .recheck(let n): "Recheck \(n)"
        case .short: nil
        }
    }

    var headline: String {
        switch self {
        case .matched: "Everyone is here"
        case .recheck(let n): n == 1 ? "Check the one you added" : "Check the \(n) you added"
        default: title(scanning: false)
        }
    }

    var help: String {
        switch self {
        case .matched: "Finish to erase every face."
        case .short: "Scan again, or add them by hand."
        case .over: "Remove a face that was counted twice."
        case .recheck: "Make sure they are not in the faces too."
        case .unsure: "The camera wasn't sure. You decide."
        }
    }
}
