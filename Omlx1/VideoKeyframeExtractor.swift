//
//  VideoKeyframeExtractor.swift
//  Omlx1
//
//  Pulls a handful of downscaled frames out of a movie file so an
//  on-device model can "see" the video as keyframes.
//

import AVFoundation
import CoreGraphics
import Foundation

/// An extracted frame plus its timestamp in the movie.
struct VideoKeyframe: Identifiable, Sendable {
    let id: Int
    let timestamp: TimeInterval
    let image: CGImage
}

/// Extracts a small number of evenly spaced frames from a movie URL.
///
/// Uses `AVAssetImageGenerator` (hardware-accelerated on iPhone), caps
/// the output size to keep memory small, and returns at most
/// `Self.maxFrames` frames so the on-device model stays within its
/// multimodal context window.
enum VideoKeyframeExtractor {
    /// How many frames to send to the model at most. The Foundation
    /// Models multimodal context comfortably handles ~4-8 images.
    static let maxFrames = 6

    /// The longest edge any extracted frame will have, in pixels.
    /// Keeps token cost and memory bounded on device.
    static let maxDimension = 512

    enum ExtractionError: LocalizedError {
        case assetUnavailable(URL)
        case noFrames

        var errorDescription: String? {
            switch self {
            case .assetUnavailable(let url):
                return "Could not load movie at \(url.path)."
            case .noFrames:
                return "The movie contains no readable frames."
            }
        }
    }

    /// Extracts up to `maxFrames` evenly spaced frames from `url`.
    static func extract(from url: URL) async throws -> [VideoKeyframe] {
        let asset = AVURLAsset(url: url)

        let duration: TimeInterval
        do {
            duration = try await asset.load(.duration).seconds
        } catch {
            throw ExtractionError.assetUnavailable(url)
        }

        guard duration > 0 else { throw ExtractionError.noFrames }

        // Pick frame count based on duration, evenly spread across the clip.
        let count = min(maxFrames, max(1, Int(duration.rounded())))

        // Midpoints of `count` equal segments avoid the very first/last
        // frame (often black) and spread coverage across the whole movie.
        let segment = duration / Double(count)
        let times = (0..<count).map { Double($0) * segment + segment / 2 }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: CGFloat(maxDimension), height: CGFloat(maxDimension))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero

        let frames = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[VideoKeyframe], Error>) in
            let collector = FrameCollector(expectedCount: times.count)
            let requests = times.map { NSValue(time: CMTime(seconds: $0, preferredTimescale: 600)) }

            // The completion handler fires once per requested time,
            // possibly out of order or concurrently; wait for all of them.
            generator.generateCGImagesAsynchronously(forTimes: requests) { requested, image, _, _, error in
                if error == nil, let image {
                    collector.record(requestedTime: requested, image: image)
                }

                if collector.isComplete() {
                    let result = collector.sortedFrames()
                    continuation.resume(
                        with: result.isEmpty
                            ? .failure(ExtractionError.noFrames)
                            : .success(result)
                    )
                }
            }
        }

        return frames
    }
}

/// Collects frame results from `generateCGImagesAsynchronously`'s
/// completion handler, which may fire concurrently and out of order.
/// `nonisolated` so it can be used from that handler under default
/// MainActor isolation.
nonisolated private final class FrameCollector: @unchecked Sendable {
    private let lock = NSLock()
    private let expectedCount: Int
    private var received = 0
    private var frames: [VideoKeyframe] = []

    init(expectedCount: Int) {
        self.expectedCount = expectedCount
    }

    func record(requestedTime: CMTime, image: CGImage) {
        let time = requestedTime.seconds
        lock.lock()
        frames.append(VideoKeyframe(id: frames.count, timestamp: time, image: image))
        lock.unlock()
    }

    /// Returns true once every requested time has been handled.
    func isComplete() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        received += 1
        return received >= expectedCount
    }

    func sortedFrames() -> [VideoKeyframe] {
        lock.lock()
        defer { lock.unlock() }
        return frames
            .sorted { $0.timestamp < $1.timestamp }
            .enumerated()
            .map { index, frame in
                VideoKeyframe(id: index, timestamp: frame.timestamp, image: frame.image)
            }
    }
}
