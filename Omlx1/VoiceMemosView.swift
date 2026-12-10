//
//  VoiceMemosView.swift
//  Omlx1
//
//  Voice Memos: record audio from the microphone, play back and delete memos.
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
                if model.recordings.isEmpty && model.state != .recording {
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
                        Task {
                            for index in indexes {
                                await model.delete(model.recordings[index])
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Voice Memos")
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
    }

    /// Compact list row with a circular SF Symbol icon, matching the
    /// sidebar's row style (tinted icon + title/caption).
    private var recordButton: some View {
        Button {
            Task { await model.toggleRecording() }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: model.state == .recording ? "stop.circle.fill" : "mic.circle.fill")
                    .font(.title2)
                    .foregroundStyle(model.state == .recording ? .red : .blue)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.state == .recording ? "Stop Recording" : "Record a Memo")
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
        VoiceMemosView()
    }
}
