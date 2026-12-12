//
//  VideoAnalyzer.swift
//  Omlx1
//
//  On-device video understanding via FoundationModels' multimodal
//  (image + text) prompting. Keyframes from a movie are attached to a
//  prompt and the system language model answers with a guided JSON
//  structure.
//
//  Requires Apple Intelligence (iPhone 15 Pro or newer on iOS 27).
//  Availability is checked at runtime via SystemLanguageModel.
//

import Foundation
import FoundationModels

/// Structured description of a video, produced by the model.
///
/// Conforms to `Generable` so FoundationModels can fill it in via
/// guided generation. All fields are optional: the model may only
/// answer the questions the keyframes actually support.
@Generable
struct VideoAnalysis: Codable, Equatable, Sendable {
    /// One or two sentences describing what the video shows.
    @Guide(description: "One or two sentences summarizing what the video shows.")
    var summary: String?

    /// Short list of notable things seen, if any.
    @Guide(description: "Up to 5 short bullet points about notable people, objects, actions, places, or text seen.")
    var observations: [String]?

    /// One sentence about the setting or environment.
    @Guide(description: "One sentence describing the setting or environment.")
    var setting: String?

    /// Rough mood or tone of the footage.
    @Guide(description: "One or two words describing the mood or tone of the footage.")
    var mood: String?

    /// Human-readable date, if any text/clock/face in the frames suggests one.
    @Guide(description: "A rough date or time-of-day if any visible clue suggests one; otherwise null.")
    var timeOfDay: String?

    /// Whether the clip appears to show people.
    @Guide(description: "true if people are visible, false otherwise.")
    var hasPeople: Bool?
}

/// Runs on-device video analysis with FoundationModels.
///
/// Each analysis creates its own language-model session, so concurrent
/// analyses don't collide and history from one video never leaks into
/// another's answers.
@MainActor
final class VideoAnalyzer {
    static let shared = VideoAnalyzer()

    private init() {}

    /// Whether the device can run on-device analysis at all.
    static var isAvailable: Bool {
        if case .available = SystemLanguageModel.default.availability { return true }
        return false
    }

    /// Human-readable reason analysis is unavailable, or nil when it is.
    static var unavailabilityReason: String? {
        switch SystemLanguageModel.default.availability {
        case .available:
            return nil
        case .unavailable(let reason):
            switch reason {
            case .deviceNotEligible:
                return "This iPhone doesn't support Apple Intelligence, so on-device video analysis isn't available."
            case .appleIntelligenceNotEnabled:
                return "Turn on Apple Intelligence in Settings → Apple Intelligence & Siri to analyze videos on-device."
            case .modelNotReady:
                return "The on-device model is still downloading. Try again in a few minutes."
            @unknown default:
                return "On-device video analysis isn't available right now."
            }
        }
    }

    /// Extracts keyframes from `url` and asks the model to describe them.
    ///
    /// Throws `ExtractionError` from `VideoKeyframeExtractor` when frame
    /// extraction fails, and FoundationModels errors otherwise.
    func analyze(url: URL) async throws -> VideoAnalysis {
        let frames = try await VideoKeyframeExtractor.extract(from: url)

        let attachments = frames.map { frame in
            Attachment(frame.image)
        }

        let promptText = """
        These images are frames sampled evenly from a short video recording.
        Frame 1 is the earliest moment; frame \(frames.count) is the latest.
        Describe the video as a whole. Be concrete and only state what the
        frames actually show.

        Frames:
        """

        // A fresh session per video: sessions only handle one request at a
        // time, and history must not carry over between analyses (it would
        // leak earlier videos into later answers and eventually overflow
        // the model's context window).
        let session = LanguageModelSession(
            model: SystemLanguageModel.default,
            instructions: Instructions("""
            You are a video-analysis assistant embedded in a camera app. \
            You receive frames sampled from short user-recorded clips and \
            describe them. Answer only from what is visible; never invent \
            details. Keep the summary under 40 words.
            """)
        )

        let response = try await session.respond(generating: VideoAnalysis.self) {
            promptText
            attachments
        }
        return response.content
    }
}
