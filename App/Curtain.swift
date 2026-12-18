import SwiftUI

/// The shutter between Start and the scan screen: a circle that grows out of the Start disc and closes back into it.
///
/// Core Animation moves it, outside the app's own drawing. Building the scan screen takes several display refreshes,
/// and a circle the app drew frame by frame stood still for them. Nothing is masked while a scan runs either.
@MainActor
final class Curtain {
    let view = UIView()
    private static let length = 0.6
    private static let steps = 72
    private static let times = (0...steps).map { Double($0) / Double(steps) * length }
    /// Told apart, so the end of one move does not clear away the next.
    private var move = 0

    init() { view.isUserInteractionEnabled = false }

    /// `Animation.travel`, a spring of 0.55 s with 0.18 bounce, as numbers: 0 at rest, 1 where it settles.
    static func spring(_ t: Double) -> Double {
        let w = 2 * Double.pi / 0.55, z = 1 - 0.18, wd = w * (1 - z * z).squareRoot()
        return 1 - exp(-z * w * t) * (cos(wd * t) + z * w / wd * sin(wd * t))
    }

    /// A black circle grows from `centre` until it covers the screen. Returns how many seconds that takes.
    func open(from centre: CGPoint) -> Double {
        clear()
        let centre = view.convert(centre, from: nil), far = reach(from: centre), full = far * 1.3 + 4
        let open = Self.times.map { max(Self.spring($0), 0) }
        let fill = disc(at: centre, radius: full)
        fill.backgroundColor = UIColor.black.cgColor
        view.layer.addSublayer(fill)
        // The spring is through the far corner while it is still quick. Black fades in over the disc it leaves.
        run(fill, "transform.scale", open.map { max($0, 0.001) })
        run(fill, "opacity", open.map { Self.unit(($0 * full - 56) / 110) })
        addRing(at: centre, full: full, open: open)
        return Self.times[open.firstIndex { $0 * full >= far } ?? Self.steps]
    }

    /// The scan screen is in place under the black. The black lifts off it.
    func lift() {
        let this = move
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated { if self?.move == this { self?.clear() } }
        }
        for layer in view.layer.sublayers ?? [] {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = layer.presentation()?.opacity ?? layer.opacity
            fade.toValue = 0
            fade.duration = 0.2
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.opacity = 0
            layer.add(fade, forKey: "opacity")
        }
        CATransaction.commit()
    }

    /// What is on screen now closes into `centre` as a picture, so the screen itself can go at once.
    func close(into centre: CGPoint) {
        clear()
        guard let shot = view.window?.snapshotView(afterScreenUpdates: false) else { return }
        let this = move
        let centre = view.convert(centre, from: nil), full = reach(from: centre) * 1.3 + 4
        let open = Self.times.map { max(1 - Self.spring($0), 0) }
        shot.frame = view.bounds
        view.addSubview(shot)
        let hole = disc(at: centre, radius: full)
        hole.backgroundColor = UIColor.black.cgColor
        shot.layer.mask = hole
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated { if self?.move == this { self?.clear() } }
        }
        run(hole, "transform.scale", open.map { max($0, 0.001) })
        // The picture fades inside the last of the circle: what it closes onto is the Start disc with its word.
        run(shot.layer, "opacity", open.map { Self.unit(($0 * full - 56) / 110) })
        addRing(at: centre, full: full, open: open)
        CATransaction.commit()
    }

    /// The ring leads the edge, so the circle reads on a dark Start screen too. Down at the size of the disc it is
    /// the disc's own ring.
    private func addRing(at centre: CGPoint, full: CGFloat, open: [Double]) {
        let size = full + 10
        let ring = disc(at: centre, radius: size)
        ring.borderColor = UIColor(Color.ink).resolvedColor(with: view.traitCollection).cgColor
        view.layer.addSublayer(ring)
        let radius = open.map { $0 * full + 10 * Self.unit($0 * 6) }
        let scale = radius.map { max($0 / size, 0.001) }
        run(ring, "transform.scale", scale)
        // Three points wide at every size: the line is scaled with the circle, so it is drawn that much wider.
        run(ring, "borderWidth", scale.map { min(3 / $0, size) })
        run(ring, "opacity", open.map { Self.unit(($0 * full - 44) / 12) })
    }

    private func disc(at centre: CGPoint, radius: CGFloat) -> CALayer {
        let layer = CALayer()
        layer.bounds = CGRect(x: 0, y: 0, width: radius * 2, height: radius * 2)
        layer.position = centre
        layer.cornerRadius = radius
        return layer
    }

    private func run(_ layer: CALayer, _ key: String, _ values: [Double]) {
        let animation = CAKeyframeAnimation(keyPath: key)
        animation.values = values
        animation.duration = Self.length
        animation.calculationMode = .linear
        layer.setValue(values.last, forKeyPath: key)
        layer.add(animation, forKey: key)
    }

    /// To the furthest corner of the screen.
    private func reach(from c: CGPoint) -> CGFloat {
        let b = view.bounds
        return [CGPoint(x: b.minX, y: b.minY), CGPoint(x: b.maxX, y: b.minY), CGPoint(x: b.minX, y: b.maxY), CGPoint(x: b.maxX, y: b.maxY)]
            .map { hypot($0.x - c.x, $0.y - c.y) }.max() ?? 0
    }

    private func clear() {
        move += 1
        view.subviews.forEach { $0.removeFromSuperview() }
        view.layer.sublayers?.forEach { $0.removeFromSuperlayer() }
    }

    private static func unit(_ x: Double) -> Double { min(max(x, 0), 1) }
}

struct CurtainView: UIViewRepresentable {
    let curtain: Curtain
    func makeUIView(context: Context) -> UIView { curtain.view }
    func updateUIView(_ view: UIView, context: Context) {}
}
