import CameraKit
import Foundation

#if os(iOS)
import Photos

/// Saves pictures to the Photos library.
@MainActor
final class PhotoLibrary {
    func save(_ data: Data, filename: String) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw CameraError("Photo library access is off. Turn it on in Settings > Camera Remote > Photos.")
        }
        try await PHPhotoLibrary.shared().performChanges {
            let options = PHAssetResourceCreationOptions()
            options.originalFilename = filename
            PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: options)
        }
    }
}
#else
/// Saves pictures to ~/Pictures/Camera Remote.
@MainActor
final class PhotoLibrary {
    static var folder: URL {
        FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Camera Remote", isDirectory: true)
    }

    func save(_ data: Data, filename: String) async throws {
        let folder = Self.folder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var url = folder.appendingPathComponent(filename)
        var counter = 1
        while FileManager.default.fileExists(atPath: url.path) {
            let base = (filename as NSString).deletingPathExtension
            let ext = (filename as NSString).pathExtension
            url = folder.appendingPathComponent("\(base)-\(counter).\(ext)")
            counter += 1
        }
        try data.write(to: url)
    }
}
#endif
