//
//  AudioPlayer.swift
//  Omlx1
//
//  Thin wrapper around AVAudioPlayer.
//

import AVFoundation
import Foundation

/// Errors surfaced by playback.
enum PlaybackError: LocalizedError {
    case playbackFailed

    var errorDescription: String? {
        switch self {
        case .playbackFailed:
            return "Could not play the recording."
        }
    }
}

/// Owns the AVAudioPlayer instance off the main actor.
///
/// `AVAudioPlayer(contentsOf:)`, `prepareToPlay()`, and `play()`/`stop()`
/// touch the audio HAL and are flagged by the runtime as
/// UI-unresponsiveness hazards on the main thread, with no async
/// replacements available. All of those calls therefore run on a private
/// serial queue, serialized so playback operations always happen in order.
private final class PlayerEngine: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.omlx1.audio.player",
                                      qos: .userInitiated)
    nonisolated(unsafe) private var player: AVAudioPlayer?

    /// Configure and activate the session, then create, prepare, and start
    /// playback. Runs entirely off-main: starting an AVAudioPlayer
    /// implicitly activates the session, so it must run right after
    /// activation, on the same queue.
    func start(url: URL, delegate: AVAudioPlayerDelegate) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            queue.async {
                do {
                    try AudioSessionControl.activate { session in
                        try session.setCategory(.playback, mode: .default)
                    }
                    let newPlayer = try AVAudioPlayer(contentsOf: url)
                    newPlayer.delegate = delegate
                    newPlayer.prepareToPlay()
                    guard newPlayer.play() else {
                        throw PlaybackError.playbackFailed
                    }
                    self.player = newPlayer
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// Stop playback, release the player, and deactivate the session.
    /// Runs entirely off-main.
    func stop() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async {
                self.player?.stop()
                self.player = nil
                AudioSessionControl.deactivate()
                continuation.resume()
            }
        }
    }

    /// If `player` is still the engine's current player, release its
    /// reference and deactivate the session in one atomic queue step.
    /// Returns whether the player was current. Doing the check and the
    /// clear together matters: as two separate steps, a `start` that
    /// replaces the player in between would be killed by the stale
    /// finish callback's `clear`.
    func clearIfCurrent(_ player: AVAudioPlayer) async -> Bool {
        await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            queue.async {
                guard self.player === player else {
                    continuation.resume(returning: false)
                    return
                }
                self.player = nil
                AudioSessionControl.deactivate()
                continuation.resume(returning: true)
            }
        }
    }
}

/// Wraps AVAudioPlayer with start/stop playback.
///
/// AVFoundation objects are not Sendable, so this type is confined to the
/// main actor; the actual player work happens on `PlayerEngine`'s private
/// serial queue, keeping all HAL-touching calls off the main thread.
///
/// AVAudioPlayer is retained by the engine, but the owning model must
/// outlive playback so the player is not deallocated mid-playback.
@MainActor
final class AudioPlayer: NSObject, AVAudioPlayerDelegate {
    private let engine = PlayerEngine()

    /// Cached on the main actor; the engine's player is only touched
    /// on the engine queue, so `isPlaying` cannot read it synchronously.
    private var playing = false

    /// Called on the main actor when playback finishes naturally.
    var onFinish: (@MainActor () -> Void)?

    var isPlaying: Bool {
        playing
    }

    /// Async so session setup, activation, and player preparation never
    /// block the UI; the session transaction and all player work run on
    /// the engine queue, entirely off the main thread.
    func play(url: URL) async throws {
        await stop()

        // The continuation resumes only after `play()` succeeded on the
        // engine queue, so the caller can safely transition state here.
        try await engine.start(url: url, delegate: self)
        playing = true
    }

    func stop() async {
        playing = false
        await engine.stop()
    }

    // MARK: - AVAudioPlayerDelegate

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            // One atomic queue step both checks staleness and clears:
            // checking "is current" and clearing as two steps would let
            // a memo started in between be killed by this stale finish.
            guard await self.engine.clearIfCurrent(player) else { return }
            self.playing = false
            self.onFinish?()
        }
    }
}
