import Foundation

/// Pure parsing helpers for Canon's Camera Control API (CCAPI).
///
/// CCAPI is an HTTP/JSON API built into most Wi-Fi EOS cameras from 2018 on
/// (EOS R series, 90D, M50 Mark II, M6 Mark II, R50, R100, ...). It has to be
/// activated once per camera with Canon's free activation tool.
public enum CCAPI {
    public static let defaultPort = 8080

    /// CCAPI setting names for each property. Some cameras use newer names.
    static let settingNames: [CameraProperty: [String]] = [
        .shootingMode: ["shootingmodedial", "shootingmode"],
        .shutterSpeed: ["tv"],
        .aperture: ["av"],
        .iso: ["iso"],
        .exposureCompensation: ["exposure"],
        .whiteBalance: ["wb"],
        .afOperation: ["afoperation"],
        .driveMode: ["drive"],
        .metering: ["metering"],
    ]

    static func property(forSettingName name: String) -> CameraProperty? {
        settingNames.first { $0.value.contains(name) }?.key
    }

    /// Resolves an API path such as `/shooting/settings/av` to the newest
    /// API version that the camera lists for it.
    public struct Endpoints: Sendable, Equatable {
        public let base: URL
        /// relative path -> version prefix, e.g. "/shooting/settings/av" -> "ver110"
        public private(set) var versions: [String: String] = [:]

        public init(base: URL) {
            self.base = base
        }

        /// Reads the listing returned by `GET /ccapi`:
        /// `{"ver100": [{"path": "http://.../ccapi/ver100/deviceinformation", "get": true, ...}], ...}`
        public mutating func load(listing: [String: Any]) {
            for version in listing.keys.sorted() where version.hasPrefix("ver") {
                guard let entries = listing[version] as? [[String: Any]] else { continue }
                for entry in entries {
                    guard let path = entry["path"] as? String,
                          let range = path.range(of: "/ccapi/\(version)") else { continue }
                    let relative = String(path[range.upperBound...])
                    guard !relative.isEmpty else { continue }
                    versions[relative] = version
                }
            }
        }

        public func url(_ relative: String) -> URL {
            let version = versions[relative] ?? "ver100"
            return URL(string: "/ccapi/\(version)\(relative)", relativeTo: base)!.absoluteURL
        }

        /// Content URLs come back either absolute or as paths; always talk to our own host.
        public func contentURL(_ reported: String) -> URL? {
            guard let range = reported.range(of: "/ccapi/") else { return nil }
            return URL(string: String(reported[range.lowerBound...]), relativeTo: base)?.absoluteURL
        }

        public var listingURL: URL {
            URL(string: "/ccapi", relativeTo: base)!.absoluteURL
        }
    }

    /// Parses a settings dictionary (from `GET shooting/settings` or event polling).
    static func parseSettings(_ object: [String: Any]) -> [(CameraProperty, PropertyState)] {
        var result: [(CameraProperty, PropertyState)] = []
        for (name, raw) in object {
            guard let property = property(forSettingName: name),
                  let dict = raw as? [String: Any] else { continue }
            let value = dict["value"] as? String
            let options = (dict["ability"] as? [String]) ?? []
            result.append((property, PropertyState(value: value, options: options)))
        }
        return result.sorted { $0.0.rawValue < $1.0.rawValue }
    }

    struct PollResult {
        var properties: [(CameraProperty, PropertyState)] = []
        var addedContents: [String] = []
        var battery: String?
    }

    static func parsePolling(_ object: [String: Any]) -> PollResult {
        var result = PollResult()
        result.properties = parseSettings(object)
        if let added = object["addedcontents"] as? [String] {
            result.addedContents = added
        }
        if let battery = object["battery"] as? [String: Any] {
            result.battery = batteryDescription(battery)
        } else if let list = object["batterylist"] as? [[String: Any]], let first = list.first {
            result.battery = batteryDescription(first)
        }
        return result
    }

    static func batteryDescription(_ dict: [String: Any]) -> String? {
        if let level = dict["level"] as? String {
            return level.capitalized
        }
        if let level = dict["level"] as? Int {
            return "\(level)%"
        }
        return nil
    }

    /// Makes CCAPI value strings readable: `+1_1/3` -> `+1 1/3`, `f4.0` stays.
    public static func displayValue(_ value: String) -> String {
        value.replacingOccurrences(of: "_", with: " ")
    }
}
