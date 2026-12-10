//
//  AudioPlayer.swift
//  Omlx1
//
//  Thin wrapper around AVAudioPlayer.
//

import AVFoundation
import Foundation

/// Wraps AVAudioPlayer with start/stop playback.
///
/// AVAudioPlayer is retained by this class, but the owning model must
/// outlive playback so the player is not deallocated mid-playback.
@MainActor
final class AudioPlayer: NSObject, AVAudioPlayerDelegate {
    private var player: AVAudioPlayer?

    /// Called on the main actor when playback finishes naturally.
    var onFinish: (@MainActor () -> Void)?

    var isPlaying: Bool {
        player?.isPlaying ?? false
    }

    func play(url: URL) throws {
        stop()
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .default)
        try session.setActive(true)
        let newPlayer = try AVAudioPlayer(contentsOf: url)
        newPlayer.delegate = self
        newPlayer.prepareToPlay()
        guard newPlayer.play() else {
            throw RecordingError.configurationFailed
        }
        player = newPlayer
    }

    func stop() {
        player?.stop()
        player = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // MARK: - AVAudioPlayerDelegate

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            self.player = nil
            self.onFinish?()
        }
    }
}
