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
            Section("Recordings") {
                if model.recordings.isEmpty && model.state == .idle {
                    Text("No recordings yet. Tap + to record one.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(model.recordings) { recording in
                        RecordingRow(recording: recording,
                                     isPlaying: model.state == .playing(recording.id),
                                     onPlay: { Task { await model.play(recording) } })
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
            // Hidden while recording: the panel below owns the stop button,
            // so there is a single, obvious control.
            if !isRecordingActive {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task { await model.toggleRecording() }
                    } label: {
                        Label("New Voice Memo", systemImage: "plus")
                    }
                    .disabled(model.state != .idle)
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if isRecordingActive {
                recordingPanel
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: isRecordingActive)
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

    /// True from the moment recording is requested until it is saved.
    private var isRecordingActive: Bool {
        switch model.state {
        case .starting, .recording, .stopping:
            return true
        case .idle, .playing:
            return false
        }
    }

    /// Status line in the panel, following the recorder's state.
    private var panelTitle: String {
        switch model.state {
        case .starting: return "Starting…"
        case .stopping: return "Saving…"
        default: return "Recording"
        }
    }

    /// Bottom panel shown while recording: a pulsing red dot with status,
    /// a large timer, and a big stop button.
    private var recordingPanel: some View {
        let isRecording = model.state == .recording
        return VStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "circle.fill")
                    .foregroundStyle(.red)
                    .symbolEffect(.pulse, isActive: isRecording)
                    .accessibilityHidden(true)
                Text(panelTitle)
                    .font(.headline)
                    .foregroundStyle(.red)
            }

            Text(elapsedText)
                .font(.system(size: 44, weight: .light, design: .rounded))
                .monospacedDigit()
                .accessibilityLabel("Elapsed time \(elapsedText)")

            levelMeter
                .accessibilityLabel("Microphone level")

            Button {
                Task { await model.toggleRecording() }
            } label: {
                ZStack {
                    Circle()
                        .strokeBorder(.secondary, lineWidth: 4)
                        .frame(width: 72, height: 72)
                    RoundedRectangle(cornerRadius: 6)
                        .fill(.red)
                        .frame(width: 28, height: 28)
                }
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Stop Recording")
            // Only stoppable once recording has actually begun, so a
            // double-tap cannot race the asynchronous start.
            .disabled(!isRecording)
            .opacity(isRecording ? 1 : 0.4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
        .background(.regularMaterial)
        .accessibilityElement(children: .contain)
    }

    /// Microphone level as a 0…1 bar fill, driven by the model's meter.
    /// The raw level is dBFS with a silence floor around -160, but real
    /// speech and music live between roughly -60 and 0 dB, so anything
    /// below that floor reads as silence and the usable range is
    /// compressed across the full width of the bar.
    private var levelProgress: Double {
        let floor: Float = -60
        guard model.currentLevel > floor else { return 0 }
        return min(1, Double((model.currentLevel - floor) / -floor))
    }

    /// Horizontal capsule meter that tracks the live input level. The
    /// short animation smooths the timer's 10 Hz updates into a glide.
    private var levelMeter: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.quaternary)
                Capsule()
                    .fill(.red.gradient)
                    .frame(width: geo.size.width * levelProgress)
            }
        }
        .frame(height: 6)
        .frame(maxWidth: 220)
        .animation(.linear(duration: 0.1), value: levelProgress)
    }

    /// Elapsed recording time as mm:ss.
    /// Shows 00:00 while starting, since the model only resets the time
    /// once recording has begun.
    private var elapsedText: String {
        let seconds = model.state == .starting ? 0 : Int(model.elapsedRecordingTime)
        return Duration.seconds(seconds)
            .formatted(.time(pattern: .minuteSecond(padMinuteToLength: 2)))
    }
}

#Preview {
    NavigationStack {
        VoiceMemosView()
    }
}
