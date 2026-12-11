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
    case starting
    case recording
    case stopping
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

    /// Set when the recorder failed to start for a reason other than
    /// permission denial (e.g. session configuration failure), so the UI
    /// can show an accurate alert instead of blaming permissions.
    var setupFailed = false

    /// Elapsed recording time while `state == .recording`.
    private(set) var elapsedRecordingTime: TimeInterval = 0

    /// Live microphone level in decibels while recording.
    private(set) var currentLevel: Float = -160

    /// Retained strongly so AVAudioPlayer is not deallocated mid-playback.
    let player = AudioPlayer()
    private let recorder = AudioRecorder()
    private var elapsedTimer: Timer?
    private var levelTimer: Timer?

    /// Set by `stopAll()` while a recording is still starting, so it is
    /// stopped as soon as it begins instead of running with no screen.
    private var stopWhenStarted = false

    /// Bumped on every `reload()`; a scan that finishes after a newer one
    /// started is discarded so it cannot overwrite a fresher list.
    private var reloadGeneration = 0

    private let recordingsDirectory: URL = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        return docs.appendingPathComponent("Recordings", isDirectory: true)
    }()

    init() {
        player.onFinish = { [weak self] in
            guard let self else { return }
            if case .playing = self.state {
                self.state = .idle
            }
        }
        recorder.onUnexpectedStop = { [weak self] in
            Task { @MainActor in
                self?.recordingEndedUnexpectedly()
            }
        }
    }

    // MARK: - Loading

    /// Rebuild the list by scanning the Recordings directory. Called from
    /// the view's `.task` rather than `init`, so creating a model is cheap.
    ///
    /// Async because durations are loaded from `AVURLAsset` with
    /// `load(.duration)`; touching `asset.duration` synchronously is
    /// deprecated and can block while metadata is fetched.
    func reload() async {
        reloadGeneration += 1
        let generation = reloadGeneration
        let directory = recordingsDirectory
        // List the directory and read creation dates off the main actor,
        // matching MovieModel.reload().
        let entries: [(url: URL, createdAt: Date)] = await Task.detached(priority: .userInitiated) {
            let urls = (try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.creationDateKey],
                options: [.skipsHiddenFiles]
            )) ?? []
            return urls
                .filter { $0.pathExtension.lowercased() == "m4a" }
                .map { url in
                    let created = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate
                    return (url, created ?? .distantPast)
                }
        }.value
        var loaded: [Recording] = []
        for entry in entries {
            let id = UUID(uuidString: entry.url.deletingPathExtension().lastPathComponent) ?? UUID()
            loaded.append(Recording(id: id,
                                    url: entry.url,
                                    createdAt: entry.createdAt,
                                    duration: await duration(of: entry.url)))
        }
        guard generation == reloadGeneration else { return }
        recordings = loaded.sorted { $0.createdAt > $1.createdAt }
    }

    private func duration(of url: URL) async -> TimeInterval {
        let asset = AVURLAsset(url: url)
        if let seconds = try? await asset.load(.duration) {
            return CMTimeGetSeconds(seconds)
        }
        return 0
    }

    // MARK: - Recording

    /// Toggle recording: starts if idle, stops if recording.
    ///
    /// The state flips to `.starting`/`.stopping` synchronously before the
    /// first await, so a double-tap during the async transition is ignored
    /// instead of starting a second recording.
    func toggleRecording() async {
        switch state {
        case .recording:
            state = .stopping
            await finishRecording()
        case .idle:
            state = .starting
            await startRecording()
        case .starting, .stopping, .playing:
            break
        }
    }

    /// Stop whatever is running: an in-progress recording is saved and
    /// playback is stopped. Called when the screen goes away so nothing
    /// keeps running without controls on screen.
    func stopAll() async {
        switch state {
        case .recording:
            state = .stopping
            await finishRecording()
        case .starting:
            stopWhenStarted = true
        case .playing:
            await stopPlayback()
        case .idle, .stopping:
            break
        }
    }

    private func startRecording() async {
        permissionDenied = false
        stopWhenStarted = false
        let granted = await recorder.requestPermission()
        guard granted else {
            permissionDenied = true
            state = .idle
            return
        }
        do {
            _ = try await recorder.startRecording(in: recordingsDirectory)
            if stopWhenStarted {
                stopWhenStarted = false
                state = .stopping
                await finishRecording()
                return
            }
            state = .recording
            elapsedRecordingTime = 0
            startElapsedTimer()
            startLevelTimer()
        } catch {
            setupFailed = true
            state = .idle
        }
    }

    private func finishRecording() async {
        elapsedTimer?.invalidate()
        levelTimer?.invalidate()
        elapsedTimer = nil
        levelTimer = nil
        if await recorder.stopRecording() != nil {
            await reload()
        }
        state = .idle
    }

    /// Handle the recorder finishing without a user-initiated stop (e.g.
    /// iOS took the audio session away, or the recording hit a hardware
    /// limit). Mirrors MovieModel's `recordingEndedUnexpectedly()`.
    private func recordingEndedUnexpectedly() {
        guard state == .recording else { return }
        elapsedTimer?.invalidate()
        levelTimer?.invalidate()
        elapsedTimer = nil
        levelTimer = nil
        state = .idle
        Task { await reload() }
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
                self.currentLevel = await self.recorder.currentLevel()
            }
        }
    }

    // MARK: - Playback

    /// Play a recording; tapping the currently playing one stops it.
    func play(_ recording: Recording) async {
        if case .playing(let id) = state, id == recording.id {
            await player.stop()
            state = .idle
            return
        }
        switch state {
        case .recording, .starting, .stopping:
            return
        case .idle, .playing:
            break
        }
        // Flip the state before the first await so a double-tap cannot
        // start a second playback, mirroring MovieModel.play(_:).
        state = .playing(recording.id)
        do {
            try await player.play(url: recording.url)
        } catch {
            if case .playing(let id) = state, id == recording.id {
                state = .idle
            }
        }
    }

    func stopPlayback() async {
        await player.stop()
        state = .idle
    }

    // MARK: - Deletion

    func delete(_ recording: Recording) async {
        switch state {
        case .recording, .starting, .stopping:
            return
        case .idle, .playing:
            break
        }
        if case .playing(let id) = state, id == recording.id {
            await stopPlayback()
        }
        try? FileManager.default.removeItem(at: recording.url)
        await reload()
    }
}
