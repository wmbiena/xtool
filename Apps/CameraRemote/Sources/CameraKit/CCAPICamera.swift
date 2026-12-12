import Foundation
import ImageIO

/// A Canon camera controlled over Wi-Fi with CCAPI.
@MainActor
public final class CCAPICamera: RemoteCamera {
    public let kind = ConnectionKind.wifi
    public let capabilities: CameraCapabilities = [
        .liveView, .properties, .imageTransfer, .halfPress, .touchAF, .movie, .bulb,
    ]
    public private(set) var displayName: String
    public let events: AsyncStream<CameraEvent>

    public let host: String
    public let port: Int

    private let continuation: AsyncStream<CameraEvent>.Continuation
    private let session: URLSession
    private var endpoints: CCAPI.Endpoints
    private var pollTask: Task<Void, Never>?
    private var liveViewPixelSize: (width: Int, height: Int)?

    public init(host: String, port: Int = CCAPI.defaultPort) {
        self.host = host
        self.port = port
        displayName = host
        (events, continuation) = AsyncStream.makeStream(of: CameraEvent.self)
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 120
        config.httpMaximumConnectionsPerHost = 4
        config.waitsForConnectivity = false
        session = URLSession(configuration: config)
        endpoints = CCAPI.Endpoints(base: URL(string: "http://\(host):\(port)")!)
    }

    // MARK: Connection

    public func connect() async throws -> CameraInfo {
        let listing: [String: Any]
        do {
            listing = try await json(request("GET", endpoints.listingURL, timeout: 8))
        } catch {
            throw CameraError(
                "Couldn't reach CCAPI at \(host):\(port). Check the camera is on the same Wi-Fi network, " +
                "that CCAPI is activated, and that the camera shows it is waiting to connect. (\(error.localizedDescription))"
            )
        }
        endpoints.load(listing: listing)

        let device = try await json(request("GET", endpoints.url("/deviceinformation")))
        let info = CameraInfo(
            manufacturer: device["manufacturer"] as? String ?? "Canon",
            model: device["productname"] as? String ?? "Canon EOS",
            serialNumber: device["serialnumber"] as? String,
            firmware: device["firmwareversion"] as? String
        )
        displayName = info.model

        if let settings = try? await json(request("GET", endpoints.url("/shooting/settings"))) {
            for (property, state) in CCAPI.parseSettings(settings) {
                continuation.yield(.property(property, state))
            }
        }
        if let battery = try? await json(request("GET", endpoints.url("/devicestatus/battery"))),
           let text = CCAPI.batteryDescription(battery) {
            continuation.yield(.battery(text))
        }

        pollTask = Task { [weak self] in
            await self?.pollEvents()
        }
        return info
    }

    public func disconnect() async {
        pollTask?.cancel()
        pollTask = nil
        await stopLiveView()
        continuation.finish()
        session.invalidateAndCancel()
    }

