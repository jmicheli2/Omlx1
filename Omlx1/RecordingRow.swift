//
//  RecordingRow.swift
//  Omlx1
//
//  A single memo row: name, duration, play/stop toggle, delete.
//

import SwiftUI

struct RecordingRow: View {
    let recording: Recording
    let isPlaying: Bool
    let onPlay: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(recording.displayName)
                    .font(.body)
                Text(recording.formattedDuration)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(action: onPlay) {
                Image(systemName: isPlaying ? "stop.circle.fill" : "play.circle.fill")
                    .font(.title2)
                    .foregroundStyle(isPlaying ? .red : .blue)
            }
            .buttonStyle(.borderless)
            Button(role: .destructive, action: onDelete) {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 4)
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
