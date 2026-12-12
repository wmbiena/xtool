#if canImport(ImageCaptureCore)
import Foundation
@preconcurrency import ImageCaptureCore

/// A Canon EOS camera on a USB cable, driven with Canon's PTP extensions
/// through ImageCaptureCore (works on macOS and on iPad/iPhone with a USB-C or Lightning adapter).
@MainActor
public final class CanonUSBCamera: RemoteCamera {
    public let kind = ConnectionKind.usb
    public let capabilities: CameraCapabilities = [.liveView, .properties, .imageTransfer, .halfPress, .bulb]
    public let displayName: String
    public let events: AsyncStream<CameraEvent>

    private let continuation: AsyncStream<CameraEvent>.Continuation
    private let device: ICCameraDevice
    private let delegateProxy = CameraDelegateProxy()
    private var transactionID: UInt32 = 0
    private var openContinuation: CheckedContinuation<Void, Error>?
    private var pollTask: Task<Void, Never>?
    private var currentValues: [UInt32: UInt32] = [:]
    private var availableValues: [UInt32: [UInt32]] = [:]
    private var files: [String: ICCameraFile] = [:]
    private var ptpObjects: [String: UInt32] = [:]
    private var fileData: [String: Data] = [:]
    private var fileDataOrder: [String] = []
    private var catalogComplete = false
    private var commandBusy = false
    private var commandWaiters: [CheckedContinuation<Void, Never>] = []
    private var isShooting = false

    init(device: ICCameraDevice) {
        self.device = device
        displayName = device.name ?? "Canon EOS"
        (events, continuation) = AsyncStream.makeStream(of: CameraEvent.self)
        delegateProxy.owner = self
        device.delegate = delegateProxy
    }

    // MARK: Connection

