//
//  MovieRecorder.swift
//  Omlx1
//
//  Thin wrapper around AVCaptureSession + AVCaptureMovieFileOutput.
//

import AVFoundation
import Foundation

/// Errors surfaced by the movie recording feature.
enum MovieError: LocalizedError {
    case permissionDenied
    case configurationFailed

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "Camera access was denied. Enable it in Settings."
        case .configurationFailed:
            return "Could not configure the movie recorder."
        }
    }
}

extension AVCaptureDevice {
    /// The camera used for movies. Shared by the recorder and the preview,
    /// so both rotation coordinators track the same device.
    nonisolated static var movieCamera: AVCaptureDevice? {
        AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
    }
}

/// Receives the AVFoundation "recording finished" callback and forwards it
/// to the engine that owns the session.
///
/// AVFoundation does NOT retain the `recordingDelegate` passed to
/// `startRecording(to:recordingDelegate:)`, so the engine keeps a strong
/// reference; this delegate only weakly references the engine back, to
/// avoid a retain cycle.
private nonisolated final class MovieFileRecorderDelegate: NSObject,
                                                  AVCaptureFileOutputRecordingDelegate {
    private weak var engine: MovieRecorderEngine?

    init(engine: MovieRecorderEngine) {
        self.engine = engine
    }

    func fileOutput(_ output: AVCaptureFileOutput,
                    didStartRecordingTo fileURL: URL,
                    from connections: [AVCaptureConnection]) {
        engine?.recordingDidStart()
    }

    func fileOutput(_ output: AVCaptureFileOutput,
                    didFinishRecordingTo outputFileURL: URL,
                    from connections: [AVCaptureConnection],
                    error: (any Error)?) {
        engine?.finish(error: error, url: outputFileURL)
    }
}

