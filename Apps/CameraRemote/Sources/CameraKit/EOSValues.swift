import Foundation

/// Converts Canon EOS PTP property codes to the labels photographers expect.
public enum EOSValues {
    public static func property(for code: UInt32) -> CameraProperty? {
        switch code {
        case PTP.EOSProperty.aperture: .aperture
        case PTP.EOSProperty.shutterSpeed: .shutterSpeed
        case PTP.EOSProperty.iso: .iso
        case PTP.EOSProperty.exposureCompensation: .exposureCompensation
        case PTP.EOSProperty.autoExposureMode: .shootingMode
        case PTP.EOSProperty.driveMode: .driveMode
        case PTP.EOSProperty.meteringMode: .metering
        case PTP.EOSProperty.focusMode: .afOperation
        case PTP.EOSProperty.whiteBalance: .whiteBalance
        default: nil
        }
    }

    public static func code(for property: CameraProperty) -> UInt32 {
        switch property {
        case .aperture: PTP.EOSProperty.aperture
        case .shutterSpeed: PTP.EOSProperty.shutterSpeed
        case .iso: PTP.EOSProperty.iso
        case .exposureCompensation: PTP.EOSProperty.exposureCompensation
        case .shootingMode: PTP.EOSProperty.autoExposureMode
        case .driveMode: PTP.EOSProperty.driveMode
        case .metering: PTP.EOSProperty.meteringMode
        case .afOperation: PTP.EOSProperty.focusMode
        case .whiteBalance: PTP.EOSProperty.whiteBalance
        }
    }

    public static func label(for property: CameraProperty, value: UInt32) -> String {
        switch property {
        case .aperture: aperture(value)
        case .shutterSpeed: shutterSpeed(value)
        case .iso: iso(value)
        case .exposureCompensation: exposureCompensation(value)
        case .shootingMode: lookup(shootingModes, value)
        case .driveMode: lookup(driveModes, value)
        case .metering: lookup(meteringModes, value)
        case .afOperation: lookup(focusModes, value)
        case .whiteBalance: lookup(whiteBalances, value)
        }
    }

    // MARK: Exposure triangle

    static let apertureStops: [Double] = [
        1.0, 1.1, 1.2, 1.4, 1.6, 1.8, 2.0, 2.2, 2.5, 2.8, 3.2, 3.5, 4.0, 4.5, 5.0, 5.6, 6.3, 6.7, 7.1,
        8, 9, 9.5, 10, 11, 13, 14, 16, 18, 19, 20, 22, 25, 27, 29, 32, 36, 40, 45, 51, 57, 64, 72, 81, 91,
    ]

    /// Aperture codes are APEX Av in 1/8 stops, offset by 8 (0x08 = f/1.0, 0x20 = f/2.8).
    public static func aperture(_ code: UInt32) -> String {
        guard code >= 0x08, code < 0xFF else { return code == 0 ? "--" : hex(code) }
        let av = (Double(code) - 8) / 8
        let fNumber = nearest(pow(2, av / 2), in: apertureStops)
        return fNumber < 10 ? String(format: "f%.1f", fNumber) : String(format: "f%.0f", fNumber)
    }

    static let shutterStops: [(label: String, seconds: Double)] = {
        let long: [(label: String, seconds: Double)] = [
            ("30\"", 30), ("25\"", 25), ("20\"", 20), ("15\"", 15), ("13\"", 13), ("10\"", 10), ("8\"", 8),
            ("6\"", 6), ("5\"", 5), ("4\"", 4), ("3\"2", 3.2), ("2\"5", 2.5), ("2\"", 2), ("1\"6", 1.6),
            ("1\"3", 1.3), ("1\"", 1), ("0\"8", 0.8), ("0\"7", 0.7), ("0\"6", 0.6), ("0\"5", 0.5),
            ("0\"4", 0.4), ("0\"3", 0.3),
        ]
        let denominators: [Double] = [
            4, 5, 6, 8, 10, 13, 15, 20, 25, 30, 40, 45, 50, 60, 80, 90, 100, 125, 160, 180, 200, 250, 320,
            350, 400, 500, 640, 750, 800, 1000, 1250, 1500, 1600, 2000, 2500, 3000, 3200, 4000, 5000, 6000,
            6400, 8000, 10000, 12800, 16000, 20000, 25600, 32000, 40000, 51200, 64000,
        ]
        return long + denominators.map { (label: "1/\(Int($0))", seconds: 1 / $0) }
    }()

