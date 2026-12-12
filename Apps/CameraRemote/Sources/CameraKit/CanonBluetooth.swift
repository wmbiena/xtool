#if canImport(CoreBluetooth)
import Foundation
@preconcurrency import CoreBluetooth

/// Canon's Bluetooth LE remote protocol (the one the BR-E1 remote uses).
///
/// On the camera: Wireless settings > Bluetooth > Pairing > Remote. After the
/// first pairing the camera reconnects whenever it's on and Bluetooth is enabled.
public enum CanonBLE {
    public static let service = CBUUID(string: "00050000-0000-1000-0000-D8492FFFA821")
    public static let pairing = CBUUID(string: "00050002-0000-1000-0000-D8492FFFA821")
    public static let shutter = CBUUID(string: "00050003-0000-1000-0000-D8492FFFA821")

    // Shutter characteristic bits.
    static let buttonRelease: UInt8 = 0b1000_0000
    static let buttonFocus: UInt8 = 0b0100_0000
    static let modeImmediate: UInt8 = 0b0000_1100
    static let modeMovie: UInt8 = 0b0000_1000

    /// Pairing payload: 0x03 followed by the name the camera will show for this remote.
    public static func pairingPayload(name: String) -> Data {
        Data([0x03]) + Data(name.utf8.prefix(20))
    }

    static let pairedDefaultsKey = "CanonBLEPairedPeripherals"

    /// Canon cameras advertise either the remote service or a name such as "EOS R6".
    public static func isCanonCamera(name: String?, services: [CBUUID]) -> Bool {
        if services.contains(service) { return true }
        guard let name = name?.lowercased() else { return false }
        return name.hasPrefix("eos") || name.contains("canon")
    }
}

/// Scans for, pairs with and talks to Canon cameras over Bluetooth LE.
@MainActor
@Observable
public final class CanonBluetoothLink {
    public struct Candidate: Identifiable, Sendable, Hashable {
        public let id: UUID
        public let name: String
        public let isPaired: Bool
    }

    public private(set) var candidates: [Candidate] = []
    public private(set) var isScanning = false
    public private(set) var statusMessage: String?

    @ObservationIgnored private var central: CBCentralManager?
    @ObservationIgnored private let proxy = BluetoothDelegateProxy()
    @ObservationIgnored private var peripherals: [UUID: CBPeripheral] = [:]
    @ObservationIgnored private var wantsScan = false
    @ObservationIgnored private var connectContinuations: [UUID: CheckedContinuation<Void, Error>] = [:]
    @ObservationIgnored var characteristics: [UUID: (pairing: CBCharacteristic?, shutter: CBCharacteristic?)] = [:]
    @ObservationIgnored var onDisconnect: [UUID: @MainActor (String?) -> Void] = [:]

    public init() {
        proxy.owner = self
    }

    private var pairedIDs: Set<UUID> {
        get {
            let strings = UserDefaults.standard.stringArray(forKey: CanonBLE.pairedDefaultsKey) ?? []
            return Set(strings.compactMap(UUID.init(uuidString:)))
        }
        set {
            UserDefaults.standard.set(newValue.map(\.uuidString), forKey: CanonBLE.pairedDefaultsKey)
        }
    }

    private func ensureCentral() -> CBCentralManager {
        if let central { return central }
        let central = CBCentralManager(delegate: proxy, queue: .main)
        self.central = central
        return central
    }

    public func startScan() {
        wantsScan = true
        isScanning = true
        let central = ensureCentral()
        if central.state == .poweredOn {
            beginScan(central)
        }
    }

    public func stopScan() {
        wantsScan = false
        isScanning = false
        central?.stopScan()
    }

    private func beginScan(_ central: CBCentralManager) {
        // Previously paired cameras first, so they show up even when not advertising pairing.
        for peripheral in central.retrievePeripherals(withIdentifiers: Array(pairedIDs)) {
            remember(peripheral)
        }
        // Not every EOS body lists the remote service in its advertisement, so scan
        // everything and keep what looks like a Canon camera (see `isCanonCamera`).
        central.scanForPeripherals(withServices: nil)
    }

