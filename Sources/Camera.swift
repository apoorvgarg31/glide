import AVFoundation
import Vision

// This path has no network client, image preview, photo library or file destination.
final class Camera: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    private let photo = AsyncThrowingStream<CGImage, Error>.makeStream(bufferingPolicy: .bufferingOldest(1))

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        guard error == nil, let image = photo.cgImageRepresentation() else {
            self.photo.continuation.finish(throwing: GlideError("The camera could not deliver a frame."))
            return
        }
        self.photo.continuation.yield(image)
        self.photo.continuation.finish()
    }
    func photoOutput(
        _ output: AVCapturePhotoOutput, didFinishCaptureFor settings: AVCaptureResolvedPhotoSettings, error: Error?
    ) {
        if error != nil {
            photo.continuation.finish(throwing: GlideError("Camera capture failed."))
        }
    }

    private func oneFrame() async throws -> CGImage {
        let denied = GlideError("Allow Camera for Glide in System Settings to use this feature.")
        if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
            guard await AVCaptureDevice.requestAccess(for: .video) else { throw denied }
        }
        try Task.checkCancellation()
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { throw denied }
        let session = AVCaptureSession()
        let output = AVCapturePhotoOutput()
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .unspecified),
            let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input)
        else { throw GlideError("The built-in camera is unavailable.") }
        session.addInput(input)
        guard session.canAddOutput(output) else { throw GlideError("Camera photos are unavailable.") }
        session.addOutput(output)
        if session.canSetSessionPreset(.photo) { session.sessionPreset = .photo }
        try Task.checkCancellation()
        session.startRunning()
        defer { session.stopRunning() }
        try Task.checkCancellation()
        guard session.isRunning, output.connection(with: .video)?.isActive == true else {
            throw GlideError("The built-in camera did not start.")
        }
        let timer = Task { [photo] in
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled { photo.continuation.finish(throwing: GlideError("Camera timed out.")) }
        }
        defer { timer.cancel() }
        output.capturePhoto(with: AVCapturePhotoSettings(), delegate: self)
        for try await image in photo.stream { return image }
        throw CancellationError()
    }

    static func classify(_ image: CGImage) throws -> Block {
        let request = VNClassifyImageRequest()
        try VNImageRequestHandler(cgImage: image).perform([request])
        let tags = (request.results ?? []).filter { $0.confidence > 0.45 }.prefix(4)
            .map { $0.identifier.replacingOccurrences(of: "_", with: " ") }
        let summary =
            tags.isEmpty
            ? "I couldn’t identify the scene confidently." : "Possible matches · " + tags.joined(separator: ", ")
        return try Block("Camera · on this Mac\n" + summary)
    }

    @concurrent static func lookOnce() async throws -> Block {
        let image = try await Camera().oneFrame()
        try Task.checkCancellation()
        return try classify(image)
    }
}
