import CameraKit
import Foundation
import Observation

/// A picture taken during this session.
public struct Shot: Identifiable, Sendable {
    public let id: String
    public let ref: CameraImageRef
    public let capturedAt: Date
    public var thumbnail: DecodedImage?
    public var savedToLibrary = false
}

public struct IntervalometerSettings: Sendable, Equatable {
    /// 0 means "until stopped".
    public var shotCount = 10
    public var interval: Double = 5
    public var startDelay: Double = 0
    /// When above 0, each frame is a bulb exposure of this many seconds (camera must be in B mode).
    public var bulbSeconds: Double = 0
}

public struct BracketSettings: Sendable, Equatable {
    public var frames = 3
    /// Spacing in exposure-compensation steps (3 steps = 1 EV on a 1/3-stop camera).
    public var stepsBetweenFrames = 3
}

@MainActor
@Observable
public final class SessionModel {
    public enum Phase: Equatable {
        case disconnected
        case connecting(String)
        case connected
    }

    public private(set) var phase: Phase = .disconnected
    public private(set) var camera: (any RemoteCamera)?
    public private(set) var info: CameraInfo?
    public private(set) var properties: [CameraProperty: PropertyState] = [:]
    public private(set) var battery: String?
    public var errorMessage: String?

    // Live view
    public private(set) var liveViewEnabled = false
    public private(set) var liveViewFrame: DecodedImage?
    public private(set) var histogram: [Double] = []
    public var showGrid = true
    public var showHistogram = true
    public private(set) var focusPoint: CGPoint?

    // Shooting
    public var autofocusOnShutter = true
    public private(set) var isBusy = false
    public private(set) var isRecording = false
    public private(set) var shots: [Shot] = []
    public var autoSaveToLibrary = false
    /// RAW files (CR3/CR2) are skipped unless the photographer asks for them; JPEGs always come through.
    public var includeRawFiles = false

    // Automation
    public var intervalometer = IntervalometerSettings()
    public var bracket = BracketSettings()
    public private(set) var automationStatus: String?
    public private(set) var isAutomationRunning = false

    @ObservationIgnored private var eventTask: Task<Void, Never>?
    @ObservationIgnored private var liveViewTask: Task<Void, Never>?
    @ObservationIgnored private var automationTask: Task<Void, Never>?
    @ObservationIgnored private var imageCache: [String: Data] = [:]
    @ObservationIgnored private var imageCacheOrder: [String] = []
    @ObservationIgnored private let library = PhotoLibrary()

    public init() {}

    public var capabilities: CameraCapabilities { camera?.capabilities ?? [] }

    // MARK: Connection

    public func connect(to camera: any RemoteCamera) async {
        await disconnect()
        phase = .connecting(camera.displayName)
        errorMessage = nil
        self.camera = camera
        do {
            info = try await camera.connect()
            phase = .connected
            eventTask = Task { [weak self] in
                for await event in camera.events {
                    self?.handle(event)
                }
            }
            if camera.capabilities.contains(.liveView) {
                await setLiveView(true)
            }
        } catch {
            errorMessage = error.localizedDescription
            self.camera = nil
            phase = .disconnected
        }
    }

    public func disconnect() async {
        automationTask?.cancel()
        liveViewTask?.cancel()
        eventTask?.cancel()
        automationTask = nil
        liveViewTask = nil
        eventTask = nil
        if let camera {
            await camera.disconnect()
        }
        camera = nil
        info = nil
        properties = [:]
        battery = nil
        liveViewEnabled = false
        liveViewFrame = nil
        histogram = []
        isRecording = false
        isAutomationRunning = false
        automationStatus = nil
        phase = .disconnected
    }

    private func handle(_ event: CameraEvent) {
        switch event {
        case let .property(property, state):
            var merged = state
            if merged.options.isEmpty, let existing = properties[property] {
                merged.options = existing.options
            }
            properties[property] = merged
        case let .imageAdded(ref):
            if ref.isRaw && !includeRawFiles { return }
            guard !shots.contains(where: { $0.id == ref.id || $0.ref.filename == ref.filename }) else { return }
            shots.insert(Shot(id: ref.id, ref: ref, capturedAt: Date()), at: 0)
            Task { await loadThumbnail(for: ref) }
        case let .battery(level):
            battery = level
        case let .disconnected(message):
            errorMessage = message
            Task { await disconnect() }
        }
    }