/// Owns the AVCaptureSession off the main actor.
///
/// Session configuration, `startRunning`, and `startRecording` all touch the
/// camera HAL and are flagged by the runtime as potential UI-unresponsiveness
/// hazards on the main thread, so every capture call runs on a private serial
/// queue. The stop transaction spans two hops on that queue: `stop` asks the
/// file output to stop and parks the caller's continuation, and the
/// delegate callback resumes it once AVFoundation has finished writing the
/// file (guaranteeing the .mov is complete before the UI lists it).
///
/// The session is long-lived so a preview layer can attach to it: it runs
/// while the viewfinder is on screen (`startPreview`/`stopPreview`) and
/// while a recording is in progress. The camera input and file output are
/// added once; the microphone is only attached for the duration of a
/// recording, so merely looking at the viewfinder does not turn on the mic.
private nonisolated final class MovieRecorderEngine: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.omlx1.movie.recorder",
                                      qos: .userInitiated)
    /// Read from the main actor only to hand to `AVCaptureVideoPreviewLayer`;
    /// all configuration and start/stop happen on `queue`.
    let session = AVCaptureSession()
    private let fileOutput = AVCaptureMovieFileOutput()
    /// Whether the camera input and file output were added. Only touched on `queue`.
    nonisolated(unsafe) private var isConfigured = false
    /// Microphone input, attached only while recording. Only touched on `queue`.
    nonisolated(unsafe) private var audioInput: AVCaptureDeviceInput?
    /// Whether the viewfinder wants the session running. Only touched on `queue`.
    nonisolated(unsafe) private var previewRequested = false
    /// Strong reference: AVFoundation does not retain the recording delegate.
    nonisolated(unsafe) private var delegate: MovieFileRecorderDelegate?
    /// The continuation parked by `start`, resumed once AVFoundation confirms
    /// that recording actually began (via `didStartRecordingTo`).
    nonisolated(unsafe) private var pendingStart: CheckedContinuation<Void, any Error>?
    /// The continuation parked by `stop`, resumed by the delegate callback.
    nonisolated(unsafe) private var pendingFinish: CheckedContinuation<URL?, any Error>?
    /// Called when a running recording ends without `stop` being asked
    /// (phone call, backgrounding, disk error). Only touched on `queue`.
    nonisolated(unsafe) private var onUnexpectedFinish: (@Sendable (URL?) -> Void)?

    init() {
        // The app audio session is configured explicitly when recording;
        // stop the capture session from reconfiguring it too.
        session.automaticallyConfiguresApplicationAudioSession = false
    }

    func setUnexpectedFinishHandler(_ handler: @escaping @Sendable (URL?) -> Void) {
        queue.async { self.onUnexpectedFinish = handler }
    }

    // MARK: - Session setup (queue only)

    /// Add the camera input and file output, once. On failure the session is
    /// emptied again so a later attempt starts from a clean slate.
    private func configureIfNeeded() throws {
        guard !isConfigured else { return }
        // No startRunning happens inside this transaction, so `defer` is safe.
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        do {
            session.sessionPreset = .high
            guard let camera = AVCaptureDevice.movieCamera,
                  let videoInput = try? AVCaptureDeviceInput(device: camera),
                  session.canAddInput(videoInput) else {
                throw MovieError.configurationFailed
            }
            session.addInput(videoInput)

            guard session.canAddOutput(fileOutput) else {
                throw MovieError.configurationFailed
            }
            session.addOutput(fileOutput)
            isConfigured = true
        } catch {
            session.inputs.forEach { session.removeInput($0) }
            session.outputs.forEach { session.removeOutput($0) }
            throw error
        }
    }

    /// Attach the microphone (optional; some devices lack one) and activate
    /// the app audio session for recording.
    private func attachMicrophone() throws {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        if audioInput == nil,
           let microphone = AVCaptureDevice.default(for: .audio),
           let input = try? AVCaptureDeviceInput(device: microphone),
           session.canAddInput(input) {
            session.addInput(input)
            audioInput = input
        }
        try AudioSessionControl.activate { audio in
            try audio.setCategory(.playAndRecord,
                                  mode: .default,
                                  options: [.defaultToSpeaker])
        }
    }

    /// Undo `attachMicrophone`: detach the mic and release the audio session.
    private func releaseRecordingResources() {
        if let audioInput {
            session.beginConfiguration()
            session.removeInput(audioInput)
            session.commitConfiguration()
            self.audioInput = nil
        }
        AudioSessionControl.deactivate()
    }

    /// Stop the session unless the viewfinder or a recording still needs it.
    private func stopSessionIfIdle() {
        guard !previewRequested,
              !fileOutput.isRecording,
              pendingStart == nil,
              pendingFinish == nil,
              session.isRunning else { return }
        session.stopRunning()
    }

    // MARK: - Preview

    /// Configure (if needed) and start the session for the viewfinder.
    func startPreview() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            queue.async {
                do {
                    try self.configureIfNeeded()
                    self.previewRequested = true
                    if !self.session.isRunning {
                        self.session.startRunning()
                    }
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// The viewfinder went away. The session keeps running if a recording
    /// is in progress; it is then stopped when the recording finishes.
    func stopPreview() {
        queue.async {
            self.previewRequested = false
            self.stopSessionIfIdle()
        }
    }

    // MARK: - Recording

    /// Attach the microphone, activate the audio session, and start
    /// recording to `url`. Runs entirely off-main.
    func start(url: URL, rotationAngle: CGFloat?) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            queue.async {
                do {
                    try self.configureIfNeeded()
                    try self.attachMicrophone()
                } catch {
                    self.releaseRecordingResources()
                    self.stopSessionIfIdle()
                    continuation.resume(throwing: error)
                    return
                }

                // Record upright: the angle is stored in the movie's track
                // matrix, so it matches what the viewfinder showed.
                if let rotationAngle,
                   let connection = self.fileOutput.connection(with: .video),
                   connection.isVideoRotationAngleSupported(rotationAngle) {
                    connection.videoRotationAngle = rotationAngle
                }

                let delegate = MovieFileRecorderDelegate(engine: self)
                self.delegate = delegate

                // Park the continuation BEFORE starting: the delegate's
                // `didStartRecordingTo` callback can arrive as soon as
                // startRecording returns. `startRecording` is asynchronous
                // — the camera is not yet capturing when it returns — so
                // resuming here would let the caller show "recording"
                // state before recording actually began, and a quick stop
                // would race the still-async start and leave the camera
                // running.
                self.pendingStart = continuation

                if !self.session.isRunning {
                    self.session.startRunning()
                }
                self.fileOutput.startRecording(to: url, recordingDelegate: delegate)
            }
        }
    }

    /// Switch the audio session to playback so movies are audible with the
    /// ring/silent switch off. Runs on the recorder queue, so it is ordered
    /// with `start` and cannot overwrite a recording's session category.
    func preparePlayback() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async {
                try? AudioSessionControl.activate { audio in
                    try audio.setCategory(.playback, mode: .moviePlayback)
                }
                continuation.resume()
            }
        }
    }

    /// Release the playback audio session so other apps' audio resumes.
    /// Runs on the recorder queue, so it is ordered after `preparePlayback`
    /// and never deactivates a session a recording just configured.
    func releasePlayback() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async {
                AudioSessionControl.deactivate()
                continuation.resume()
            }
        }
    }

    /// Called by the recording delegate once AVFoundation confirms that
    /// recording began. Resumes the continuation parked by `start`.
    func recordingDidStart() {
        queue.async {
            guard let continuation = self.pendingStart else { return }
            self.pendingStart = nil
            continuation.resume()
        }
    }

    /// Ask the file output to stop recording. The returned continuation
    /// resumes when AVFoundation's delegate callback delivers the finished
    /// file (or immediately, with nil, if nothing is recording).
    func stop() async throws -> URL? {
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL?, any Error>) in
            queue.async {
                guard self.fileOutput.isRecording else {
                    // Recording never actually began (stop raced the
                    // asynchronous startRecording), or nothing was started.
                    // Abort any pending start so the camera does not keep
                    // recording behind the UI, and fail the parked `start`
                    // so the caller never believes a recording exists.
                    if let pending = self.pendingStart {
                        self.pendingStart = nil
                        self.fileOutput.stopRecording()
                        self.delegate = nil
                        self.releaseRecordingResources()
                        self.stopSessionIfIdle()
                        pending.resume(throwing: CancellationError())
                    }
                    continuation.resume(returning: nil)
                    return
                }
                // Park the continuation BEFORE stopping: the delegate callback
                // can arrive as soon as stopRecording returns.
                self.pendingFinish = continuation
                self.fileOutput.stopRecording()
            }
        }
    }

    /// Called by the recording delegate once AVFoundation finished writing
    /// the file. Releases the recording resources (the session itself keeps
    /// running if the viewfinder is still on screen) and resumes the caller.
    func finish(error: (any Error)?, url: URL?) {
        queue.async {
            let continuation = self.pendingFinish
            self.pendingFinish = nil
            // If recording failed to start, AVFoundation skips
            // `didStartRecordingTo` and calls straight through to here, so
            // `start` is still parked. Fail it, or the caller hangs forever.
            let pendingStart = self.pendingStart
            self.pendingStart = nil

            self.delegate = nil
            self.releaseRecordingResources()
            self.stopSessionIfIdle()

            if let pendingStart {
                pendingStart.resume(throwing: error ?? MovieError.configurationFailed)
                return
            }

            guard let continuation else {
                // Nobody asked to stop: the recording was interrupted. The
                // file is usually still playable, so hand back the URL.
                self.onUnexpectedFinish?(url)
                return
            }
            // Some AVFoundation versions report a recording that was stopped
            // cleanly as an error carrying AVErrorRecordingSuccessfullyFinishedKey
            // = true; treat that as success, not failure.
            let finishedOK = (error as NSError?)?
                .userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool ?? false
            if let error, !finishedOK {
                continuation.resume(throwing: error)
            } else if let url {
                continuation.resume(returning: url)
            } else {
                continuation.resume(returning: nil)
            }
        }
    }
}