    private func remember(_ peripheral: CBPeripheral, advertisedName: String? = nil) {
        peripherals[peripheral.identifier] = peripheral
        let name = advertisedName ?? peripheral.name ?? "Canon camera"
        let candidate = Candidate(id: peripheral.identifier, name: name, isPaired: pairedIDs.contains(peripheral.identifier))
        if let index = candidates.firstIndex(where: { $0.id == candidate.id }) {
            candidates[index] = candidate
        } else {
            candidates.append(candidate)
        }
    }

    public func makeCamera(for candidate: Candidate, remoteName: String) -> CanonBluetoothCamera {
        CanonBluetoothCamera(link: self, id: candidate.id, name: candidate.name, pair: !candidate.isPaired, remoteName: remoteName)
    }

    // MARK: Connection (used by CanonBluetoothCamera)

    func connect(_ id: UUID) async throws {
        let central = ensureCentral()
        guard central.state == .poweredOn else {
            throw CameraError("Bluetooth is off or not allowed for this app.")
        }
        guard let peripheral = peripherals[id] ?? central.retrievePeripherals(withIdentifiers: [id]).first else {
            throw CameraError("The camera isn't nearby. Turn it on and open its Bluetooth remote pairing screen.")
        }
        peripherals[id] = peripheral
        peripheral.delegate = proxy
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connectContinuations[id] = continuation
            central.connect(peripheral)
        }
    }

    func disconnect(_ id: UUID) {
        if let peripheral = peripherals[id] {
            central?.cancelPeripheralConnection(peripheral)
        }
        onDisconnect[id] = nil
    }

    func markPaired(_ id: UUID) {
        pairedIDs.insert(id)
        if let peripheral = peripherals[id] { remember(peripheral) }
    }

    func write(_ data: Data, to characteristic: CBCharacteristic, of id: UUID) {
        guard let peripheral = peripherals[id] else { return }
        let type: CBCharacteristicWriteType = characteristic.properties.contains(.write) ? .withResponse : .withoutResponse
        peripheral.writeValue(data, for: characteristic, type: type)
    }

    // MARK: Delegate callbacks

    fileprivate func stateChanged(_ state: CBManagerState) {
        switch state {
        case .poweredOn:
            statusMessage = nil
            if wantsScan, let central { beginScan(central) }
        case .unauthorized:
            statusMessage = "Bluetooth access is turned off for this app in Settings."
        case .poweredOff:
            statusMessage = "Bluetooth is turned off."
        case .unsupported:
            statusMessage = "This device doesn't support Bluetooth LE."
        default:
            break
        }
    }

    fileprivate func discovered(_ peripheral: CBPeripheral, name: String?) {
        remember(peripheral, advertisedName: name)
    }

    fileprivate func connected(_ peripheral: CBPeripheral) {
        peripheral.discoverServices([CanonBLE.service])
    }

    fileprivate func failed(_ id: UUID, message: String) {
        connectContinuations.removeValue(forKey: id)?.resume(throwing: CameraError(message))
    }

    fileprivate func disconnected(_ id: UUID, message: String?) {
        failed(id, message: message ?? "The camera disconnected.")
        characteristics[id] = nil
        onDisconnect.removeValue(forKey: id)?(message)
    }

    fileprivate func discoveredServices(_ peripheral: CBPeripheral) {
        guard let service = peripheral.services?.first(where: { $0.uuid == CanonBLE.service }) else {
            failed(peripheral.identifier, message: "This camera doesn't offer the Canon remote service.")
            return
        }
        peripheral.discoverCharacteristics([CanonBLE.pairing, CanonBLE.shutter], for: service)
    }

    fileprivate func discoveredCharacteristics(_ peripheral: CBPeripheral, service: CBService) {
        let list = service.characteristics ?? []
        characteristics[peripheral.identifier] = (
            pairing: list.first { $0.uuid == CanonBLE.pairing },
            shutter: list.first { $0.uuid == CanonBLE.shutter }
        )
        connectContinuations.removeValue(forKey: peripheral.identifier)?.resume()
    }
}

/// A camera driven over Bluetooth: shutter, autofocus and movie start/stop only.
@MainActor
public final class CanonBluetoothCamera: RemoteCamera {
    public let kind = ConnectionKind.bluetooth
    public let capabilities: CameraCapabilities = [.halfPress, .movie, .bulb]
    public let displayName: String
    public let events: AsyncStream<CameraEvent>

