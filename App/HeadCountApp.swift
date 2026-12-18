import SwiftUI

@main
struct HeadCountApp: App {
    // The camera is looked up while the first screen shows, so opening a scan does not wait for it.
    init() { CameraSource.warm() }

    var body: some Scene {
        WindowGroup { RootView() }
    }
}
