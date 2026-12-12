import Foundation

/// How the app talks to the camera.
public enum ConnectionKind: String, Sendable, Codable, CaseIterable, Identifiable {
    case wifi
    case usb
    case bluetooth

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .wifi: "Wi-Fi"
        case .usb: "USB"
        case .bluetooth: "Bluetooth"
        }
    }

    public var systemImage: String {
        switch self {
        case .wifi: "wifi"
        case .usb: "cable.connector"
        case .bluetooth: "dot.radiowaves.left.and.right"
        }
    }
}

/// A camera setting that can be read and (usually) changed remotely.
public enum CameraProperty: String, Sendable, CaseIterable, Identifiable, Codable {
    case shootingMode
    case shutterSpeed
    case aperture
    case iso
    case exposureCompensation
    case whiteBalance
    case afOperation
    case driveMode
    case metering

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .shootingMode: "Mode"
        case .shutterSpeed: "Shutter"
        case .aperture: "Aperture"
        case .iso: "ISO"
        case .exposureCompensation: "Exp. Comp."
        case .whiteBalance: "White Balance"
        case .afOperation: "AF"
        case .driveMode: "Drive"
        case .metering: "Metering"
        }
    }

    /// Mode dial positions are physical and can't be changed remotely.
    public var isReadOnly: Bool { self == .shootingMode }
}

/// The current value of a property and the values the camera accepts right now.
public struct PropertyState: Sendable, Equatable {
    public var value: String?
    public var options: [String]

    public init(value: String? = nil, options: [String] = []) {
        self.value = value
        self.options = options
    }
}

public struct CameraInfo: Sendable, Equatable {
    public var manufacturer: String
    public var model: String
    public var serialNumber: String?
    public var firmware: String?

    public init(manufacturer: String, model: String, serialNumber: String? = nil, firmware: String? = nil) {
        self.manufacturer = manufacturer
        self.model = model
        self.serialNumber = serialNumber
        self.firmware = firmware
    }
}

/// What a given connection can do. Bluetooth is shutter-only; Wi-Fi and USB are full control.
public struct CameraCapabilities: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let liveView = CameraCapabilities(rawValue: 1 << 0)
    public static let properties = CameraCapabilities(rawValue: 1 << 1)
    public static let imageTransfer = CameraCapabilities(rawValue: 1 << 2)
    public static let halfPress = CameraCapabilities(rawValue: 1 << 3)
    public static let touchAF = CameraCapabilities(rawValue: 1 << 4)
    public static let movie = CameraCapabilities(rawValue: 1 << 5)
    /// Shutter can be held down for an arbitrary time (bulb exposures).
    public static let bulb = CameraCapabilities(rawValue: 1 << 6)
}

public enum ShutterAction: Sendable {
    case halfPress
    case fullPress
    case release
}

public enum ImageSize: Sendable {
    case thumbnail
    case display
    case original
}

/// A picture on the camera's card.
public struct CameraImageRef: Sendable, Hashable, Identifiable {
    /// Unique per camera: the CCAPI content URL, or the ImageCaptureCore item identifier.
    public let id: String
    public let filename: String

    public init(id: String, filename: String) {
        self.id = id
        self.filename = filename
    }

    public var isRaw: Bool {
        let ext = (filename as NSString).pathExtension.lowercased()
        return ["cr2", "cr3", "crw", "dng"].contains(ext)
    }

    public var isMovie: Bool {
        let ext = (filename as NSString).pathExtension.lowercased()
        return ["mp4", "mov"].contains(ext)
    }
}

public enum CameraEvent: Sendable {
    case property(CameraProperty, PropertyState)
    case imageAdded(CameraImageRef)
    case battery(String)
    case disconnected(String?)
}

public struct CameraError: LocalizedError, Sendable, Equatable {
    public var message: String

    public init(_ message: String) {
        self.message = message
    }

    public var errorDescription: String? { message }

    public static let unsupported = CameraError("This connection doesn't support that feature.")
}

/// Lets a non-Sendable reference cross into a `Task` when we know the receiver
/// only touches it on the main actor (ImageCaptureCore and CoreBluetooth objects).
struct UncheckedBox<Value>: @unchecked Sendable {
    let value: Value
}
