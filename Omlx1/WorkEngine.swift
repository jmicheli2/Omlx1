//
//  WorkEngine.swift
//  Omlx1
//
//  Swift 6 strict-concurrency demo:
//  a Sendable value type, a background actor, and a MainActor view model.
//

import Foundation
import SwiftUI

/// A value that safely crosses actor boundaries because it is `Sendable`.
struct WorkReport: Sendable {
    let completed: Int
    let startedAt: Date
    let finishedAt: Date
}

/// Pure concurrency: all mutable state lives inside the actor,
/// so it is protected from data races by construction.
actor WorkEngine {
    private(set) var completed = 0

    /// Simulates off-main-actor work and returns a Sendable result.
    ///
    /// Cancellation-honest: `checkCancellation()` and `Task.sleep` both
    /// throw `CancellationError` when the enclosing task is cancelled,
    /// so a cancelled batch surfaces as a throw instead of being swallowed.
    /// `progress` is a Sendable closure that safely crosses back out of
    /// the actor so the UI can observe the running count live.
    func runBatch(size: Int,
                  progress: @escaping @Sendable (Int) async -> Void) async throws -> WorkReport {
        let startedAt = Date.now
        completed = 0 // fresh count for this batch — the actor serializes state
        for _ in 0..<size {
            try Task.checkCancellation()
            // Slow enough (~10 s total) that live progress is visible
            // and the Cancel button is comfortably tappable mid-run.
            try await Task.sleep(for: .milliseconds(100))
            completed += 1
            await progress(completed)
        }
        return WorkReport(completed: completed, startedAt: startedAt, finishedAt: .now)
    }
}

/// UI-facing state. SwiftUI only ever touches it from the main actor.
@Observable
final class WorkCoordinator {
    enum Status: Equatable {
        case idle
        case running
        case completed(count: Int)
        case cancelled(count: Int)
    }

    let target = 100

    private let engine = WorkEngine()
    private var batch: Task<Void, Never>?

    private(set) var report: WorkReport?
    private(set) var status: Status = .idle
    private(set) var progressCount = 0

    var isRunning: Bool { status == .running }

    @MainActor
    func start() async {
        guard !isRunning else { return }
        // Reset instantly, without animation: the new batch's first
        // progress update lands ~100 ms later, and an animating reset
        // would be overwritten before the bar ever reached zero.
        report = nil
        progressCount = 0
        status = .running

        // The Task inherits this @MainActor context, so the status
        // assignments below are race-free. The heavy work still hops
        // over to WorkEngine via `await`.
        let batch = Task {
            do {
                // `start()` awaits the task below, so `self` is
                // guaranteed to outlive this closure — a strong capture
                // is safe here.
                let report = try await engine.runBatch(size: target) { count in
                    await MainActor.run { self.progressCount = count }
                }
                self.report = report
                self.status = .completed(count: report.completed)
            } catch {
                // CancellationError raised inside the actor: the batch
                // stopped early, and progressCount holds where it stopped.
                self.status = .cancelled(count: self.progressCount)
            }
        }
        self.batch = batch
        await batch.value
        self.batch = nil
    }

    @MainActor
    func cancel() {
        batch?.cancel()
    }
}