    /// Shutter codes are APEX Tv in 1/8 stops; 0x38 is one second, 0x0C is bulb.
    public static func shutterSpeed(_ code: UInt32) -> String {
        if code == 0x0C { return "BULB" }
        guard code >= 0x10, code < 0xFF else { return code == 0 ? "--" : hex(code) }
        let seconds = pow(2, -(Double(code) - 0x38) / 8)
        let best = shutterStops.min { abs(log2($0.seconds / seconds)) < abs(log2($1.seconds / seconds)) }
        return best?.label ?? hex(code)
    }

    static let isoStops: [Double] = [
        50, 64, 80, 100, 125, 160, 200, 250, 320, 400, 500, 640, 800, 1000, 1250, 1600, 2000, 2500, 3200,
        4000, 5000, 6400, 8000, 10000, 12800, 16000, 20000, 25600, 32000, 40000, 51200, 64000, 80000,
        102_400, 204_800, 409_600, 819_200,
    ]

    /// ISO codes are 1/8 stops from 0x48 = ISO 100; 0 means Auto.
    public static func iso(_ code: UInt32) -> String {
        if code == 0 { return "Auto" }
        guard code >= 0x28, code < 0xFF else { return hex(code) }
        let value = 100 * pow(2, (Double(code) - 0x48) / 8)
        return String(Int(nearest(value, in: isoStops)))
    }

    /// Exposure compensation is a signed byte in 1/8 EV.
    public static func exposureCompensation(_ code: UInt32) -> String {
        let eighths = Int(Int8(truncatingIfNeeded: code))
        if eighths == 0 { return "0" }
        let sign = eighths > 0 ? "+" : "-"
        let magnitude = abs(eighths)
        let whole = magnitude / 8
        let fraction = switch magnitude % 8 {
        case 3: "1/3"
        case 4: "1/2"
        case 5: "2/3"
        default: ""
        }
        if whole == 0 { return sign + fraction }
        return fraction.isEmpty ? "\(sign)\(whole)" : "\(sign)\(whole) \(fraction)"
    }

    // MARK: Enumerations

    static let shootingModes: [UInt32: String] = [
        0x00: "P", 0x01: "Tv", 0x02: "Av", 0x03: "M", 0x04: "Bulb", 0x05: "A-DEP", 0x06: "DEP",
        0x07: "C1", 0x08: "Lock", 0x09: "Auto", 0x0A: "Night Portrait", 0x0B: "Sports", 0x0C: "Portrait",
        0x0D: "Landscape", 0x0E: "Close-up", 0x0F: "Flash Off", 0x10: "C2", 0x11: "C3", 0x13: "Creative Auto",
        0x14: "Movie", 0x16: "Scene Intelligent Auto", 0x19: "SCN", 0x1D: "Creative Filters", 0x37: "Fv",
    ]

    static let driveModes: [UInt32: String] = [
        0x00: "Single", 0x01: "Continuous", 0x04: "High Speed", 0x05: "Low Speed", 0x06: "Silent Single",
        0x07: "Self-timer Continuous", 0x10: "Self-timer 10s", 0x11: "Self-timer 2s", 0x12: "Super High Speed",
        0x13: "Silent Single", 0x14: "Silent Continuous", 0x15: "Silent High Speed", 0x16: "Silent Low Speed",
    ]

    static let meteringModes: [UInt32: String] = [
        0x01: "Spot", 0x03: "Evaluative", 0x04: "Partial", 0x05: "Center-weighted",
    ]

    static let focusModes: [UInt32: String] = [
        0x00: "One Shot", 0x01: "AI Servo", 0x02: "AI Focus", 0x03: "Manual",
    ]

    static let whiteBalances: [UInt32: String] = [
        0x00: "Auto", 0x01: "Daylight", 0x02: "Cloudy", 0x03: "Tungsten", 0x04: "Fluorescent", 0x05: "Flash",
        0x06: "Custom", 0x08: "Shade", 0x09: "Color Temp", 0x0A: "Custom 1", 0x0B: "Custom 2",
        0x0C: "Custom 3", 0x17: "Auto (White)",
    ]

    // MARK: Helpers

    static func lookup(_ table: [UInt32: String], _ code: UInt32) -> String {
        table[code] ?? hex(code)
    }

    static func hex(_ code: UInt32) -> String {
        String(format: "0x%X", code)
    }

    static func nearest(_ value: Double, in stops: [Double]) -> Double {
        stops.min { abs(log2($0 / value)) < abs(log2($1 / value)) } ?? value
    }
}