    public func connect() async throws -> CameraInfo {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            openContinuation = continuation
            device.requestOpenSession()
        }
        try await send(PTP.Operation.eosSetRemoteMode, [1])
        try await send(PTP.Operation.eosSetEventMode, [1])
        // Read the initial property values, then make sure pictures are saved to the card.
        if let initial = try? await send(PTP.Operation.eosGetEvent) {
            handle(PTP.parseEOSEvents(initial))
        }
        await ensureCaptureToCard()
        pollTask = Task { [weak self] in
            await self?.pollEvents()
        }
        return CameraInfo(manufacturer: "Canon", model: displayName)
    }

    public func disconnect() async {
        pollTask?.cancel()
        pollTask = nil
        await stopLiveView()
        _ = try? await send(PTP.Operation.eosSetRemoteMode, [0])
        requestCloseSession()
        continuation.finish()
    }

    /// Fire-and-forget close (the delegate gets `didCloseSessionWithError`). Kept in a synchronous
    /// function: in async code Swift picks the `async throws` overload, `requestCloseSession(options:)`.
    private func requestCloseSession() {
        device.requestCloseSession()
    }

    /// Capture destination 4 means "send to computer", which makes the camera wait for a host
    /// that never takes the file. Like libgphoto2, choose the first allowed value that isn't 4.
    private func ensureCaptureToCard() async {
        let code = PTP.EOSProperty.captureDestination
        let allowed = availableValues[code] ?? []
        let card = allowed.first { $0 != 4 } ?? 1
        if currentValues[code] != card {
            _ = try? await setEOSProperty(code, card)
            currentValues[code] = card
        }
    }

    fileprivate func sessionOpened(error: String?) {
        guard let continuation = openContinuation else { return }
        openContinuation = nil
        if let error {
            continuation.resume(throwing: CameraError("Couldn't open the camera: \(error)"))
        } else {
            continuation.resume()
        }
    }

    fileprivate func deviceRemoved() {
        pollTask?.cancel()
        continuation.yield(.disconnected("The USB cable was disconnected."))
        continuation.finish()
    }

    // MARK: Events

    private func pollEvents() async {
        var failures = 0
        while !Task.isCancelled {
            do {
                let data = try await send(PTP.Operation.eosGetEvent)
                failures = 0
                handle(PTP.parseEOSEvents(data))
            } catch let error as PTP.ResponseError where error.code == PTP.Response.deviceBusy {
                // Try again shortly.
            } catch {
                if Task.isCancelled { return }
                failures += 1
                if failures >= 5 {
                    continuation.yield(.disconnected("Lost contact with the camera: \(error.localizedDescription)"))
                    return
                }
            }
            try? await Task.sleep(for: .milliseconds(300))
        }
    }

    private func handle(_ events: [PTP.EOSEvent]) {
        var changed = Set<UInt32>()
        for event in events {
            switch event {
            case let .propertyChanged(code, value):
                if code == PTP.EOSProperty.batteryPower {
                    continuation.yield(.battery(Self.batteryLabel(value)))
                }
                currentValues[code] = value
                changed.insert(code)
            case let .availableListChanged(code, values):
                availableValues[code] = values
                changed.insert(code)
            case let .objectAdded(handle, filename):
                let id = "ptp:\(handle)"
                guard ptpObjects[id] == nil else { continue }
                ptpObjects[id] = handle
                continuation.yield(.imageAdded(CameraImageRef(id: id, filename: filename)))
            }
        }
        for code in changed {
            guard let property = EOSValues.property(for: code) else { continue }
            continuation.yield(.property(property, state(for: property)))
        }
    }

    private func state(for property: CameraProperty) -> PropertyState {
        let code = EOSValues.code(for: property)
        let value = currentValues[code].map { EOSValues.label(for: property, value: $0) }
        var seen = Set<String>()
        let options = (availableValues[code] ?? [])
            .map { EOSValues.label(for: property, value: $0) }
            .filter { seen.insert($0).inserted }
        return PropertyState(value: value, options: options)
    }

    private static func batteryLabel(_ value: UInt32) -> String {
        switch value {
        case 0: "Empty"
        case 1: "Low"
        case 2: "Half"
        case 3: "Full"
        case 4: "High"
        default: value <= 100 ? "\(value)%" : "OK"
        }
    }

    // MARK: Shooting

    public func takePicture(autofocus: Bool) async throws {
        isShooting = true
        defer { isShooting = false }
        do {
            // libgphoto2's sequence for EOS DSLR and R bodies: half-press (returns once AF is done),
            // full press, then release in reverse order.
            let noAF: UInt32 = autofocus ? 0 : 1
            try await send(PTP.Operation.eosRemoteReleaseOn, [1, noAF])
            try await Task.sleep(for: .milliseconds(autofocus ? 300 : 50))
            do {
                try await send(PTP.Operation.eosRemoteReleaseOn, [2, noAF])
                try await Task.sleep(for: .milliseconds(250))
                try await send(PTP.Operation.eosRemoteReleaseOff, [2])
            } catch {
                _ = try? await send(PTP.Operation.eosRemoteReleaseOff, [1])
                throw error
            }
            try await send(PTP.Operation.eosRemoteReleaseOff, [1])
        } catch let error as PTP.ResponseError where error.code == PTP.Response.operationNotSupported {
            // Pre-2012 bodies only have the one-shot release.
            try await send(PTP.Operation.eosRemoteRelease)
        }
    }

    public func shutter(_ action: ShutterAction) async throws {
        switch action {
        case .halfPress:
            try await send(PTP.Operation.eosRemoteReleaseOn, [1, 0])
        case .fullPress:
            try await send(PTP.Operation.eosRemoteReleaseOn, [1, 0])
            try await send(PTP.Operation.eosRemoteReleaseOn, [2, 0])
        case .release:
            _ = try? await send(PTP.Operation.eosRemoteReleaseOff, [2])
            try await send(PTP.Operation.eosRemoteReleaseOff, [1])
        }
    }

    public func setProperty(_ property: CameraProperty, to value: String) async throws {
        guard !property.isReadOnly else { throw CameraError.unsupported }
        let code = EOSValues.code(for: property)
        guard let raw = (availableValues[code] ?? []).first(where: { EOSValues.label(for: property, value: $0) == value }) else {
            throw CameraError("The camera doesn't offer \(value) right now.")
        }
        try await setEOSProperty(code, raw)
        currentValues[code] = raw
        continuation.yield(.property(property, state(for: property)))
    }

    private func setEOSProperty(_ code: UInt32, _ value: UInt32) async throws {
        try await send(PTP.Operation.eosSetDevicePropValueEx, outData: PTP.eosPropertyValue(code, value: value))
    }

    // MARK: Live view

    public func startLiveView() async throws {
        // Bit 1 = the camera's own screen/EVF, bit 2 = the host. Use both, so the camera stays
        // usable (and can shoot with its own shutter button) while the phone shows live view.
        try await setEOSProperty(PTP.EOSProperty.evfOutputDevice, 3)
    }

    public func stopLiveView() async {
        // Hand live view back to the camera alone.
        _ = try? await setEOSProperty(PTP.EOSProperty.evfOutputDevice, 1)
    }

    public func liveViewFrame() async throws -> Data? {
        // Don't compete with the shutter for the camera's attention.
        guard !isShooting else { return nil }
        do {
            let data = try await send(PTP.Operation.eosGetViewFinderData, [0x0020_0000, 0, 0])
            return PTP.viewfinderJPEG(data)
        } catch let error as PTP.ResponseError
            where error.code == PTP.Response.eosNotReady || error.code == PTP.Response.deviceBusy {
            return nil
        }
    }

    // MARK: Images

    fileprivate func catalogDidComplete() {
        catalogComplete = true
    }

    fileprivate func added(_ items: [ICCameraItem]) {
        // Ignore what was already on the card when we connected.
        guard catalogComplete else { return }
        for case let file as ICCameraFile in items {
            let id = UUID().uuidString
            files[id] = file
            continuation.yield(.imageAdded(CameraImageRef(id: id, filename: file.name ?? "IMG")))
        }
    }

    public func fetchImage(_ image: CameraImageRef, size: ImageSize) async throws -> Data {
        if let cached = fileData[image.id] { return cached }
        if let handle = ptpObjects[image.id] {
            let data = try await send(PTP.Operation.getObject, [handle])
            remember(data, for: image.id)
            return data
        }
        guard let file = files[image.id] else { throw CameraError("That picture is no longer on the camera.") }
        let data: Data = try await withCheckedThrowingContinuation { continuation in
            // @Sendable: ImageCaptureCore calls this on a background queue, so it must not be main-actor isolated.
            file.requestReadData(atOffset: 0, length: file.fileSize) { @Sendable data, error in
                if let data {
                    continuation.resume(returning: data)
                } else {
                    continuation.resume(throwing: error ?? CameraError("Couldn't read the picture."))
                }
            }
        }
        remember(data, for: image.id)
        return data
    }

    /// Full-size files are 10-30 MB each; keep only the last few in memory.
    private func remember(_ data: Data, for id: String) {
        fileData[id] = data
        fileDataOrder.removeAll { $0 == id }
        fileDataOrder.append(id)
        while fileDataOrder.count > 6 {
            fileData[fileDataOrder.removeFirst()] = nil
        }
    }

    // MARK: PTP transport

    /// One PTP transaction at a time: live view, event polling and the shutter all share the link,
    /// and an EOS body ignores or rejects commands that overlap.
    private func acquireLink() async {
        if !commandBusy {
            commandBusy = true
            return
        }
        await withCheckedContinuation { commandWaiters.append($0) }
    }

    private func releaseLink() {
        if commandWaiters.isEmpty {
            commandBusy = false
        } else {
            commandWaiters.removeFirst().resume()
        }
    }

    @discardableResult
    private func send(_ code: UInt16, _ params: [UInt32] = [], outData: Data? = nil) async throws -> Data {
        await acquireLink()
        defer { releaseLink() }
        transactionID &+= 1
        let command = PTP.command(code: code, transactionID: transactionID, params: params)
        let (first, second): (Data, Data) = try await withCheckedThrowingContinuation { continuation in
            // @Sendable: the completion can arrive on any queue (see requestReadData above).
            device.requestSendPTPCommand(command, outData: outData) { @Sendable data, response, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: (data, response))
                }
            }
        }
        let result = PTP.splitResult(first, second)
        if let code = PTP.responseCode(result.response), code != PTP.Response.ok {
            throw PTP.ResponseError(code: code)
        }
        return result.payload
    }
}

