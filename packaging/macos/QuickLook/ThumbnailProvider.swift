import AppKit
import Foundation
import QuickLook
import QuickLookThumbnailing

/// Quick Look thumbnail provider for native VectorCraft documents.
final class ThumbnailProvider: QLThumbnailProvider {
    override func provideThumbnail(
        for request: QLFileThumbnailRequest,
        _ handler: @escaping (QLThumbnailReply?, Error?) -> Void
    ) {
        let appBundle = Bundle.main.bundleURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let renderer = appBundle.appendingPathComponent("Contents/Helpers/vectorcraft-cli")
        guard FileManager.default.isExecutableFile(atPath: renderer.path) else {
            handler(nil, thumbnailError("The VectorCraft thumbnail renderer is missing."))
            return
        }

        let workDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("VectorCraftQuickLook-\(UUID().uuidString)", isDirectory: true)
        let output = workDirectory.appendingPathComponent("thumbnail.png")

        do {
            try FileManager.default.createDirectory(
                at: workDirectory,
                withIntermediateDirectories: true
            )

            let didStartAccessing = request.fileURL.startAccessingSecurityScopedResource()
            defer {
                if didStartAccessing {
                    request.fileURL.stopAccessingSecurityScopedResource()
                }
            }

            let process = Process()
            process.executableURL = renderer
            process.arguments = [
                "run",
                "--in", request.fileURL.path,
                "--export", output.path,
                "--scale", "1"
            ]
            var environment = ProcessInfo.processInfo.environment
            environment["VECTORCRAFT_NO_PREFS"] = "1"
            process.environment = environment
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice

            try process.run()
            process.waitUntilExit()

            guard process.terminationReason == .exit,
                  process.terminationStatus == 0,
                  let data = try? Data(contentsOf: output),
                  let bitmap = NSBitmapImageRep(data: data),
                  let image = bitmap.cgImage
            else {
                try? FileManager.default.removeItem(at: workDirectory)
                handler(nil, thumbnailError("VectorCraft could not render this document."))
                return
            }

            try? FileManager.default.removeItem(at: workDirectory)

            let reply = QLThumbnailReply(contextSize: request.maximumSize) { context in
                let sourceSize = CGSize(width: image.width, height: image.height)
                let targetSize = request.maximumSize
                guard sourceSize.width > 0, sourceSize.height > 0,
                      targetSize.width > 0, targetSize.height > 0 else {
                    return false
                }

                let scale = min(
                    targetSize.width / sourceSize.width,
                    targetSize.height / sourceSize.height
                )
                let drawSize = CGSize(
                    width: sourceSize.width * scale,
                    height: sourceSize.height * scale
                )
                let rect = CGRect(
                    x: (targetSize.width - drawSize.width) / 2,
                    y: (targetSize.height - drawSize.height) / 2,
                    width: drawSize.width,
                    height: drawSize.height
                )
                context.clear(CGRect(origin: .zero, size: targetSize))
                context.draw(image, in: rect)
                return true
            }
            handler(reply, nil)
        } catch {
            try? FileManager.default.removeItem(at: workDirectory)
            handler(nil, error)
        }
    }

    private func thumbnailError(_ message: String) -> NSError {
        NSError(
            domain: "ai.storyteller.vectorcraft.quicklook",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: message]
        )
    }
}
