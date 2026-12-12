//
//  MovieRow.swift
//  Omlx1
//
//  A single movie row: play button, name, duration, share.
//  Deleting is done by swiping the row (the list's `onDelete`).
//

import SwiftUI

struct MovieRow: View {
    let movie: Movie
    let onPlay: () -> Void

    var body: some View {
        // Same layout as `RecordingRow`: play on the left, share on the right.
        HStack(spacing: 12) {
            Button(action: onPlay) {
                Image(systemName: "play.circle.fill")
                    .font(.title2)
                    .foregroundStyle(Color.accentColor)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Play movie")

            VStack(alignment: .leading, spacing: 2) {
                Text(movie.displayName)
                Text(movie.formattedDuration)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            ShareLink(item: movie.url) {
                Image(systemName: "square.and.arrow.up")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Share movie")
        }
        .padding(.vertical, 2)
    }
}

#Preview {
    List {
        MovieRow(movie: Movie(id: UUID(),
                              url: URL(fileURLWithPath: "/tmp/x.mov"),
                              createdAt: .now,
                              duration: 75),
                 onPlay: {})
    }
}
