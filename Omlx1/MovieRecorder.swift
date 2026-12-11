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
private nonisolated final class MovieRecorderEngine: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.omlx1.movie.recorder",
                                      qos: .userInitiated)
    nonisolated(unsafe) private var session: AVCaptureSession?
    nonisolated(unsafe) private var fileOutput: AVCaptureMovieFileOutput?
    /// Strong reference: AVFoundation does not retain the recording delegate.
    nonisolated(unsafe) private var delegate: MovieFileRecorderDelegate?
    /// The continuation parked by `start`, resumed once AVFoundation confirms
    /// that recording actually began (via `didStartRecordingTo`).
    nonisolated(unsafe) private var pendingStart: CheckedContinuation<Void, any Error>?
    /// The continuation parked by `stop`, resumed by the delegate callback.
    nonisolated(unsafe) private var pendingFinish: CheckedContinuation<URL?, any Error>?

    /// Configure the session, activate the audio session, and start recording
    /// to `url`. Runs entirely off-main.
    func start(url: URL) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            queue.async {
                do {
                    let session = AVCaptureSession()
                    let fileOutput = AVCaptureMovieFileOutput()

                    // The configuration transaction must be fully committed
                    // BEFORE startRunning: AVCaptureSession traps if it is
                    // started between beginConfiguration and commitConfiguration.
                    // A `defer` cannot be used here, because it would only run
                    // after startRunning — hence the explicit commit on both
                    // the success and failure paths.
                    session.beginConfiguration()
                    do {
                        session.sessionPreset = .high

                        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera,
                                                                   for: .video,
                                                                   position: .back),
                              let videoInput = try? AVCaptureDeviceInput(device: camera),
                              session.canAddInput(videoInput) else {
                            throw MovieError.configurationFailed
                        }
                        session.addInput(videoInput)

                        // Microphone is optional; some simulators/devices lack one.
                        if let microphone = AVCaptureDevice.default(for: .audio),
                           let audioInput = try? AVCaptureDeviceInput(device: microphone),
                           session.canAddInput(audioInput) {
                            session.addInput(audioInput)
                        }

                        guard session.canAddOutput(fileOutput) else {
                            throw MovieError.configurationFailed
                        }
                        session.addOutput(fileOutput)

                        try AudioSessionControl.activate { audio in
                            try audio.setCategory(.playAndRecord,
                                                  mode: .default,
                                                  options: [.defaultToSpeaker])
                        }
                        session.commitConfiguration()
                    } catch {
                        session.commitConfiguration()
                        throw error
                    }

                    let delegate = MovieFileRecorderDelegate(engine: self)
                    self.session = session
                    self.fileOutput = fileOutput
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

                    session.startRunning()
                    fileOutput.startRecording(to: url, recordingDelegate: delegate)
                } catch {
                    continuation.resume(throwing: error)
                }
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
                guard let output = self.fileOutput else {
                    continuation.resume(returning: nil)
                    return
                }
                guard output.isRecording else {
                    // Recording never actually began (stop raced the
                    // asynchronous startRecording). Tear the session down so
                    // the camera does not keep recording behind the UI, and
                    // fail the parked `start` so the caller never believes a
                    // recording exists.
                    let pending = self.pendingStart
                    self.pendingStart = nil
                    self.session?.stopRunning()
                    self.session = nil
                    self.fileOutput = nil
                    self.delegate = nil
                    AudioSessionControl.deactivate()
                    pending?.resume(throwing: CancellationError())
                    continuation.resume(returning: nil)
                    return
                }
                // Park the continuation BEFORE stopping: the delegate callback
                // can arrive as soon as stopRecording returns.
                self.pendingFinish = continuation
                output.stopRecording()
            }
        }
    }

    /// Called by the recording delegate once AVFoundation finished writing
    /// the file. Tears down the session and resumes the parked caller.
    func finish(error: (any Error)?, url: URL?) {
        queue.async {
            let continuation = self.pendingFinish
            self.pendingFinish = nil

            self.session?.stopRunning()
            self.session = nil
            self.fileOutput = nil
            self.delegate = nil
            AudioSessionControl.deactivate()

            guard let continuation else { return }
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

    /// Request camera permission. Nonisolated so callers can await it from
    /// a detached task.
    nonisolated static func requestPermission() async -> Bool {
        await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            AVCaptureDevice.requestAccess(for: .video) { granted in
                continuation.resume(returning: granted)
            }
        }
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

        do {
            // The continuation resumes only after recording actually started
            // on the engine queue, so the caller can safely transition state.
            try await engine.start(url: url)
            return url
        } catch {
            throw MovieError.configurationFailed
        }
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