    private let continuation: AsyncStream<CameraEvent>.Continuation
    private let link: CanonBluetoothLink
    private let id: UUID
    private let needsPairing: Bool
    private let remoteName: String

    init(link: CanonBluetoothLink, id: UUID, name: String, pair: Bool, remoteName: String) {
        self.link = link
        self.id = id
        displayName = name
        needsPairing = pair
        self.remoteName = remoteName
        (events, continuation) = AsyncStream.makeStream(of: CameraEvent.self)
    }

    public func connect() async throws -> CameraInfo {
        try await link.connect(id)
        let continuation = continuation
        link.onDisconnect[id] = { message in
            continuation.yield(.disconnected(message ?? "The camera disconnected."))
            continuation.finish()
        }
        guard let chars = link.characteristics[id], chars.shutter != nil else {
            throw CameraError("The camera's remote control service isn't available.")
        }
        if needsPairing {
            guard let pairing = chars.pairing else { throw CameraError("The camera isn't in remote pairing mode.") }
            link.write(CanonBLE.pairingPayload(name: remoteName), to: pairing, of: id)
            link.markPaired(id)
        }
        return CameraInfo(manufacturer: "Canon", model: displayName)
    }

    public func disconnect() async {
        link.disconnect(id)
        continuation.finish()
    }

    private func press(_ value: UInt8) throws {
        guard let shutter = link.characteristics[id]?.shutter else {
            throw CameraError("Not connected to the camera.")
        }
        link.write(Data([value]), to: shutter, of: id)
    }

    public func takePicture(autofocus: Bool) async throws {
        let button = autofocus ? CanonBLE.buttonRelease | CanonBLE.buttonFocus : CanonBLE.buttonRelease
        try press(CanonBLE.modeImmediate | button)
        try await Task.sleep(for: .milliseconds(200))
        try press(CanonBLE.modeImmediate)
    }

    public func shutter(_ action: ShutterAction) async throws {
        switch action {
        case .halfPress: try press(CanonBLE.modeImmediate | CanonBLE.buttonFocus)
        case .fullPress: try press(CanonBLE.modeImmediate | CanonBLE.buttonRelease | CanonBLE.buttonFocus)
        case .release: try press(CanonBLE.modeImmediate)
        }
    }

    public func setMovieRecording(_ recording: Bool) async throws {
        // The remote has one movie button that toggles recording.
        try press(CanonBLE.modeMovie | CanonBLE.buttonRelease)
        try await Task.sleep(for: .milliseconds(200))
        try press(CanonBLE.modeMovie)
    }
}

/// CoreBluetooth delegate. The central runs on the main queue, so every callback is on the main actor.
private final class BluetoothDelegateProxy: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate, @unchecked Sendable {
    weak var owner: CanonBluetoothLink?

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let state = central.state
        MainActor.assumeIsolated { owner?.stateChanged(state) }
    }

    func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name
        let services = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        guard CanonBLE.isCanonCamera(name: name, services: services) else { return }
        let box = UncheckedBox(value: peripheral)
        MainActor.assumeIsolated { owner?.discovered(box.value, name: name) }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        let box = UncheckedBox(value: peripheral)
        MainActor.assumeIsolated { owner?.connected(box.value) }
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: (any Error)?) {
        let message = error?.localizedDescription ?? "Couldn't connect to the camera."
        let id = peripheral.identifier
        MainActor.assumeIsolated { owner?.failed(id, message: message) }
    }

    func centralManager(
        _ central: CBCentralManager,
        didDisconnectPeripheral peripheral: CBPeripheral,
        error: (any Error)?
    ) {
        let message = error?.localizedDescription
        let id = peripheral.identifier
        MainActor.assumeIsolated { owner?.disconnected(id, message: message) }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: (any Error)?) {
        let box = UncheckedBox(value: peripheral)
        MainActor.assumeIsolated { owner?.discoveredServices(box.value) }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: (any Error)?) {
        let box = UncheckedBox(value: (peripheral, service))
        MainActor.assumeIsolated { owner?.discoveredCharacteristics(box.value.0, service: box.value.1) }
    }
}
#endif
