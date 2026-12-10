//
//  RecordingModel.swift
//  Omlx1
//
//  Observable state machine for the Voice Memos feature.
//

import AVFoundation
import Foundation
import Observation

/// State of the record/play feature.
enum RecordingState: Equatable {
    case idle
    case recording
    case playing(UUID)
}

/// Central state for the Voice Memos screen.
///
/// The model owns the recorder and player wrappers and persists
/// "files-as-data": each memo is an .m4a file in Documents/Recordings
/// and the list is derived by scanning that directory.
@MainActor
@Observable
final class RecordingModel {
    private(set) var recordings: [Recording] = []
    private(set) var state: RecordingState = .idle

    /// Set when microphone permission is denied, to drive an alert.
    var permissionDenied = false

    /// Elapsed recording time while `state == .recording`.
    private(set) var elapsedRecordingTime: TimeInterval = 0

    /// Live microphone level in decibels while recording.
    private(set) var currentLevel: Float = -160

    /// Retained strongly so AVAudioPlayer is not deallocated mid-playback.
    let player = AudioPlayer()
    private let recorder = AudioRecorder()
    private var elapsedTimer: Timer?
    private var levelTimer: Timer?

    var playerIsPlaying: Bool {
        player.isPlaying
    }

    private var recordingsDirectory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("Recordings", isDirectory: true)
    }

    init() {
        player.onFinish = { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                if case .playing = self.state {
                    self.state = .idle
                }
            }
        }
        reload()
    }

    // MARK: - Loading

    /// Rebuild the list by scanning the Recordings directory.
    func reload() {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(at: recordingsDirectory,
                                                     includingPropertiesForKeys: [.creationDateKey],
                                                     options: [.skipsHiddenFiles]) else {
            recordings = []
            return
        }
        recordings = urls
            .filter { $0.pathExtension.lowercased() == "m4a" }
            .map { url in
                let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent) ?? UUID()
                let resource = try? url.resourceValues(forKeys: [.creationDateKey])
                return Recording(id: id,
                                 url: url,
                                 createdAt: resource?.creationDate ?? .distantPast,
                                 duration: duration(of: url))
            }
            .sorted { $0.createdAt > $1.createdAt }
    }

    private func duration(of url: URL) -> TimeInterval {
        let asset = AVURLAsset(url: url)
        return CMTimeGetSeconds(asset.duration)
    }

    // MARK: - Recording

    func toggleRecording() async {
        switch state {
        case .recording:
            finishRecording()
        case .idle:
            await startRecording()
        case .playing:
            break
        }
    }

    private func startRecording() async {
        let granted = await recorder.requestPermission()
        guard granted else {
            permissionDenied = true
            return
        }
        permissionDenied = false
        do {
            _ = try recorder.startRecording(in: recordingsDirectory)
            state = .recording
            elapsedRecordingTime = 0
            startElapsedTimer()
            startLevelTimer()
        } catch {
            permissionDenied = true
        }
    }

    private func finishRecording() {
        elapsedTimer?.invalidate()
        levelTimer?.invalidate()
        elapsedTimer = nil
        levelTimer = nil
        if let url = recorder.stopRecording() {
            _ = url
            reload()
        }
        state = .idle
    }

    private func startElapsedTimer() {
        let start = Date()
        elapsedTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.state == .recording else { return }
                self.elapsedRecordingTime = Date().timeIntervalSince(start)
            }
        }
    }

    private func startLevelTimer() {
        levelTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.state == .recording else { return }
                self.currentLevel = self.recorder.currentLevel()
            }
        }
    }

    // MARK: - Playback

    /// Play a recording; tapping the currently playing one stops it.
    func play(_ recording: Recording) {
        if case .playing(let id) = state, id == recording.id {
            player.stop()
            state = .idle
            return
        }
        if state == .recording { return }
        do {
            try player.play(url: recording.url)
            state = .playing(recording.id)
        } catch {
            state = .idle
        }
    }

    func stopPlayback() {
        player.stop()
        state = .idle
    }

    // MARK: - Deletion

    func delete(_ recording: Recording) {
        if state == .recording { return }
        if case .playing(let id) = state, id == recording.id {
            stopPlayback()
        }
        try? FileManager.default.removeItem(at: recording.url)
        reload()
    }
}
