import CameraKit
import SwiftUI

struct ConnectView: View {
    @Bindable var model: SessionModel
    var usbBrowser: USBCameraBrowser
    var bluetooth: CanonBluetoothLink

    @AppStorage("ccapiHost") private var host = "192.168.1.2"
    @AppStorage("ccapiPort") private var port = CCAPI.defaultPort
    @AppStorage("recentHosts") private var recentHostsStorage = ""

    private var recentHosts: [String] {
        recentHostsStorage.split(separator: ",").map(String.init).filter { $0 != host }
    }

    private var connectingName: String? {
        if case let .connecting(name) = model.phase { return name }
        return nil
    }

    var body: some View {
        NavigationStack {
            Form {
                if let connectingName {
                    Section {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text("Connecting to \(connectingName)…")
                        }
                    }
                }
                wifiSection
                usbSection
                bluetoothSection
                Section {
                    Text("Camera Remote \(AppVersion.label)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .disabled(connectingName != nil)
            .navigationTitle("Camera Remote")
        }
        .onAppear { usbBrowser.start() }
        .onDisappear {
            // Keep the USB browser running: stopping it tells ImageCaptureCore to drop its
            // devices, which disconnects a camera we just connected to.
            bluetooth.stopScan()
        }
    }

    // MARK: Wi-Fi

    private var wifiSection: some View {
        Section {
            TextField("Camera IP address", text: $host)
                .autocorrectionDisabled()
                #if os(iOS)
                .keyboardType(.numbersAndPunctuation)
                .textInputAutocapitalization(.never)
                #endif
            TextField("Port", value: $port, format: .number.grouping(.never))
            Button {
                connectWiFi(host)
            } label: {
                Label("Connect over Wi-Fi", systemImage: "wifi")
            }
            .disabled(host.trimmingCharacters(in: .whitespaces).isEmpty)
            ForEach(recentHosts, id: \.self) { recent in
                Button {
                    host = recent
                    connectWiFi(recent)
                } label: {
                    Label(recent, systemImage: "clock.arrow.circlepath")
                }
            }
        } header: {
            Text("Wi-Fi")
        } footer: {
            Text(
                "Full control: live view, settings, shutter and picture transfer. On the camera, turn on Wi-Fi and " +
                "connect it to the same network as this device (or to this device's hotspot), then enter the IP " +
                "address shown in the camera's network settings. Canon's Camera Control API (CCAPI) must be " +
                "activated once with Canon's free activation tool."
            )
        }
    }

    private func connectWiFi(_ address: String) {
        let trimmed = address.trimmingCharacters(in: .whitespaces)
        var recents = recentHostsStorage.split(separator: ",").map(String.init).filter { $0 != trimmed }
        recents.insert(trimmed, at: 0)
        recentHostsStorage = recents.prefix(5).joined(separator: ",")
        Task { await model.connect(to: CCAPICamera(host: trimmed, port: port)) }
    }

    // MARK: USB

    private var usbSection: some View {
        Section {
            if usbBrowser.accessDenied {
                Text("Camera access is turned off for this app. Turn it on in Settings.")
                    .foregroundStyle(.secondary)
            } else if usbBrowser.cameras.isEmpty {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Looking for cameras on USB…")
                        .foregroundStyle(.secondary)
                }
            }
            ForEach(usbBrowser.cameras) { candidate in
                Button {
                    guard let camera = usbBrowser.makeCamera(for: candidate) else { return }
                    Task { await model.connect(to: camera) }
                } label: {
                    Label(candidate.name, systemImage: "cable.connector")
                }
            }
        } header: {
            Text("USB cable")
        } footer: {
            Text(
                "Full control over a USB cable, the most reliable link for tethered studio work. " +
                "On iPhone and iPad use a USB-C cable or Apple's Lightning to USB camera adapter. " +
                "Quit other photo apps that might grab the camera (Image Capture, Photos, EOS Utility)."
            )
        }
    }

    // MARK: Bluetooth

    private var bluetoothSection: some View {
        Section {
            Button {
                bluetooth.isScanning ? bluetooth.stopScan() : bluetooth.startScan()
            } label: {
                Label(
                    bluetooth.isScanning ? "Stop searching" : "Search for cameras",
                    systemImage: "dot.radiowaves.left.and.right"
                )
            }
            if let status = bluetooth.statusMessage {
                Text(status).foregroundStyle(.secondary)
            }
            ForEach(bluetooth.candidates) { candidate in
                Button {
                    let camera = bluetooth.makeCamera(for: candidate, remoteName: "Camera Remote")
                    Task { await model.connect(to: camera) }
                } label: {
                    LabeledContent {
                        Text(candidate.isPaired ? "Connect" : "Pair")
                    } label: {
                        Label(candidate.name, systemImage: "camera")
                    }
                }
            }
        } header: {
            Text("Bluetooth remote")
        } footer: {
            Text(
                "Shutter, autofocus and movie start/stop with very low power use, like Canon's BR-E1 remote. " +
                "To pair, open the camera menu: Wireless settings > Bluetooth > Pairing > Remote, then tap the camera here."
            )
        }
    }
}

/// Shown on the connect screen so it's easy to tell which build is installed.
enum AppVersion {
    static let label = "build 6 (live view while shooting, dials)"
}
