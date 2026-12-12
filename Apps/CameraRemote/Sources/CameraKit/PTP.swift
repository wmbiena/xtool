import Foundation

/// Minimal PTP (ISO 15740) container handling plus Canon EOS vendor extensions.
public enum PTP {
    public enum Operation {
        public static let getDeviceInfo: UInt16 = 0x1001
        public static let getObject: UInt16 = 0x1009
        // Canon EOS vendor operations
        public static let eosSetDevicePropValueEx: UInt16 = 0x9110
        public static let eosRemoteRelease: UInt16 = 0x910F
        public static let eosSetRemoteMode: UInt16 = 0x9114
        public static let eosSetEventMode: UInt16 = 0x9115
        public static let eosGetEvent: UInt16 = 0x9116
        public static let eosRemoteReleaseOn: UInt16 = 0x9128
        public static let eosRemoteReleaseOff: UInt16 = 0x9129
        public static let eosGetViewFinderData: UInt16 = 0x9153
    }

    public enum Response {
        public static let ok: UInt16 = 0x2001
        public static let operationNotSupported: UInt16 = 0x2005
        public static let deviceBusy: UInt16 = 0x2019
        public static let eosNotReady: UInt16 = 0xA102
    }

    /// Canon EOS device property codes.
    public enum EOSProperty {
        public static let aperture: UInt32 = 0xD101
        public static let shutterSpeed: UInt32 = 0xD102
        public static let iso: UInt32 = 0xD103
        public static let exposureCompensation: UInt32 = 0xD104
        public static let autoExposureMode: UInt32 = 0xD105
        public static let driveMode: UInt32 = 0xD106
        public static let meteringMode: UInt32 = 0xD107
        public static let focusMode: UInt32 = 0xD108
        public static let whiteBalance: UInt32 = 0xD109
        public static let batteryPower: UInt32 = 0xD111
        public static let captureDestination: UInt32 = 0xD11C
        public static let evfOutputDevice: UInt32 = 0xD1B0
    }

    public enum EOSEventType {
        public static let propertyChanged: UInt32 = 0xC189
        public static let availableListChanged: UInt32 = 0xC18A
        public static let objectAddedEx: UInt32 = 0xC181
        public static let objectAddedEx64: UInt32 = 0xC1A7
    }

    public struct ResponseError: LocalizedError, Sendable, Equatable {
        public let code: UInt16
        public var errorDescription: String? {
            switch code {
            case Response.deviceBusy, Response.eosNotReady: "The camera is busy."
            case Response.operationNotSupported: "The camera doesn't support this operation over USB."
            default: String(format: "The camera reported PTP error 0x%04X.", code)
            }
        }
    }

    enum ContainerType: UInt16 {
        case command = 1
        case data = 2
        case response = 3
        case event = 4
    }

    /// Builds a PTP command container.
    public static func command(code: UInt16, transactionID: UInt32, params: [UInt32] = []) -> Data {
        var data = Data()
        data.appendLE(UInt32(12 + 4 * params.count))
        data.appendLE(ContainerType.command.rawValue)
        data.appendLE(code)
        data.appendLE(transactionID)
        for param in params {
            data.appendLE(param)
        }
        return data
    }

    static func containerType(_ data: Data) -> ContainerType? {
        let bytes = [UInt8](data)
        guard bytes.count >= 12, let raw = bytes.u16(at: 4) else { return nil }
        return ContainerType(rawValue: raw)
    }

    /// The response code from a response container.
    public static func responseCode(_ data: Data) -> UInt16? {
        let bytes = [UInt8](data)
        guard bytes.count >= 8, containerType(data) == .response else { return nil }
        return bytes.u16(at: 6)
    }

    /// ImageCaptureCore hands back (data-in, response). Be tolerant about which is which
    /// and about whether the data phase still carries its container header.
    static func splitResult(_ first: Data, _ second: Data) -> (payload: Data, response: Data) {
        var payload = first
        var response = second
        if containerType(second) != .response && containerType(first) == .response {
            payload = second
            response = first
        }
        if containerType(payload) == .data {
            let bytes = [UInt8](payload)
            if let length = bytes.u32(at: 0), Int(length) == bytes.count {
                payload = Data(bytes[12...])
            }
        }
        return (payload, response)
    }

    /// The data phase of SetDevicePropValueEx.
    public static func eosPropertyValue(_ property: UInt32, value: UInt32) -> Data {
        var data = Data()
        data.appendLE(UInt32(12))
        data.appendLE(property)
        data.appendLE(value)
        return data
    }

