#if os(macOS)
import AppKit
import CameraRemoteUI
import SwiftUI

struct CameraRemoteMacApp: App {
    init() {
        // Lets `swift run` show a normal app with a Dock icon and menu bar.
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    var body: some Scene {
        WindowGroup("Camera Remote") {
            CameraRemoteRootView()
                .frame(minWidth: 900, minHeight: 620)
        }
        .windowToolbarStyle(.unified)
    }
}

CameraRemoteMacApp.main()
#else
print("CameraRemoteMac only runs on macOS. Use xtool to build the iPhone/iPad app.")
#endif
