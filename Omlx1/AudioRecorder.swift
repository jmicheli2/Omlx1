//
//  AudioRecorder.swift
//  Omlx1
//
//  Thin wrapper around AVAudioRecorder.
//

import AVFoundation
import Foundation

/// Errors surfaced by the recording feature.
enum RecordingError: LocalizedError {
    case permissionDenied
    case configurationFailed

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "Microphone access was denied. Enable it in Settings."
        case .configurationFailed:
            return "Could not configure the audio recorder."
        }
    }
}

/// Sendable box for AVFoundation setting dictionaries, which use `[String: Any]`
/// and are therefore not Sendable. The dictionary is immutable and never
/// mutated after creation, so it is safe to share across isolation domains.
/// Values are stored as `any Sendable` so the dictionary itself is Sendable.
private struct RecorderSettings: @unchecked Sendable {
    let raw: [String: any Sendable]
}

/// Owns the AVAudioRecorder instance off the main actor.
///
/// Every AVAudioRecorder entry point that touches the audio HAL
/// (`prepareToRecord`, `record`, `updateMeters`, metering reads) is flagged
/// by the runtime as a potential UI-unresponsiveness hazard when called on
/// the main thread, and AVFoundation exposes no async replacements. All of
/// those calls therefore run on a private serial queue, serialized so the
/// recorder always sees start/stop/level operations in order.
private final class RecorderEngine: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.omlx1.audio.recorder",
                                      qos: .userInitiated)
    nonisolated(unsafe) private var recorder: AVAudioRecorder?

    /// Configure and activate the session, then create, configure, and start
    /// the recorder. Runs entirely off-main: creating an AVAudioRecorder
    /// implicitly activates the session, so it must run right after
    /// activation, on the same queue.
    func start(url: URL, settings: RecorderSettings) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            queue.async {
                do {
                    try AudioSessionControl.activate { session in
                        try session.setCategory(.playAndRecord,
                                                mode: .default,
                                                options: [.defaultToSpeaker])
                    }
                    let newRecorder = try AVAudioRecorder(url: url, settings: settings.raw as [String: Any])
                    newRecorder.isMeteringEnabled = true
                    guard newRecorder.prepareToRecord(), newRecorder.record() else {
                        throw RecordingError.configurationFailed
                    }
                    self.recorder = newRecorder
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// Stop recording, release the recorder, and deactivate the session.
    /// Runs entirely off-main.
    func stop() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async {
                self.recorder?.stop()
                self.recorder = nil
                AudioSessionControl.deactivate()
                continuation.resume()
            }
        }
    }

    /// Current microphone level in decibels. Runs entirely off-main.
    func level() async -> Float {
        await withCheckedContinuation { (continuation: CheckedContinuation<Float, Never>) in
            queue.async {
                guard let recorder = self.recorder else {
                    continuation.resume(returning: -160)
                    return
                }
                recorder.updateMeters()
                continuation.resume(returning: recorder.averagePower(forChannel: 0))
            }
        }
    }
}

/// Wraps AVAudioRecorder with a simple start/stop interface.
///
/// AVFoundation objects are not Sendable, so this type is confined to the
/// main actor; the actual recorder work happens on `RecorderEngine`'s
/// private serial queue, keeping all HAL-touching calls off the main thread.
@MainActor
final class AudioRecorder {
    private let engine = RecorderEngine()
    private(set) var currentURL: URL?

    /// Request microphone permission.
    func requestPermission() async -> Bool {
        // AVAudioApplication is iOS 17+; fall back to the legacy API otherwise.
        if #available(iOS 17.0, *) {
            return await AVAudioApplication.requestRecordPermission()
        } else {
            return await withCheckedContinuation { continuation in
                AVAudioApplication.requestRecordPermission { granted in
                    continuation.resume(returning: granted)
                }
            }
        }
    }

    /// Start recording to a new file inside `directory`.
    ///
    /// Async so session setup, activation, and recorder preparation never
    /// block the UI; the session transaction and all recorder work run on
    /// the engine queue, entirely off the main thread.
    func startRecording(in directory: URL) async throws -> URL {
        var isDirectory: ObjCBool = false
        if !FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory)
            || !isDirectory.boolValue {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        let url = directory.appendingPathComponent(UUID().uuidString + ".m4a")
        let settings = RecorderSettings(raw: [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 128_000,
        ])

        do {
            // The continuation resumes only after `record()` succeeded on the
            // engine queue, so the caller can safely transition state here.
            try await engine.start(url: url, settings: settings)
            currentURL = url
            return url
        } catch {
            throw RecordingError.configurationFailed
        }
    }

    /// Stop recording and return the recorded file URL, if any.
    func stopRecording() async -> URL? {
        let url = currentURL
        currentURL = nil
        await engine.stop()
        return url
    }

    /// Current microphone level in decibels (for a live UI meter).
    func currentLevel() async -> Float {
        await engine.level()
    }
}