    /// Long-polls `/event/polling`. The camera answers as soon as anything changes.
    private func pollEvents() async {
        var useLongPolling = true
        var failures = 0
        while !Task.isCancelled {
            do {
                var url = endpoints.url("/event/polling")
                url.append(queryItems: [URLQueryItem(name: "timeout", value: useLongPolling ? "long" : "immediately")])
                let data = try await request("GET", url, timeout: 40)
                failures = 0
                try handlePoll(data.isEmpty ? [:] : json(data))
                if !useLongPolling {
                    try await Task.sleep(for: .milliseconds(700))
                }
            } catch {
                if Task.isCancelled { return }
                failures += 1
                if useLongPolling && failures == 1 {
                    // Older firmware: fall back to short polling.
                    useLongPolling = false
                    continue
                }
                if failures >= 5 {
                    continuation.yield(.disconnected("Lost contact with the camera: \(error.localizedDescription)"))
                    return
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func handlePoll(_ object: [String: Any]) {
        let result = CCAPI.parsePolling(object)
        for (property, state) in result.properties {
            continuation.yield(.property(property, state))
        }
        for path in result.addedContents {
            guard let url = endpoints.contentURL(path) else { continue }
            continuation.yield(.imageAdded(CameraImageRef(id: url.absoluteString, filename: url.lastPathComponent)))
        }
        if let battery = result.battery {
            continuation.yield(.battery(battery))
        }
    }

    // MARK: Shooting

    public func takePicture(autofocus: Bool) async throws {
        try await request("POST", endpoints.url("/shooting/control/shutterbutton"), body: ["af": autofocus], timeout: 30)
    }

    public func shutter(_ action: ShutterAction) async throws {
        let name = switch action {
        case .halfPress: "half_press"
        case .fullPress: "full_press"
        case .release: "release"
        }
        try await request(
            "POST",
            endpoints.url("/shooting/control/shutterbutton/manual"),
            body: ["action": name, "af": true],
            timeout: 30
        )
    }

    public func setProperty(_ property: CameraProperty, to value: String) async throws {
        guard let name = CCAPI.settingNames[property]?.first, !property.isReadOnly else {
            throw CameraError.unsupported
        }
        try await request("PUT", endpoints.url("/shooting/settings/\(name)"), body: ["value": value])
        continuation.yield(.property(property, PropertyState(value: value, options: [])))
    }

    public func setMovieRecording(_ recording: Bool) async throws {
        if recording {
            // Some bodies need movie mode switched on first; ignore if not supported.
            _ = try? await request("POST", endpoints.url("/shooting/control/moviemode"), body: ["action": "on"])
        }
        try await request(
            "POST",
            endpoints.url("/shooting/control/recbutton"),
            body: ["action": recording ? "start" : "stop"]
        )
    }

    // MARK: Live view

    public func startLiveView() async throws {
        try await request(
            "POST",
            endpoints.url("/shooting/liveview"),
            body: ["liveviewsize": "medium", "cameradisplay": "on"]
        )
    }

    public func stopLiveView() async {
        _ = try? await request(
            "POST",
            endpoints.url("/shooting/liveview"),
            body: ["liveviewsize": "off", "cameradisplay": "on"]
        )
    }

    public func liveViewFrame() async throws -> Data? {
        let data = try await request("GET", endpoints.url("/shooting/liveview/flip"), timeout: 5)
        guard !data.isEmpty else { return nil }
        if liveViewPixelSize == nil {
            liveViewPixelSize = Self.pixelSize(of: data)
        }
        return data
    }

    public func setAFPoint(x: Double, y: Double) async throws {
        let size = liveViewPixelSize ?? (width: 960, height: 640)
        try await request(
            "PUT",
            endpoints.url("/shooting/liveview/afframeposition"),
            body: [
                "x": Int((x * Double(size.width)).rounded()),
                "y": Int((y * Double(size.height)).rounded()),
            ]
        )
    }

    // MARK: Images

    public func fetchImage(_ image: CameraImageRef, size: ImageSize) async throws -> Data {
        guard var url = URL(string: image.id) else { throw CameraError("Bad image address") }
        switch size {
        case .thumbnail: url.append(queryItems: [URLQueryItem(name: "kind", value: "thumbnail")])
        case .display: url.append(queryItems: [URLQueryItem(name: "kind", value: "display")])
        case .original: break
        }
        return try await request("GET", url, timeout: 120)
    }

    // MARK: HTTP

    @discardableResult
    private func request(
        _ method: String,
        _ url: URL,
        body: [String: Any]? = nil,
        timeout: TimeInterval = 15
    ) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw CameraError("The camera sent an unexpected response.")
        }
        guard (200..<300).contains(http.statusCode) else {
            let message = (try? json(data))?["message"] as? String
            throw CameraError(
                "\(message ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode)) (HTTP \(http.statusCode))"
            )
        }
        return data
    }

    private func json(_ data: Data) throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CameraError("The camera sent data in an unexpected format.")
        }
        return object
    }

    private static func pixelSize(of jpeg: Data) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int,
              let height = props[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (width, height)
    }
}
