import CameraKit
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// The app's whole interface. Shared by the iPhone/iPad app and the Mac app.
public struct CameraRemoteRootView: View {
    @State private var model = SessionModel()
    @State private var usbBrowser = USBCameraBrowser()
    @State private var bluetooth = CanonBluetoothLink()

    public init() {}

    public var body: some View {
        Group {
            switch model.phase {
            case .connected:
                SessionView(model: model)
            case .disconnected, .connecting:
                ConnectView(model: model, usbBrowser: usbBrowser, bluetooth: bluetooth)
            }
        }
        .alert(
            "Camera",
            isPresented: Binding(
                get: { model.errorMessage != nil },
                set: { if !$0 { model.errorMessage = nil } }
            ),
            actions: { Button("OK", role: .cancel) {} },
            message: { Text(model.errorMessage ?? "") }
        )
        #if os(iOS)
        .onChange(of: model.phase) { _, phase in
            // Keep the screen awake while a camera is connected.
            UIApplication.shared.isIdleTimerDisabled = phase == .connected
        }
        #endif
    }
}
