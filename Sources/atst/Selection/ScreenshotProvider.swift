import AppKit
import Foundation

struct ScreenshotCapture {
    let imageData: Data
    let anchorPoint: NSPoint
    let recognisedRect: NSRect?
}

@MainActor
final class ScreenshotProvider {
    func captureInteractiveScreenshot() async throws -> ScreenshotCapture {
        let data = try await Self.withTemporaryImage { destination in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            process.arguments = ["-i", "-x", "-o", "-t", "png", destination.path]
            try await withTaskCancellationHandler {
                try Task.checkCancellation()
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    process.terminationHandler = { process in
                        if process.terminationStatus == 0 {
                            continuation.resume()
                        } else {
                            continuation.resume(throwing: AppError.screenshotCancelled)
                        }
                    }
                    do {
                        try process.run()
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            } onCancel: {
                Task { @MainActor in
                    if process.isRunning { process.terminate() }
                }
            }
        }
        let mouse = NSEvent.mouseLocation
        return ScreenshotCapture(
            imageData: data,
            anchorPoint: mouse,
            recognisedRect: Self.recogniseRect(imageData: data, mouseAtRelease: mouse)
        )
    }

    static func withTemporaryImage(_ capture: (URL) async throws -> Void) async throws -> Data {
        do {
            try Task.checkCancellation()
            let files = FileManager.default
            let directory = files.temporaryDirectory.appendingPathComponent("atst-\(UUID().uuidString)", isDirectory: true)
            try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            defer {
                do { try files.removeItem(at: directory) }
                catch { AppLogger.log("Temporary screenshot cleanup failed") }
            }
            let image = directory.appendingPathComponent("capture.png")
            try await capture(image)
            try Task.checkCancellation()
            guard files.fileExists(atPath: image.path) else { throw AppError.screenshotCancelled }
            let info = try image.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize,
                  size > 0, size <= 100 * 1024 * 1024 else { throw CocoaError(.fileReadCorruptFile) }
            let data = try Data(contentsOf: image)
            guard NSImage(data: data)?.isValid == true else { throw CocoaError(.fileReadCorruptFile) }
            return data
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as AppError {
            throw error
        } catch {
            throw AppError.screenshotFailed(L.pick("Select a smaller area and try again.", "请缩小截图区域后重试。"))
        }
    }

    /// Reverse-engineer the screenshot region from the saved PNG's
    /// dimensions and the mouse position at release time. macOS users
    /// almost always drag from top-left to bottom-right, so the mouse at
    /// release is the rect's bottom-right corner. We pick the candidate
    /// rect (one for each corner) that fits inside the screen the mouse
    /// is on — this gracefully handles users who drag in non-standard
    /// directions without us having to track the start of the drag.
    private static func recogniseRect(imageData: Data, mouseAtRelease mouse: NSPoint) -> NSRect? {
        guard let image = NSImage(data: imageData) else { return nil }
        let size = image.size  // NSImage exposes size in points for screen-DPI PNGs
        guard size.width > 0, size.height > 0 else { return nil }

        // The screen containing the mouse — clamp candidates against this
        // screen's frame, since screenshots can only come from one screen
        // at a time with `screencapture -i`.
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main
        guard let screenFrame = screen?.frame else { return nil }

        // Four candidates, one for each possible drag-end corner. Each
        // entry: (corner-the-mouse-is-at → resulting NSRect).
        let candidates: [NSRect] = [
            // Bottom-right (the natural / 99% case)
            NSRect(x: mouse.x - size.width, y: mouse.y,                  width: size.width, height: size.height),
            // Bottom-left
            NSRect(x: mouse.x,              y: mouse.y,                  width: size.width, height: size.height),
            // Top-right
            NSRect(x: mouse.x - size.width, y: mouse.y - size.height,    width: size.width, height: size.height),
            // Top-left
            NSRect(x: mouse.x,              y: mouse.y - size.height,    width: size.width, height: size.height)
        ]

        // Pick the first candidate fully inside the screen.
        for candidate in candidates where screenFrame.contains(candidate) {
            return candidate
        }
        // None fully fit (very large screenshot relative to mouse position
        // near the edge). Pick the one with the largest area inside the
        // screen as the best guess.
        return candidates.max(by: { areaInside(screenFrame, $0) < areaInside(screenFrame, $1) })
    }

    private static func areaInside(_ outer: NSRect, _ inner: NSRect) -> CGFloat {
        let overlap = outer.intersection(inner)
        return overlap.isEmpty ? 0 : overlap.width * overlap.height
    }
}
