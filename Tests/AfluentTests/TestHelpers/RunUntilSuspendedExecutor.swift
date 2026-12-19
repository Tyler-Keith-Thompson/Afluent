//
//  RunUntilSuspendedExecutor.swift
//  Afluent
//

import Synchronization

/// A task executor that holds its jobs until the test runs them, so the test knows when every task on it waits.
///
/// Start tasks on it with `Task(executorPreference:)` or `execute(executorPreference:)`, then call
/// ``runUntilSuspended()``. A task prefers its executor for its nonisolated code and for the default actors it
/// calls, so once no job is left each of those tasks has finished or is suspended waiting for something outside
/// the executor. A `Task { }` those tasks start runs elsewhere, so it isn't covered.
@available(macOS 15.0, iOS 18.0, watchOS 11.0, tvOS 18.0, visionOS 2.0, *)
final class RunUntilSuspendedExecutor: TaskExecutor, Sendable {
    /// The jobs held, oldest first; `nil` once ``runUntilSuspended()`` has run them all.
    private let held = Mutex<[UnownedJob]?>([])

    func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        let isHeld = held.withLock { held in
            held?.append(job)
            return held != nil
        }
        if !isHeld { globalConcurrentExecutor.enqueue(job) }
    }

    /// Runs the held jobs, and the ones they enqueue, on the calling thread until none is left. Jobs enqueued
    /// afterwards go to the global executor, so a task that is resumed later carries on by itself.
    func runUntilSuspended() {
        while let job = held.withLock({ held -> UnownedJob? in
            guard held?.isEmpty == false else {
                held = nil
                return nil
            }
            return held?.removeFirst()
        }) {
            job.runSynchronously(on: asUnownedTaskExecutor())
        }
    }
}
