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
                    .listRowInsets(EdgeInsets())
            }

            Section("Memories") {
                if model.recordings.isEmpty && model.state != .recording {
                    Text("No recordings yet. Tap the button to record one.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(model.recordings) { recording in
                        RecordingRow(recording: recording,
                                     isPlaying: model.state == .playing(recording.id),
                                     onPlay: { model.play(recording) },
                                     onDelete: { model.delete(recording) })
                    }
                    .onDelete { indexes in
                        for index in indexes {
                            model.delete(model.recordings[index])
                        }
                    }
                }
            }
        }
        .navigationTitle("Voice Memos")
        .toolbar {
            if case .recording = model.state {
                ToolbarItem(placement: .status) {
                    Text(model.elapsedRecordingTime, format: .time(pattern: .minuteSecond))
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

    private var recordButton: some View {
        Button {
            Task { await model.toggleRecording() }
        } label: {
            VStack(spacing: 12) {
                Image(systemName: model.state == .recording ? "stop.circle.fill" : "mic.circle.fill")
                    .font(.system(size: 64))
                    .foregroundStyle(model.state == .recording ? .red : .blue)
                Text(model.state == .recording ? "Stop" : "Record")
                    .font(.headline)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
        }
        .buttonStyle(.plain)
        .disabled(ifPlaying: model.state)
    }

    private func ifPlaying(_ state: RecordingState) -> Bool {
        if case .playing = state { return true }
        return false
    }
}

#Preview {
    NavigationStack {
        VoiceMemosView()
    }
}
