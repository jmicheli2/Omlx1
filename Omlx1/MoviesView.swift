//
//  MoviesView.swift
//  Omlx1
//
//  Movies: record video from the camera, play back and delete movies.
//
//  The list is the base screen. Recording and playback each take over the
//  whole screen in a full-screen cover, and return to the list when done.
//

import AVKit
import SwiftUI

/// Self-contained Movies demo, reachable from the app sidebar.
struct MoviesView: View {
    @State private var model = MovieModel()

    var body: some View {
        List {
            Section("Movies") {
                if model.movies.isEmpty {
                    Text("No movies yet. Tap + to record one.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(model.movies) { movie in
                        MovieRow(movie: movie,
                                 analysis: model.analyses[movie.id],
                                 isAnalyzing: model.isAnalyzing(movie),
                                 analysisFailure: model.analysisFailures[movie.id],
                                 isAnalysisExpanded: model.expandedAnalysisIDs.contains(movie.id),
                                 onPlay: { model.play(movie) },
                                 onToggleAnalysis: { model.toggleAnalysis(movie) })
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
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    model.openCamera()
                } label: {
                    Label("Record a Movie", systemImage: "plus")
                }
                .disabled(model.state != .idle)
            }
        }
        .task { await model.reload() }
        .onDisappear {
            // Presenting a full-screen cover also makes the list disappear;
            // only stop everything when the user actually left the screen.
            guard !model.isCameraPresented, !model.isPlaying else { return }
            Task { await model.stopAll() }
        }
        .fullScreenCover(isPresented: cameraPresented) {
            MovieCameraView(model: model)
        }
        .fullScreenCover(isPresented: playerPresented) {
            MoviePlayerView(model: model)
        }
    }

    /// Drives the camera cover from the model; dismissing closes the camera.
    private var cameraPresented: Binding<Bool> {
        Binding(
            get: { model.isCameraPresented },
            set: { presented in
                if !presented { Task { await model.closeCamera() } }
            }
        )
    }

    /// Drives the player cover from the model; dismissing stops playback.
    private var playerPresented: Binding<Bool> {
        Binding(
            get: { model.isPlaying },
            set: { presented in
                if !presented { model.stopPlayback() }
            }
        )
    }
}

/// Full-screen camera: live viewfinder, shutter button, and elapsed time.
private struct MovieCameraView: View {
    let model: MovieModel

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if model.previewStatus == .running || model.state == .recording {
                CameraPreview(session: model.captureSession)
                    .ignoresSafeArea()
                    .accessibilityLabel("Camera viewfinder")
            } else if model.previewStatus == .unavailable {
                Label("Camera unavailable", systemImage: "video.slash")
                    .foregroundStyle(.white.opacity(0.7))
            }

            VStack {
                topBar
                Spacer()
                shutterButton
                    .padding(.bottom, 24)
            }
            .padding()
        }
        .statusBarHidden()
        .task { await model.showPreview() }
        .onDisappear { model.hidePreview() }
        .alert("Camera Access", isPresented: Bindable(model).permissionDenied) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Enable camera access for Omlx1 in Settings to record movies.")
        }
        .alert("Recording Failed", isPresented: Bindable(model).setupFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("The camera could not be set up. Try again, or restart the app.")
        }
    }

    private var topBar: some View {
        HStack {
            Button {
                Task { await model.closeCamera() }
            } label: {
                Image(systemName: "xmark")
                    .font(.title3.bold())
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(.black.opacity(0.4), in: Circle())
            }
            .accessibilityLabel(model.state == .recording ? "Stop and close" : "Close camera")
            .disabled(model.state == .stopping)

            Spacer()

            if model.state == .recording {
                Text(elapsedText)
                    .monospacedDigit()
                    .font(.headline)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(.red, in: Capsule())
            }

            Spacer()

            // Balances the close button so the timer stays centered.
            Color.clear.frame(width: 44, height: 44)
        }
    }

    /// Camera-style shutter: a red dot to start, a red square to stop.
    /// Disabled while the recorder transitions, so a double-tap cannot
    /// start two recordings.
    private var shutterButton: some View {
        let isRecording = model.state == .recording
        return Button {
            model.toggleRecording()
        } label: {
            ZStack {
                Circle()
                    .strokeBorder(.white, lineWidth: 5)
                    .frame(width: 78, height: 78)
                RoundedRectangle(cornerRadius: isRecording ? 6 : 30)
                    .fill(.red)
                    .frame(width: isRecording ? 30 : 60, height: isRecording ? 30 : 60)
                    .animation(.easeInOut(duration: 0.2), value: isRecording)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isRecording ? "Stop recording" : "Start recording")
        .disabled(model.state == .starting
                  || model.state == .stopping
                  || model.previewStatus == .unavailable)
    }

    /// Elapsed recording time as mm:ss.
    private var elapsedText: String {
        Duration.seconds(Int(model.elapsedRecordingTime))
            .formatted(.time(pattern: .minuteSecond(padMinuteToLength: 2)))
    }
}

/// Full-screen player for the movie being played.
private struct MoviePlayerView: View {
    let model: MovieModel

    var body: some View {
        // Done sits in its own bar above the video, inset from the top, so
        // it neither hugs the screen edge nor overlaps the player's own
        // top controls (Picture in Picture, volume).
        VStack(spacing: 0) {
            HStack {
                Button("Done") {
                    model.stopPlayback()
                }
                .buttonStyle(.borderedProminent)
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 8)

            VideoPlayer(player: model.player)
                .ignoresSafeArea(edges: .bottom)
        }
        .background(Color.black.ignoresSafeArea())
    }
}

#Preview {
    NavigationStack {
        MoviesView()
    }
}
