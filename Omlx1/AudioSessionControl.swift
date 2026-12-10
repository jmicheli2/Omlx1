//
//  AudioSessionControl.swift
//  Omlx1
//
//  Helpers for configuring and activating the audio session.
//
//  The runtime diagnostic "This method can lead to UI unresponsiveness if
//  called on the main thread" fires for ANY main-thread audio session call:
//  the synchronous `setActive`, and the native async `activate(options:)`
//  wrapper as well (its body still executes the underlying session call on
//  the caller's thread before handing work to the media server).
//
//  These helpers are therefore synchronous and MUST only be called from a
//  background queue — the recorder and player engine queues call them as
//  part of their start/stop transactions, so the media server is never
//  touched from the main thread.
//

import AVFoundation

/// Pure session helpers; no main-actor isolation so they can be called
/// from the engine queues.
nonisolated enum AudioSessionControl {
    /// Apply a session configuration and activate the session.
    /// Must be called off the main thread.
    nonisolated static func activate(_ configure: (AVAudioSession) throws -> Void) throws {
        let session = AVAudioSession.sharedInstance()
        try configure(session)
        try session.setActive(true, options: .notifyOthersOnDeactivation)
    }

    /// Deactivate the session. Must be called off the main thread.
    nonisolated static func deactivate() {
        try? AVAudioSession.sharedInstance().setActive(false,
                                                       options: .notifyOthersOnDeactivation)
    }
}
