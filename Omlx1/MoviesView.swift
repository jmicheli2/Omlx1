//
//  MoviesView.swift
//  Omlx1
//
//  Movies: record video from the camera, play back and delete movies.
//

import AVKit
import SwiftUI

/// Self-contained Movies demo, reachable from the app sidebar.
struct MoviesView: View {
    @State private var model = MovieModel()

    var body: some View {
        List {
            Section {
                recordButton
            }

            Section("Movies") {
                if model.movies.isEmpty && model.state != .recording {
                    Text("No movies yet. Tap the button to record one.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(model.movies) { movie in
                        if model.state == .playing(movie.id) {
                            playingRow(movie)
                        } else {
                            MovieRow(movie: movie,
                                     isPlaying: false,
                                     onPlay: { model.play(movie) },
                                     onDelete: { Task { await model.delete(movie) } })
                        }
                    }
                    .onDelete { indexes in
                        Task {
                            for index in indexes {
                                await model.delete(model.movies[index])
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Movies")
        .toolbar {
            if case .recording = model.state {
                ToolbarItem(placement: .status) {
                    Text(elapsedText)
                        .monospacedDigit()
                        .foregroundStyle(.red)
                }
            }
        }
        .alert("Camera Access", isPresented: $model.permissionDenied) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Enable camera access for Omlx1 in Settings to record movies.")
        }
    }

    /// Row being played: metadata on top, inline video player below.
    private func playingRow(_ movie: Movie) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            MovieRow(movie: movie,
                     isPlaying: true,
                     onPlay: { model.stopPlayback() },
                     onDelete: { Task { await model.delete(movie) } })
            VideoPlayer(player: model.player)
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 12))
        }
        .padding(.vertical, 4)
        .listRowBackground(Color.clear)
    }

    /// Compact list row with a circular SF Symbol icon, matching the
    /// sidebar's row style (tinted icon + title/caption).
    private var recordButton: some View {
        Button {
            model.toggleRecording()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: model.state == .recording ? "stop.circle.fill" : "video.circle.fill")
                    .font(.title2)
                    .foregroundStyle(model.state == .recording ? .red : .orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.state == .recording ? "Stop Recording" : "Record a Movie")
                    Text(model.state == .recording ? "Tap to stop and save" : "Tap to start recording")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
        .disabled(isPlaying)
    }

    /// Elapsed recording time as mm:ss for the toolbar.
    private var elapsedText: String {
        let total = Int(model.elapsedRecordingTime)
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    private var isPlaying: Bool {
        if case .playing = model.state { return true }
        return false
    }
}

#Preview {
    NavigationStack {
        MoviesView()
    }
}
