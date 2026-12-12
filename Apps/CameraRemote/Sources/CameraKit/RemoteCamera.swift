import Foundation

/// A connected camera, whatever the transport.
///
/// All camera objects live on the main actor: the work they do is waiting on
/// the network or the USB stack, never heavy computation.
@MainActor
public protocol RemoteCamera: AnyObject, Sendable {
    var kind: ConnectionKind { get }
    var displayName: String { get }
    var capabilities: CameraCapabilities { get }

    /// Changes pushed from the camera. Has a single consumer: the session.
    var events: AsyncStream<CameraEvent> { get }

    func connect() async throws -> CameraInfo
    func disconnect() async

    /// Presses the shutter all the way and releases it.
    func takePicture(autofocus: Bool) async throws
    func shutter(_ action: ShutterAction) async throws

    func setProperty(_ property: CameraProperty, to value: String) async throws

    func startLiveView() async throws
    func stopLiveView() async
    /// The latest live view frame as JPEG data, or nil if none is ready yet.
    func liveViewFrame() async throws -> Data?

    func fetchImage(_ image: CameraImageRef, size: ImageSize) async throws -> Data

    /// Moves the AF point. x and y are in 0...1 relative to the live view frame.
    func setAFPoint(x: Double, y: Double) async throws

    func setMovieRecording(_ recording: Bool) async throws
}

extension RemoteCamera {
    public func shutter(_ action: ShutterAction) async throws { throw CameraError.unsupported }
    public func setProperty(_ property: CameraProperty, to value: String) async throws { throw CameraError.unsupported }
    public func startLiveView() async throws { throw CameraError.unsupported }
    public func stopLiveView() async {}
    public func liveViewFrame() async throws -> Data? { nil }
    public func fetchImage(_ image: CameraImageRef, size: ImageSize) async throws -> Data { throw CameraError.unsupported }
    public func setAFPoint(x: Double, y: Double) async throws { throw CameraError.unsupported }
    public func setMovieRecording(_ recording: Bool) async throws { throw CameraError.unsupported }
}
