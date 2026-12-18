import SwiftUI

/// Start, and on top of it the scan screen, which opens out of the shutter and closes back into it.
struct RootView: View {
    /// Nothing is ever written to disk. Closing the scan screen erases the model's faces from memory.
    @State private var scan: ScanModel?
    /// Centre of the Start button, wherever it is right now.
    @State private var disc = CGPoint.zero
    /// Where the scan screen opens from and closes into. It holds still while the screen opens: the button it came
    /// out of may be riding the number pad down at that moment.
    @State private var iris = CGPoint.zero
    @State private var opening = false
    @State private var curtain = Curtain()
    /// The scan screen is being built under Start, unseen, while the circle is still on its way.
    @State private var unseen = false
    /// False until the first run has seen how a count goes.
    @AppStorage("introSeen") private var introSeen = false
    @State private var intro = RootView.firstRun
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        ZStack {
            StartView(disc: $disc, opening: opening, start: open, help: { withAnimation(.easeOut(duration: 0.25)) { intro = true } })
                .accessibilityHidden(scan != nil || intro)
                .onChange(of: disc) { if !opening { iris = disc } }
                #if DEBUG
                // Development only: `-demoStart YES` opens the scan without a tap, for measurements on a phone nobody is holding.
                .task {
                    FrameMeter.shared.start()
                    guard UserDefaults.standard.bool(forKey: "demoStart"), scan == nil else { return }
                    try? await Task.sleep(for: .seconds(1.5))
                    let stored = UserDefaults.standard.integer(forKey: "expected")
                    FrameMeter.event("open")
                    open(stored > 0 ? stored : 24)
                }
                #endif
            if let scan {
                ScanFlow(scan: scan, seen: !unseen) {
                    Pace.hold()
                    // The screen fades first: it must not show an emptied count on its way out.
                    guard !still else { return withAnimation(.travel) { self.scan = nil } completion: { scan.erase() } }
                    // A picture of the screen closes into the disc. The screen itself is gone at once, and its faces with it.
                    curtain.close(into: iris)
                    self.scan = nil
                    scan.erase()
                }
                .id(scan.id)
                // The number pad belongs to Start. The scan screen is laid out as if it had left already.
                .ignoresSafeArea(.keyboard)
                .transition(still ? .opacity : .identity)
                .opacity(unseen ? 0 : 1)
                .allowsHitTesting(!unseen)
                .zIndex(1)
            }
            if intro {
                // A count to play, over Start. It is there from the first frame of the first run.
                IntroView(first: !introSeen) {
                    introSeen = true
                    withAnimation(.easeOut(duration: 0.3)) { intro = false }
                }
                .transition(.opacity)
                .zIndex(3)
            }
            CurtainView(curtain: curtain).ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true).zIndex(2)
        }
        .onAppear {
            for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
                scene.windows.forEach(Pace.follow)
            }
        }
    }

    /// Not for a scan that opens by itself, which is how the app is measured and photographed.
    private static var firstRun: Bool {
        let defaults = UserDefaults.standard
        return !defaults.bool(forKey: "introSeen") && defaults.object(forKey: "demoStart") == nil && defaults.object(forKey: "demoImage") == nil
    }

    private func open(_ expected: Int) {
        guard scan == nil, !opening else { return }
        Pace.hold()
        iris = disc
        opening = true
        guard !still else {
            withAnimation(.travel) { scan = ScanModel(expected: expected) }
            return rest(after: 0.5)
        }
        // The circle sets off first and waits for nothing: Core Animation moves it. Meanwhile the scan screen is
        // built, unseen. That takes several display refreshes, and no longer shows.
        let covered = curtain.open(from: disc)
        Task {
            try? await Task.sleep(for: .seconds(0.03))
            let model = ScanModel(expected: expected)
            model.warm()
            unseen = true
            scan = model
            try? await Task.sleep(for: .seconds(max(covered - 0.03, 0)))
            // Black all over now. The screen comes up under it, and the black lifts.
            unseen = false
            try? await Task.sleep(for: .seconds(0.05))
            curtain.lift()
            rest(after: 0.2)
        }
    }

    /// Covered by now. Start goes back to rest underneath, and the way back leads into its disc.
    private func rest(after seconds: Double) {
        Task {
            try? await Task.sleep(for: .seconds(seconds))
            opening = false
            iris = disc
        }
    }
}
