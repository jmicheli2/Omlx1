//
//  MovieRow.swift
//  Omlx1
//
//  A single movie row: play button, name, duration, on-device analysis,
//  share. Deleting is done by swiping the row (the list's `onDelete`).
//

import SwiftUI

struct MovieRow: View {
    let movie: Movie
    /// Stored on-device analysis, if one exists.
    var analysis: VideoAnalysis?
    /// Whether FoundationModels is currently analyzing this movie.
    var isAnalyzing: Bool = false
    /// Why the last analysis attempt failed, if it did.
    var analysisFailure: String?
    /// Whether the analysis text is currently shown for this movie.
    var isAnalysisExpanded: Bool = false
    let onPlay: () -> Void
    let onToggleAnalysis: () -> Void

    var body: some View {
        // Same layout as `RecordingRow`: play on the left, actions on the
        // right, with the analysis result shown under the title.
        VStack(alignment: .leading, spacing: 6) {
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

                toggleButton

                ShareLink(item: movie.url) {
                    Image(systemName: "square.and.arrow.up")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Share movie")
            }

            if isAnalysisExpanded {
                analysisSection
            }
        }
        .padding(.vertical, 2)
    }

    /// Sparkles button that toggles the analysis text; tapping it while
    /// collapsed also starts analysis if none is stored yet.
    private var toggleButton: some View {
        Button(action: onToggleAnalysis) {
            Image(systemName: "sparkles")
                .foregroundStyle(isAnalysisExpanded ? Color.accentColor : Color.primary)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(isAnalysisExpanded
                          ? "Hide analysis"
                          : (analysis == nil ? "Analyze movie" : "Show analysis"))
    }

    /// Pending spinner, failure message, or the analysis summary below the row.
    @ViewBuilder
    private var analysisSection: some View {
        if isAnalyzing {
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.small)
                Text("Analyzing on device…")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } else if let analysisFailure {
            Text(analysisFailure)
                .font(.footnote)
                .foregroundStyle(.red)
        } else if let analysis {
            VStack(alignment: .leading, spacing: 2) {
                if let summary = analysis.summary {
                    Text(summary)
                        .font(.subheadline)
                }
                ForEach(analysis.observations ?? [], id: \.self) { observation in
                    Text(observation)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        } else {
            Text("No analysis yet.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}

#Preview {
    List {
        MovieRow(movie: Movie(id: UUID(),
                              url: URL(fileURLWithPath: "/tmp/x.mov"),
                              createdAt: .now,
                              duration: 75),
                 analysis: VideoAnalysis(summary: "A dog running on a beach.",
                                         observations: ["A golden retriever", "Ocean in the background"],
                                         setting: "Sandy beach next to the ocean.",
                                         mood: "Playful",
                                         timeOfDay: "Afternoon",
                                         hasPeople: true),
                 isAnalysisExpanded: true,
                 onPlay: {},
                 onToggleAnalysis: {})
    }
}
