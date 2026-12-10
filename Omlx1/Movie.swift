//
//  Movie.swift
//  Omlx1
//
//  Value type describing one recorded movie stored in Documents/Movies.
//

import Foundation

/// Metadata for a single movie stored on disk.
struct Movie: Identifiable, Hashable, Sendable {
    let id: UUID
    /// Absolute URL of the .mov file.
    let url: URL
    let createdAt: Date
    /// Duration in seconds, read back from the file when the list loads.
    let duration: TimeInterval

    /// Pretty name for the file: "Movie Dec 6, 2026 at 14:03".
    var displayName: String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return "Movie \(formatter.string(from: createdAt))"
    }

    var formattedDuration: String {
        let minutes = Int(duration) / 60
        let seconds = Int(duration) % 60
        return String(format: "%d:%02d", minutes, seconds)
    }
}