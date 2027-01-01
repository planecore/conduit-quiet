import AppKit
import CoreImage
import ScreenCaptureKit

/// A window or a display as a picture. The system's own picker asks which,
/// so the app needs no leave to record the screen, and sees that one alone.
@MainActor
final class ScreenPicture: NSObject, SCContentSharingPickerObserver {
    enum Outcome {
        case taken(QuietKitFile)
        case canceled
        case failed
    }

    private var done: ((Outcome) -> Void)?

    func take(_ done: @escaping (Outcome) -> Void) {
        cancel()
        self.done = done
        let picker = SCContentSharingPicker.shared
        var modes = SCContentSharingPickerConfiguration()
        modes.allowedPickerModes = [.singleWindow, .singleDisplay]
        modes.allowsChangingSelectedContent = false
        picker.defaultConfiguration = modes
        picker.add(self)
        picker.isActive = true
        picker.present()
    }

    func cancel() { finish(.canceled) }

    private func finish(_ outcome: Outcome) {
        guard let done else { return }
        self.done = nil
        let picker = SCContentSharingPicker.shared
        picker.remove(self)
        picker.isActive = false
        done(outcome)
    }

    private func shoot(_ filter: SCContentFilter) async {
        // The picker's own marks leave the screen first.
        try? await Task.sleep(for: .milliseconds(250))
        guard done != nil else { return }
        let look = SCStreamConfiguration()
        let scale = CGFloat(filter.pointPixelScale)
        look.width = max(1, Int(filter.contentRect.width * scale))
        look.height = max(1, Int(filter.contentRect.height * scale))
        look.showsCursor = false
        look.captureResolution = .best
        do {
            let image = try await FirstPicture.of(filter, look)
            let url = PastedFiles.place(for: "Screenshot.png")
            guard let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return finish(.failed) }
            try data.write(to: url, options: .atomic)
            finish(.taken(QuietKitFile(path: url.path, name: "Screenshot.png", isCopy: true)))
        } catch {
            NSLog("QuietMacKit: no screenshot: %@", String(describing: error))
            finish(.failed)
        }
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        nonisolated(unsafe) let filter = filter
        Task { @MainActor in await self.shoot(filter) }
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        Task { @MainActor in self.finish(.canceled) }
    }

    nonisolated func contentSharingPickerStartDidFailWithError(_ error: any Error) {
        NSLog("QuietMacKit: no screen picker: %@", String(describing: error))
        Task { @MainActor in self.finish(.failed) }
    }
}

/// The first picture of a stream. What the person picks may be streamed with
/// no more asked, where `SCScreenshotManager` asks for leave to record the
/// screen all the same.
private final class FirstPicture: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var waiting: CheckedContinuation<CGImage, any Error>?

    private init(_ waiting: CheckedContinuation<CGImage, any Error>) { self.waiting = waiting }

    static func of(_ filter: SCContentFilter, _ look: SCStreamConfiguration) async throws -> CGImage {
        var stream: SCStream?
        var output: FirstPicture?
        defer {
            if let stream { Task { try? await stream.stopCapture() } }
            withExtendedLifetime(output) {}
        }
        return try await withCheckedThrowingContinuation { waiting in
            let first = FirstPicture(waiting)
            let made = SCStream(filter: filter, configuration: look, delegate: first)
            output = first
            stream = made
            do { try made.addStreamOutput(first, type: .screen, sampleHandlerQueue: .global(qos: .userInitiated)) } catch { return first.end(.failure(error)) }
            made.startCapture { error in if let error { first.end(.failure(error)) } }
            DispatchQueue.global().asyncAfter(deadline: .now() + 5) { first.end(.failure(URLError(.timedOut))) }
        }
    }

    private func end(_ result: Result<CGImage, any Error>) {
        lock.withLock {
            waiting?.resume(with: result)
            waiting = nil
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: any Error) { end(.failure(error)) }

    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard let pixels = buffer.imageBuffer else { return }
        let picture = CIImage(cvImageBuffer: pixels)
        guard let image = CIContext().createCGImage(picture, from: picture.extent) else { return }
        end(.success(image))
    }
}