/// Wraps the capture session with a simple start/stop interface.
///
/// AVFoundation objects are not Sendable, so this type is confined to the
/// main actor; the actual capture work happens on `MovieRecorderEngine`'s
/// private serial queue, keeping all camera-touching calls off the main
/// thread.
@MainActor
final class MovieRecorder {
    private let engine = MovieRecorderEngine()

    /// Tracks device rotation so recordings are saved upright. Created
    /// lazily (and only if a camera exists); it delivers updates on main.
    private lazy var rotationCoordinator: AVCaptureDevice.RotationCoordinator? =
        AVCaptureDevice.movieCamera.map {
            AVCaptureDevice.RotationCoordinator(device: $0, previewLayer: nil)
        }

    /// Called on the main actor when a recording ends on its own, without
    /// `stopRecording()` (phone call, backgrounding, disk error).
    var onUnexpectedStop: ((URL?) -> Void)?

    /// The session a viewfinder's preview layer should display.
    var captureSession: AVCaptureSession { engine.session }

    init() {
        engine.setUnexpectedFinishHandler { [weak self] url in
            Task { @MainActor in
                self?.onUnexpectedStop?(url)
            }
        }
    }

    /// Request camera and microphone permission. Returns whether the camera
    /// was granted; the microphone is optional (movies record silently
    /// without it), but asking here, before the session is built, means the
    /// first recording has sound instead of silently skipping the audio input.
    /// Nonisolated so callers can await it from a detached task.
    nonisolated static func requestPermission() async -> Bool {
        let camera = await AVCaptureDevice.requestAccess(for: .video)
        guard camera else { return false }
        _ = await AVCaptureDevice.requestAccess(for: .audio)
        return true
    }