/// ImageCaptureCore delegate callbacks, forwarded to the camera on the main actor.
private final class CameraDelegateProxy: NSObject, ICCameraDeviceDelegate, @unchecked Sendable {
    weak var owner: CanonUSBCamera?

    private func onMain(_ body: @escaping @Sendable @MainActor (CanonUSBCamera) -> Void) {
        Task { @MainActor [weak self] in
            guard let owner = self?.owner else { return }
            body(owner)
        }
    }

    func device(_ device: ICDevice, didOpenSessionWithError error: (any Error)?) {
        let message = error?.localizedDescription
        onMain { $0.sessionOpened(error: message) }
    }

    func device(_ device: ICDevice, didCloseSessionWithError error: (any Error)?) {}

    func didRemove(_ device: ICDevice) {
        onMain { $0.deviceRemoved() }
    }

    func cameraDevice(_ camera: ICCameraDevice, didAdd items: [ICCameraItem]) {
        let box = UncheckedBox(value: items)
        onMain { $0.added(box.value) }
    }

    func cameraDevice(_ camera: ICCameraDevice, didRemove items: [ICCameraItem]) {}

    func cameraDevice(
        _ camera: ICCameraDevice,
        didReceiveThumbnail thumbnail: CGImage?,
        for item: ICCameraItem,
        error: (any Error)?
    ) {}

