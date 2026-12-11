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
                if model.movies.isEmpty && model.state == .idle {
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
                        // Map indexes to model objects before awaiting, so a
                        // mutation during the delete cannot shift the array.
                        let toDelete = indexes.map { model.movies[$0] }
                        Task {
                            for movie in toDelete {
                                await model.delete(movie)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Movies")
        .task { await model.reload() }
        .onDisappear { Task { await model.stopAll() } }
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
        .alert("Recording Failed", isPresented: $model.setupFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("The camera could not be set up. Try again, or restart the app.")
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

    /// Record/stop button, disabled while the recorder transitions (so a
    /// double-tap cannot start two recordings) and during playback.
    private var recordButton: some View {
        Button {
            model.toggleRecording()
        } label: {
            if model.state == .recording {
                Label(stopTitle, systemImage: "stop.circle.fill")
                    .foregroundStyle(.red)
            } else {
                Label("Record a movie", systemImage: "video.badge.plus")
            }
        }
        .buttonStyle(.borderedProminent)
        .tint(model.state == .recording ? .secondary : .accentColor)
        .disabled(model.state != .idle && model.state != .recording)
    }

    private var stopTitle: String {
        "Stop (\(elapsedText))"
    }

    /// Elapsed recording time as mm:ss.
    private var elapsedText: String {
        Duration.seconds(Int(model.elapsedRecordingTime))
            .formatted(.time(pattern: .minuteSecond(padMinuteToLength: 2)))
    }
}

#Preview {
    NavigationStack {
        MoviesView()
    }
}
