//
//  RecordingRow.swift
//  Omlx1
//
//  A single memo row: play/stop toggle, name, duration, share.
//  Deleting is done by swiping the row (the list's `onDelete`).
//

import SwiftUI

/// Compact list row with a circular SF Symbol icon, matching the
/// sidebar's row style (tinted icon + title/caption).
struct RecordingRow: View {
    let recording: Recording
    let isPlaying: Bool
    let onPlay: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onPlay) {
                Image(systemName: isPlaying ? "stop.circle.fill" : "play.circle.fill")
                    .font(.title2)
                    .foregroundStyle(isPlaying ? Color.red : Color.accentColor)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isPlaying ? "Stop playback" : "Play recording")

            VStack(alignment: .leading, spacing: 2) {
                Text(recording.displayName)
                Text(recording.formattedDuration)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            ShareLink(item: recording.url) {
                Image(systemName: "square.and.arrow.up")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Share recording")
        }
        .padding(.vertical, 2)
    }
}

#Preview {
    List {
        RecordingRow(recording: Recording(id: UUID(),
                                          url: URL(fileURLWithPath: "/tmp/x.m4a"),
                                          createdAt: .now,
                                          duration: 75),
                     isPlaying: false,
                     onPlay: {})
    }
}
