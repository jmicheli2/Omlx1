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

/// Wraps AVAudioRecorder with a simple start/stop interface.
///
/// AVFoundation objects are not Sendable, so this type is confined to the
/// main actor, matching the rest of the app's UI-facing state.
@MainActor
final class AudioRecorder {
    private var recorder: AVAudioRecorder?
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
    func startRecording(in directory: URL) throws -> URL {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        let url = directory.appendingPathComponent(UUID().uuidString + ".m4a")
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 128_000,
        ]

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
            try session.setActive(true)

            let newRecorder = try AVAudioRecorder(url: url, settings: settings)
            newRecorder.isMeteringEnabled = true
            newRecorder.prepareToRecord()
            guard newRecorder.record() else {
                throw RecordingError.configurationFailed
            }
            recorder = newRecorder
            currentURL = url
            return url
        } catch {
            throw RecordingError.configurationFailed
        }
    }

    /// Stop recording and return the recorded file URL, if any.
    func stopRecording() -> URL? {
        recorder?.stop()
        let url = currentURL
        currentURL = nil
        recorder = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        return url
    }

    /// Current microphone level in decibels (for a live UI meter).
    func currentLevel() -> Float {
        guard let recorder else { return -160 }
        recorder.updateMeters()
        return recorder.averagePower(forChannel: 0)
    }
}