    /// Request camera permission only, for the viewfinder. The microphone
    /// is asked for when the first recording starts.
    nonisolated static func requestCameraPermission() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .video)
    }

    /// Start the capture session for the viewfinder, off the main thread.
    func startPreview() async throws {
        try await engine.startPreview()
    }

    /// Stop the viewfinder's session (kept running while recording).
    func stopPreview() {
        engine.stopPreview()
    }

    /// Start recording to a new .mov file inside `directory`.
    ///
    /// Async so permission checks, session configuration, and capture start
    /// never block the UI; the session transaction and all capture work run
    /// on the engine queue, entirely off the main thread.
    func startRecording(in directory: URL) async throws -> URL {
        var isDirectory: ObjCBool = false
        if !FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory)
            || !isDirectory.boolValue {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        let url = directory.appendingPathComponent(UUID().uuidString + ".mov")
        let angle = rotationCoordinator?.videoRotationAngleForHorizonLevelCapture

        do {
            // The continuation resumes only after recording actually started
            // on the engine queue, so the caller can safely transition state.
            try await engine.start(url: url, rotationAngle: angle)
            return url
        } catch {
            throw MovieError.configurationFailed
        }
    }

    /// Configure the audio session for movie playback, off the main thread.
    func preparePlayback() async {
        await engine.preparePlayback()
    }

    /// Release the playback audio session, off the main thread, so other
    /// apps' audio is no longer interrupted.
    func releasePlayback() async {
        await engine.releasePlayback()
    }

    /// Stop recording and return the recorded file URL, if any.
    ///
    /// Awaited until AVFoundation reports the file fully written, so the
    /// caller can list it immediately. Errors are reported as nil.
    func stopRecording() async -> URL? {
        do {
            return try await engine.stop()
        } catch {
            return nil
        }
    }
}