    // MARK: Shooting

    public func takePicture() async {
        guard let camera else { return }
        await perform { try await camera.takePicture(autofocus: self.autofocusOnShutter) }
    }

    public func halfPress(_ pressed: Bool) async {
        guard let camera, camera.capabilities.contains(.halfPress) else { return }
        do {
            try await camera.shutter(pressed ? .halfPress : .release)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func toggleRecording() async {
        guard let camera else { return }
        let target = !isRecording
        await perform { try await camera.setMovieRecording(target) }
        if errorMessage == nil { isRecording = target }
    }

    public func set(_ property: CameraProperty, to value: String) async {
        guard let camera else { return }
        do {
            try await camera.setProperty(property, to: value)
        } catch {
            errorMessage = "Couldn't set \(property.title): \(error.localizedDescription)"
        }
    }

    /// Moves the AF point to a spot on the live view (coordinates in 0...1).
    public func focus(at point: CGPoint) async {
        guard let camera, camera.capabilities.contains(.touchAF) else { return }
        focusPoint = point
        do {
            try await camera.setAFPoint(x: point.x, y: point.y)
            try await camera.shutter(.halfPress)
            try await Task.sleep(for: .milliseconds(600))
            try await camera.shutter(.release)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func perform(_ action: () async throws -> Void) async {
        isBusy = true
        defer { isBusy = false }
        do {
            try await action()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: Live view

    public func setLiveView(_ enabled: Bool) async {
        guard let camera, camera.capabilities.contains(.liveView) else { return }
        liveViewTask?.cancel()
        liveViewTask = nil
        if enabled {
            do {
                try await camera.startLiveView()
                liveViewEnabled = true
                liveViewTask = Task { [weak self] in await self?.runLiveView(camera) }
            } catch {
                errorMessage = "Live view didn't start: \(error.localizedDescription)"
            }
        } else {
            liveViewEnabled = false
            liveViewFrame = nil
            histogram = []
            await camera.stopLiveView()
        }
    }

    private func runLiveView(_ camera: any RemoteCamera) async {
        var failures = 0
        var frameCount = 0
        while !Task.isCancelled {
            do {
                if let data = try await camera.liveViewFrame(), let image = await ImageDecoding.decode(data) {
                    liveViewFrame = image
                    frameCount += 1
                    if showHistogram && frameCount % 4 == 0 {
                        histogram = await ImageDecoding.histogram(of: image)
                    }
                    failures = 0
                } else {
                    try await Task.sleep(for: .milliseconds(100))
                }
            } catch {
                if Task.isCancelled { return }
                failures += 1
                if failures > 20 {
                    errorMessage = "Live view stopped: \(error.localizedDescription)"
                    liveViewEnabled = false
                    return
                }
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    // MARK: Images

    private func loadThumbnail(for ref: CameraImageRef) async {
        guard let camera, camera.capabilities.contains(.imageTransfer), !ref.isMovie else { return }
        do {
            let data = try await camera.fetchImage(ref, size: .thumbnail)
            let thumbnail = await ImageDecoding.decode(data, maxPixelSize: 320)
            if let index = shots.firstIndex(where: { $0.id == ref.id }) {
                shots[index].thumbnail = thumbnail
            }
            if autoSaveToLibrary {
                await saveToLibrary(ref)
            }
        } catch {
            // Thumbnails are best-effort; the picture is still on the card.
        }
    }

    /// The best available version of a picture for full-screen review.
    public func reviewImage(for ref: CameraImageRef) async throws -> DecodedImage? {
        guard let camera else { throw CameraError("Not connected to a camera.") }
        let data = try await imageData(for: ref, size: camera.kind == .wifi ? .display : .original, camera: camera)
        return await ImageDecoding.decode(data, maxPixelSize: 3000)
    }

    public func saveToLibrary(_ ref: CameraImageRef) async {
        guard let camera else { return }
        do {
            let data = try await imageData(for: ref, size: .original, camera: camera)
            try await library.save(data, filename: ref.filename)
            if let index = shots.firstIndex(where: { $0.id == ref.id }) {
                shots[index].savedToLibrary = true
            }
        } catch {
            errorMessage = "Couldn't save \(ref.filename): \(error.localizedDescription)"
        }
    }

    private func imageData(for ref: CameraImageRef, size: ImageSize, camera: any RemoteCamera) async throws -> Data {
        let key = "\(ref.id)#\(size)"
        if let cached = imageCache[key] { return cached }
        let data = try await camera.fetchImage(ref, size: size)
        imageCache[key] = data
        imageCacheOrder.append(key)
        while imageCacheOrder.count > 8 {
            imageCache[imageCacheOrder.removeFirst()] = nil
        }
        return data
    }

    // MARK: Automation

    public func stopAutomation() {
        automationTask?.cancel()
        automationTask = nil
        isAutomationRunning = false
        automationStatus = nil
    }

    public func startIntervalometer() {
        guard let camera, !isAutomationRunning else { return }
        let settings = intervalometer
        isAutomationRunning = true
        automationTask = Task { [weak self] in
            do {
                if settings.startDelay > 0 {
                    self?.automationStatus = "Starting in \(Int(settings.startDelay)) s"
                    try await Task.sleep(for: .seconds(settings.startDelay))
                }
                var taken = 0
                while settings.shotCount == 0 || taken < settings.shotCount {
                    let started = ContinuousClock.now
                    let total = settings.shotCount == 0 ? "∞" : "\(settings.shotCount)"
                    self?.automationStatus = "Shot \(taken + 1) of \(total)"
                    if settings.bulbSeconds > 0 {
                        try await camera.shutter(.fullPress)
                        try await Task.sleep(for: .seconds(settings.bulbSeconds))
                        try await camera.shutter(.release)
                    } else {
                        try await camera.takePicture(autofocus: self?.autofocusOnShutter ?? true)
                    }
                    taken += 1
                    if settings.shotCount != 0 && taken >= settings.shotCount { break }
                    try await Task.sleep(until: started + .seconds(settings.interval), clock: .continuous)
                }
                self?.automationStatus = "Done: \(taken) shots"
            } catch is CancellationError {
                _ = try? await camera.shutter(.release)
            } catch {
                self?.errorMessage = "Intervalometer stopped: \(error.localizedDescription)"
            }
            self?.isAutomationRunning = false
        }
    }

    /// Exposure bracketing using exposure compensation, so it works in P, Tv and Av.
    public func startBracketing() {
        guard let camera, !isAutomationRunning else { return }
        guard let state = properties[.exposureCompensation], let current = state.value,
              let center = state.options.firstIndex(of: current) else {
            errorMessage = "Exposure compensation isn't available in the camera's current mode."
            return
        }
        let settings = bracket
        let half = settings.frames / 2
        let indices = (-half...half).map { center + $0 * settings.stepsBetweenFrames }
        guard let low = indices.first, let high = indices.last, low >= 0, high < state.options.count else {
            errorMessage = "That bracket goes past the camera's exposure compensation range."
            return
        }
        isAutomationRunning = true
        automationTask = Task { [weak self] in
            do {
                for (number, index) in indices.enumerated() {
                    self?.automationStatus = "Bracket \(number + 1) of \(indices.count)"
                    try await camera.setProperty(.exposureCompensation, to: state.options[index])
                    try await Task.sleep(for: .milliseconds(300))
                    try await camera.takePicture(autofocus: number == 0 && (self?.autofocusOnShutter ?? true))
                    try await Task.sleep(for: .milliseconds(800))
                }
                self?.automationStatus = "Bracket done"
            } catch {
                if !(error is CancellationError) {
                    self?.errorMessage = "Bracketing stopped: \(error.localizedDescription)"
                }
            }
            _ = try? await camera.setProperty(.exposureCompensation, to: current)
            self?.isAutomationRunning = false
        }
    }

    /// One bulb exposure of the given length.
    public func startBulb(seconds: Double) {
        guard let camera, !isAutomationRunning else { return }
        isAutomationRunning = true
        automationTask = Task { [weak self] in
            do {
                try await camera.shutter(.fullPress)
                let end = ContinuousClock.now + .seconds(seconds)
                while ContinuousClock.now < end {
                    let remaining = Int((end - ContinuousClock.now).components.seconds)
                    self?.automationStatus = "Exposing: \(remaining) s left"
                    try await Task.sleep(for: .milliseconds(250))
                }
                try await camera.shutter(.release)
                self?.automationStatus = "Bulb exposure done"
            } catch {
                _ = try? await camera.shutter(.release)
                if !(error is CancellationError) {
                    self?.errorMessage = "Bulb exposure stopped: \(error.localizedDescription)"
                }
            }
            self?.isAutomationRunning = false
        }
    }
}
