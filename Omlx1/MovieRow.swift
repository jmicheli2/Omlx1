//
//  MovieRow.swift
//  Omlx1
//
//  A single movie row: name, duration, play/stop toggle, share, delete.
//

import SwiftUI

struct MovieRow: View {
    let movie: Movie
    let isPlaying: Bool
    let onPlay: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(movie.displayName)
                    .font(.body)
                Text(movie.formattedDuration)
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
            .accessibilityLabel(isPlaying ? "Stop playback" : "Play movie")
            ShareLink(item: movie.url) {
                Image(systemName: "square.and.arrow.up")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Share movie")
            Button(role: .destructive, action: onDelete) {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Delete movie")
        }
        .padding(.vertical, 4)
    }
}

#Preview {
    List {
        MovieRow(movie: Movie(id: UUID(),
                              url: URL(fileURLWithPath: "/tmp/x.mov"),
                              createdAt: .now,
                              duration: 75),
                 isPlaying: false,
                 onPlay: {},
                 onDelete: {})
    }
}
