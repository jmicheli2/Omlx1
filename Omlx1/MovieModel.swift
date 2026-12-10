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
    case recording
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

    /// Elapsed recording time while `state == .recording`.
    private(set) var elapsedRecordingTime: TimeInterval = 0

    /// Shared player hosted by the inline `VideoPlayer` in the list.
    let player = AVPlayer()

    private let recorder = MovieRecorder()
    private let moviesDirectory: URL = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        return docs.appendingPathComponent("Movies", isDirectory: true)
    }()

    private var timer: Timer?

    init() {
        // End-of-playback notification drives the state back to idle.
        NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handlePlaybackFinished()
            }
        }
        Task {
            await reload()
        }
    }

    // MARK: - List management

    /// Rebuild the list by scanning the Movies directory.
    func reload() async {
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
            built.append(Movie(id: UUID(), url: url, createdAt: created, duration: duration))
        }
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
    func toggleRecording() {
        switch state {
        case .idle:
            Task {
                await startRecording()
            }
        case .recording:
            Task {
                await finishRecording()
            }
        case .playing:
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
            return
        }

        do {
            _ = try await recorder.startRecording(in: moviesDirectory)
            state = .recording
            elapsedRecordingTime = 0
            startTimer()
        } catch {
            permissionDenied = true
        }
    }

    private func finishRecording() async {
        stopTimer()
        guard let url = await recorder.stopRecording() else {
            state = .idle
            return
        }
        state = .idle
        let duration = await Self.duration(of: url)
        let movie = Movie(id: UUID(), url: url, createdAt: Date(), duration: duration)
        movies.insert(movie, at: 0)
    }

    private func startTimer() {
        timer?.invalidate()
        let start = Date()
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.elapsedRecordingTime = Date().timeIntervalSince(start)
            }
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    // MARK: - Playback

    /// Toggle playback: starts if idle/playing another movie, stops if playing this one.
    func play(_ movie: Movie) {
        guard state != .recording else { return }

        if case .playing(let id) = state, id == movie.id {
            stopPlayback()
            return
        }

        player.pause()
        player.replaceCurrentItem(with: AVPlayerItem(url: movie.url))
        player.play()
        state = .playing(movie.id)
    }

    func stopPlayback() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        state = .idle
    }

    private func handlePlaybackFinished() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        state = .idle
    }

    // MARK: - Deletion

    func delete(_ movie: Movie) async {
        if case .playing(let id) = state, id == movie.id {
            stopPlayback()
        }
        try? FileManager.default.removeItem(at: movie.url)
        movies.removeAll { $0.id == movie.id }
    }
}
