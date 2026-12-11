//
//  RecordingRow.swift
//  Omlx1
//
//  A single memo row: play/stop toggle, name, duration, share/delete menu.
//

import SwiftUI

/// Compact list row with a circular SF Symbol icon, matching the
/// sidebar's row style (tinted icon + title/caption).
struct RecordingRow: View {
    let recording: Recording
    let isPlaying: Bool
    let onPlay: () -> Void
    let onDelete: () -> Void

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

            Menu {
                ShareLink(item: recording.url)
                Button(role: .destructive, action: onDelete) {
                    Label("Delete", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            .accessibilityLabel("More options")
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
                     onPlay: {},
                     onDelete: {})
    }
}
