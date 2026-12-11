//
//  MovieModel.swift
//  Omlx1
//
//  Observable state machine for the Movies feature.
//

import AVFoundation
import Foundation
import Observation

/// State of the movie record/play feature.
enum MovieState: Equatable {
    case idle
    case starting
    case recording
    case stopping
    case playing(UUID)
}

/// Central state for the Movies screen.
///
/// The model owns the recorder wrapper and the AVPlayer, and persists
/// "files-as-data": each movie is a .mov file in Documents/Movies
/// and the list is derived by scanning that directory.
@MainActor
@Observable
final class MovieModel {
    private(set) var movies: [Movie] = []
    private(set) var state: MovieState = .idle

    /// Set when camera permission is denied, to drive an alert.
    var permissionDenied = false

    /// Set when recording could not be set up for a reason other than
    /// permission (e.g. configuration failure), to drive a separate alert.
    var setupFailed = false

    /// Elapsed recording time while `state == .recording`.
    private(set) var elapsedRecordingTime: TimeInterval = 0

    /// Shared player hosted by the inline `VideoPlayer` in the list.
    let player = AVPlayer()

    private let recorder = MovieRecorder()
    private let moviesDirectory: URL = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        return docs.appendingPathComponent("Movies", isDirectory: true)
    }()

    /// Elapsed-time ticker for the recording screen; a `Task` loop so
    /// cancellation is structured and no run-loop scheduling is needed.
    private var timerTask: Task<Void, Never>?

    /// Set by `stopAll()` while a recording is still starting, so it is
    /// stopped as soon as it begins instead of running with no screen.
    private var stopWhenStarted = false

    /// Bumped on every `reload()`; a scan that finishes after a newer one
    /// started is discarded so it cannot overwrite a fresher list.
    private var reloadGeneration = 0

    /// Token for the end-of-playback observer of the item currently being
    /// played. Registered per item in `play(_:)`, so only that item's
    /// notification can drive the state back to idle. The closure captures
    /// `self` weakly, so a model that goes away mid-playback leaves at
    /// worst a no-op token; no deinit cleanup is needed.
    private var playbackObserver: NSObjectProtocol?

    init() {
        recorder.onUnexpectedStop = { [weak self] _ in
            self?.recordingEndedUnexpectedly()
        }
    }

    // MARK: - List management

    /// Rebuild the list by scanning the Movies directory. Called from the
    /// view's `.task` rather than `init`, so creating a model is cheap.
    func reload() async {
        reloadGeneration += 1
        let generation = reloadGeneration
        let directory = moviesDirectory
        let urls: [URL] = await Task.detached(priority: .userInitiated) {
            let contents = (try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.creationDateKey]
            )) ?? []
            return contents.filter { $0.pathExtension.lowercased() == "mov" || $0.pathExtension.lowercased() == "mp4" }
        }.value

        let sorted = urls.sorted { a, b in
            let dateA = (try? a.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            let dateB = (try? b.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            return dateA > dateB
        }

        var built: [Movie] = []
        for url in sorted {
            let created = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
            let duration = await Self.duration(of: url)
            // Reuse the UUID encoded in the filename so identity is stable
            // across reloads; fall back to a fresh UUID for older files.
            let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent) ?? UUID()
            built.append(Movie(id: id, url: url, createdAt: created, duration: duration))
        }
        guard generation == reloadGeneration else { return }
        movies = built
    }

    /// Read a movie's duration off its asset, off the main actor.
    private static func duration(of url: URL) async -> TimeInterval {
        await Task.detached(priority: .userInitiated) {
            let asset = AVURLAsset(url: url)
            guard let duration = try? await asset.load(.duration) else { return 0 }
            return CMTimeGetSeconds(duration)
        }.value
    }

    // MARK: - Recording

    /// Toggle recording: starts if idle, stops if recording.
    ///
    /// The state flips to `.starting`/`.stopping` synchronously before any
    /// Task is spawned, so a double-tap during the async transition is
    /// ignored instead of starting a second recording.
    func toggleRecording() {
        switch state {
        case .idle:
            state = .starting
            // Reset here, not in startRecording(): a stopAll() that runs
            // before the Task below starts must not have its flag cleared.
            stopWhenStarted = false
            Task {
                await startRecording()
            }
        case .recording:
            state = .stopping
            Task {
                await finishRecording()
            }
        case .starting, .stopping, .playing:
            break
        }
    }

    /// Stop whatever is running: an in-progress recording is saved and
    /// playback is stopped. Called when the screen goes away so the camera
    /// or video does not keep running without controls on screen.
    func stopAll() async {
        switch state {
        case .recording:
            state = .stopping
            await finishRecording()
        case .starting:
            stopWhenStarted = true
        case .playing:
            stopPlayback()
        case .idle, .stopping:
            break
        }
    }

    private func startRecording() async {
        permissionDenied = false

        let granted = await Task.detached(priority: .userInitiated) {
            await MovieRecorder.requestPermission()
        }.value

        guard granted else {
            permissionDenied = true
            state = .idle
            return
        }

        do {
            _ = try await recorder.startRecording(in: moviesDirectory)
            if stopWhenStarted {
                stopWhenStarted = false
                state = .stopping
                await finishRecording()
                return
            }
            state = .recording
            elapsedRecordingTime = 0
            startTimer()
        } catch {
            setupFailed = true
            state = .idle
        }
    }

    private func finishRecording() async {
        stopTimer()
        // Rescan rather than insert locally: reload() supersedes any scan
        // still in flight, so the new movie cannot be dropped by a stale one.
        if await recorder.stopRecording() != nil {
            await reload()
        }
        state = .idle
    }

    /// The recorder stopped on its own (phone call, backgrounding, disk
    /// error). Drop out of the recording state and list whatever was saved.
    /// Only a `.recording` state is reset: if a stop is already in flight,
    /// `finishRecording()` owns the transition to idle.
    private func recordingEndedUnexpectedly() {
        guard state == .recording else { return }
        stopTimer()
        state = .idle
        Task { await reload() }
    }

    private func startTimer() {
        timerTask?.cancel()
        let start = Date()
        timerTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, self.state == .recording else { return }
                self.elapsedRecordingTime = Date().timeIntervalSince(start)
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    private func stopTimer() {
        timerTask?.cancel()
        timerTask = nil
    }

    // MARK: - Playback

    /// Toggle playback: starts if idle/playing another movie, stops if playing this one.
    func play(_ movie: Movie) {
        guard state != .recording,
              state != .starting,
              state != .stopping else { return }

        if case .playing(let id) = state, id == movie.id {
            stopPlayback()
            return
        }

        player.pause()
        removePlaybackObserver()
        let item = AVPlayerItem(url: movie.url)
        // End-of-playback notification drives the state back to idle,
        // but only for the item actually being played.
        playbackObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handlePlaybackFinished()
            }
        }
        player.replaceCurrentItem(with: item)
        state = .playing(movie.id)
        // AVPlayer defaults to .soloAmbient, which the silent switch mutes;
        // set .playback first, then start unless playback was stopped meanwhile.
        Task {
            await recorder.preparePlayback()
            guard state == .playing(movie.id) else { return }
            player.play()
        }
    }

    func stopPlayback() {
        removePlaybackObserver()
        player.pause()
        player.replaceCurrentItem(with: nil)
        state = .idle
    }

    private func handlePlaybackFinished() {
        // Same teardown as stopping playback by hand; keep one code path.
        stopPlayback()
    }

    /// Remove the current item's end-of-playback observer, if any.
    private func removePlaybackObserver() {
        if let playbackObserver {
            NotificationCenter.default.removeObserver(playbackObserver)
            self.playbackObserver = nil
        }
    }

    // MARK: - Deletion

    func delete(_ movie: Movie) async {
        switch state {
        case .recording, .starting, .stopping:
            return
        case .idle, .playing:
            break
        }
        if case .playing(let id) = state, id == movie.id {
            stopPlayback()
        }
        try? FileManager.default.removeItem(at: movie.url)
        await reload()
    }
}