    public enum EOSEvent: Sendable, Equatable {
        case propertyChanged(property: UInt32, value: UInt32)
        case availableListChanged(property: UInt32, values: [UInt32])
        /// A new file on the card (a shot taken from the app or with the camera's own button).
        case objectAdded(handle: UInt32, filename: String)
    }

    /// Parses the record list returned by EOS GetEvent (0x9116).
    public static func parseEOSEvents(_ data: Data) -> [EOSEvent] {
        let bytes = [UInt8](data)
        var events: [EOSEvent] = []
        var offset = 0
        while offset + 8 <= bytes.count {
            guard let size = bytes.u32(at: offset).map(Int.init),
                  let type = bytes.u32(at: offset + 4),
                  size >= 8, offset + size <= bytes.count else { break }
            if type == 0 { break }
            switch type {
            case EOSEventType.propertyChanged where size >= 16:
                if let property = bytes.u32(at: offset + 8), let value = bytes.u32(at: offset + 12) {
                    events.append(.propertyChanged(property: property, value: value))
                }
            case EOSEventType.availableListChanged where size >= 20:
                if let property = bytes.u32(at: offset + 8), let count = bytes.u32(at: offset + 16) {
                    var values: [UInt32] = []
                    var position = offset + 20
                    for _ in 0..<Int(count) {
                        guard position + 4 <= offset + size, let value = bytes.u32(at: position) else { break }
                        values.append(value)
                        position += 4
                    }
                    events.append(.availableListChanged(property: property, values: values))
                }
            case EOSEventType.objectAddedEx, EOSEventType.objectAddedEx64:
                if let handle = bytes.u32(at: offset + 8),
                   let name = filename(in: bytes[(offset + 12)..<(offset + size)]) {
                    events.append(.objectAdded(handle: handle, filename: name))
                }
            default:
                break
            }
            offset += size
        }
        return events
    }

    /// The file name inside an ObjectAdded record. Its offset differs between EOS generations,
    /// so look for the NUL-terminated "NAME.EXT" string instead of trusting a fixed position.
    static func filename(in record: ArraySlice<UInt8>) -> String? {
        var run: [UInt8] = []
        for byte in record {
            if byte >= 0x21 && byte <= 0x7E {
                run.append(byte)
                continue
            }
            if let name = plausibleFilename(run) { return name }
            run.removeAll()
        }
        return plausibleFilename(run)
    }

    private static func plausibleFilename(_ bytes: [UInt8]) -> String? {
        guard bytes.count >= 5, let name = String(bytes: bytes, encoding: .ascii),
              let dot = name.lastIndex(of: ".") else { return nil }
        let ext = name[name.index(after: dot)...]
        guard (3...4).contains(ext.count), ext.allSatisfy(\.isLetterOrNumberASCII) else {
            return nil
        }
        return name
    }

    /// Pulls the JPEG out of EOS GetViewFinderData (0x9153).
    public static func viewfinderJPEG(_ data: Data) -> Data? {
        let bytes = [UInt8](data)
        // Records are [size u32][type u32][payload]; type 1 is the JPEG.
        var offset = 0
        while offset + 8 <= bytes.count {
            guard let size = bytes.u32(at: offset).map(Int.init), let type = bytes.u32(at: offset + 4),
                  size >= 8, offset + size <= bytes.count else { break }
            if type == 1, size > 10, bytes[offset + 8] == 0xFF, bytes[offset + 9] == 0xD8 {
                return Data(bytes[(offset + 8)..<(offset + size)])
            }
            offset += size
        }
        // Fallback: scan for JPEG start/end markers.
        guard let start = bytes.indices.dropLast().first(where: { bytes[$0] == 0xFF && bytes[$0 + 1] == 0xD8 }) else {
            return nil
        }
        var end = bytes.count
        var index = bytes.count - 2
        while index > start {
            if bytes[index] == 0xFF && bytes[index + 1] == 0xD9 {
                end = index + 2
                break
            }
            index -= 1
        }
        return Data(bytes[start..<end])
    }
}

extension Data {
    mutating func appendLE<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}

extension [UInt8] {
    func u16(at offset: Int) -> UInt16? {
        guard offset >= 0, offset + 2 <= count else { return nil }
        return UInt16(self[offset]) | UInt16(self[offset + 1]) << 8
    }

    func u32(at offset: Int) -> UInt32? {
        guard offset >= 0, offset + 4 <= count else { return nil }
        return UInt32(self[offset])
            | UInt32(self[offset + 1]) << 8
            | UInt32(self[offset + 2]) << 16
            | UInt32(self[offset + 3]) << 24
    }
}

extension Character {
    fileprivate var isLetterOrNumberASCII: Bool {
        isASCII && (isLetter || isNumber)
    }
}
