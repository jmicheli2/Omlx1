//
//  Recording.swift
//  Omlx1
//
//  Value type describing one recorded memo stored in Documents/Recordings.
//

import Foundation

/// Metadata for a single audio recording stored on disk.
struct Recording: Identifiable, Hashable, Sendable {
    let id: UUID
    /// Absolute URL of the .m4a file.
    let url: URL
    let createdAt: Date
    /// Duration in seconds, read back from the file when the list loads.
    let duration: TimeInterval

    /// Pretty name for the file: "Memo Dec 6, 2026 at 14:03".
    var displayName: String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return "Memo \(formatter.string(from: createdAt))"
    }

    var formattedDuration: String {
        let minutes = Int(duration) / 60
        let seconds = Int(duration) % 60
        return String(format: "%d:%02d", minutes, seconds)
    }
}
