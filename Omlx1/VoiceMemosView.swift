//
//  VoiceMemosView.swift
//  Omlx1
//
//  Voice Memos: record audio, play back, delete, and share recordings.
//  A standalone demo reachable from the app sidebar, kept separate from
//  the main document experience.
//

import SwiftUI

/// Self-contained Voice Memos demo, reachable from the app sidebar.
struct VoiceMemosView: View {
    @State private var model = RecordingModel()

    var body: some View {
        List {
            Section {
                recordButton
            }

            Section("Recordings") {
                if model.recordings.isEmpty && model.state == .idle {
                    Text("No recordings yet. Tap the button to record one.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(model.recordings) { recording in
                        RecordingRow(recording: recording,
                                     isPlaying: model.state == .playing(recording.id),
                                     onPlay: { Task { await model.play(recording) } },
                                     onDelete: { Task { await model.delete(recording) } })
                    }
                    .onDelete { indexes in
                        // Map indexes to model objects before awaiting, so a
                        // mutation during the delete cannot shift the array.
                        let toDelete = indexes.map { model.recordings[$0] }
                        Task {
                            for recording in toDelete {
                                await model.delete(recording)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Voice Memos")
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
        .alert("Microphone Access", isPresented: $model.permissionDenied) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Enable microphone access for Omlx1 in Settings to record.")
        }
        .alert("Recording Failed", isPresented: $model.setupFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("The microphone could not be set up. Try again, or restart the app.")
        }
    }

    /// Record/stop button, disabled while the recorder transitions (so a
    /// double-tap cannot start two recordings) and during playback.
    private var recordButton: some View {
        Button {
            Task { await model.toggleRecording() }
        } label: {
            if case .recording = model.state {
                Label(stopTitle, systemImage: "stop.circle.fill")
                    .foregroundStyle(.red)
            } else {
                Label("New Voice Memo", systemImage: "mic.circle.fill")
            }
        }
        .buttonStyle(.borderedProminent)
        .tint(model.state == .recording ? .secondary : Color.pink)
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
        VoiceMemosView()
    }
}