    func cameraDevice(
        _ camera: ICCameraDevice,
        didReceiveMetadata metadata: [AnyHashable: Any]?,
        for item: ICCameraItem,
        error: (any Error)?
    ) {}

    func cameraDevice(_ camera: ICCameraDevice, didRenameItems items: [ICCameraItem]) {}

    func cameraDeviceDidChangeCapability(_ camera: ICCameraDevice) {}

    func cameraDevice(_ camera: ICCameraDevice, didReceivePTPEvent eventData: Data) {}

    func deviceDidBecomeReady(withCompleteContentCatalog device: ICCameraDevice) {
        onMain { $0.catalogDidComplete() }
    }

    func cameraDeviceDidRemoveAccessRestriction(_ device: ICDevice) {}

    func cameraDeviceDidEnableAccessRestriction(_ device: ICDevice) {}
}

/// Finds cameras on USB.
@MainActor
@Observable
public final class USBCameraBrowser {
    public struct Candidate: Identifiable, Sendable, Hashable {
        public let id: String
        public let name: String
    }

    public private(set) var cameras: [Candidate] = []
    public private(set) var isBrowsing = false
    public private(set) var accessDenied = false

    @ObservationIgnored private var devices: [String: ICCameraDevice] = [:]
    private let browser = ICDeviceBrowser()
    private let proxy = BrowserDelegateProxy()

    public init() {
        proxy.owner = self
        browser.delegate = proxy
        #if os(macOS)
        browser.browsedDeviceTypeMask = ICDeviceTypeMask(
            rawValue: ICDeviceTypeMask.camera.rawValue | ICDeviceLocationTypeMask.local.rawValue
        ) ?? .camera
        #endif
    }

    public func start() {
        guard !isBrowsing else { return }
        isBrowsing = true
        #if os(iOS)
        // iOS asks the user before an app may control a camera. @Sendable: called off the main queue.
        browser.requestControlAuthorization { @Sendable [weak self] status in
            let granted = status == .authorized
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.accessDenied = !granted
                if granted { self.browser.start() }
            }
        }
        #else
        // macOS has no control-authorization prompt (the API is iOS-only).
        browser.start()
        #endif
    }

    public func stop() {
        guard isBrowsing else { return }
        browser.stop()
        isBrowsing = false
    }

    public func makeCamera(for candidate: Candidate) -> CanonUSBCamera? {
        devices[candidate.id].map(CanonUSBCamera.init(device:))
    }

    fileprivate func add(_ device: ICDevice) {
        guard let camera = device as? ICCameraDevice else { return }
        let id = camera.uuidString ?? UUID().uuidString
        devices[id] = camera
        if !cameras.contains(where: { $0.id == id }) {
            cameras.append(Candidate(id: id, name: camera.name ?? "Camera"))
        }
    }

    fileprivate func remove(_ device: ICDevice) {
        guard let id = device.uuidString else { return }
        devices[id] = nil
        cameras.removeAll { $0.id == id }
    }
}

private final class BrowserDelegateProxy: NSObject, ICDeviceBrowserDelegate, @unchecked Sendable {
    weak var owner: USBCameraBrowser?

    func deviceBrowser(_ browser: ICDeviceBrowser, didAdd device: ICDevice, moreComing: Bool) {
        let box = UncheckedBox(value: device)
        Task { @MainActor [weak self] in self?.owner?.add(box.value) }
    }

    func deviceBrowser(_ browser: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool) {
        let box = UncheckedBox(value: device)
        Task { @MainActor [weak self] in self?.owner?.remove(box.value) }
    }
}
#endif
