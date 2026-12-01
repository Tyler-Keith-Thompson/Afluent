//
//  Timeout.swift
//
//
//  Created by Tyler Thompson on 10/27/23.
//

import Foundation

extension Workers {
    @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, visionOS 1.0, *)
    struct Timeout<Upstream: AsynchronousUnitOfWork, Success: Sendable, C: Clock>:
        AsynchronousUnitOfWork
    where Upstream.Success == Success {
        let state = TaskState<Success>()
        let upstream: Upstream
        let customError: Error?
        let clock: C
        let limit: Limit
        let tolerance: C.Duration?

        /// When the work times out: a duration after it starts, or a fixed instant on the clock.
        enum Limit {
            case after(C.Duration)
            case at(C.Instant)
        }

        init(
            upstream: Upstream, customError: Error?, clock: C, limit: Limit,
            tolerance: C.Duration?
        ) {
            self.upstream = upstream
            self.customError = customError
            self.clock = clock
            self.limit = limit
            self.tolerance = tolerance
        }

        func _operation() async throws -> AsynchronousOperation<Success> {
            AsynchronousOperation {
                let start = clock.now
                let deadline = limit.deadline(from: start)
                let timedOut = customError ?? TimeoutError.timedOut(duration: limit.duration(from: start))
                // A fixed deadline already passed fails before the upstream starts, rather than racing it. A relative
                // timeout keeps racing, as it always has, even for a zero or negative duration.
                if case .at = limit, deadline <= start { throw timedOut }
                return try await Race {
                    try await clock.sleep(until: deadline, tolerance: tolerance)
                    throw timedOut
                } against: {
                    try await upstream.execute()
                }
            }
        }
    }
}

@available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, visionOS 1.0, *)
extension Workers.Timeout.Limit {
    fileprivate func deadline(from start: C.Instant) -> C.Instant {
        switch self {
            case .after(let duration): return start.advanced(by: duration)
            case .at(let instant): return instant
        }
    }

    /// The time the work was allowed, reported in `TimeoutError.timedOut`.
    fileprivate func duration(from start: C.Instant) -> C.Duration {
        switch self {
            case .after(let duration): return duration
            case .at(let instant): return start.duration(to: instant)
        }
    }
}

extension AsynchronousUnitOfWork {
    /// Adds a timeout to this unit of work, cancelling it if it does not complete within the specified duration.
    ///
    /// ## Example
    /// ```swift
    /// try await DeferredTask { try await fetchData() }
    ///     .timeout(.seconds(5))
    ///     .execute()
    /// // Throws TimeoutError.timedOut if more than 5 seconds elapse
    /// ```
    ///
    /// - Parameter duration: The maximum allowed time for the operation (as a `Duration`).
    /// - Parameter customError: Optional error to throw if a timeout occurs. Defaults to `TimeoutError.timedOut`.
    /// - Returns: An `AsynchronousUnitOfWork` that throws if the duration is exceeded.
    /// - Throws: `TimeoutError` if the duration elapses before completion.
    ///
    /// - Note: On WASI, a sleep on a real clock (`ContinuousClock`, `SuspendingClock`) holds the one thread
    ///   until its deadline, even when other work is ready, and cancelling it doesn't end it sooner. So the
    ///   timeout waits out its whole duration and can fire before work that would finish sooner has run. A
    ///   test clock is unaffected.
    ///
    /// - Note: On an existential `any AsynchronousUnitOfWork<Success>`, the result is an existential
    ///   too, which can't be returned from `flatMap` or passed to anything that takes a concrete unit
    ///   of work. Call ``AsynchronousUnitOfWork/eraseToAnyUnitOfWork()`` first, or wrap the work in
    ///   `DeferredTask { try await work.execute() }`.
    @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, visionOS 1.0, *)
    public func timeout(_ duration: Duration, customError: Error? = nil)
        -> some AsynchronousUnitOfWork<Success>
    {
        Workers.Timeout(
            upstream: self, customError: customError, clock: SuspendingClock(), limit: .after(duration),
            tolerance: nil)
    }

    /// Adds a timeout to this unit of work, cancelling it if it does not complete in time, measured against the given clock.
    ///
    /// ## Example
    /// ```swift
    /// let clock = SuspendingClock()
    /// try await DeferredTask { try await fetchData() }
    ///     .timeout(.seconds(2), clock: clock, tolerance: .milliseconds(100))
    ///     .execute()
    /// ```
    ///
    /// - Parameter duration: The maximum allowed time for the operation (as a `Clock.Duration`).
    /// - Parameter clock: The clock used to measure timeouts (defaults to `SuspendingClock()`).
    /// - Parameter tolerance: Optional tolerance for the delay (defaults to `nil`).
    /// - Parameter customError: Optional error to throw if a timeout occurs. Defaults to `TimeoutError.timedOut`.
    /// - Returns: An `AsynchronousUnitOfWork` that throws if the duration is exceeded.
    /// - Throws: `TimeoutError` if the duration elapses before completion.
    ///
    /// - Note: On WASI, a sleep on a real clock (`ContinuousClock`, `SuspendingClock`) holds the one thread
    ///   until its deadline, even when other work is ready, and cancelling it doesn't end it sooner. So the
    ///   timeout waits out its whole duration and can fire before work that would finish sooner has run. A
    ///   test clock is unaffected.
    ///
    /// - Note: On an existential `any AsynchronousUnitOfWork<Success>`, the result is an existential
    ///   too, which can't be returned from `flatMap` or passed to anything that takes a concrete unit
    ///   of work. Call ``AsynchronousUnitOfWork/eraseToAnyUnitOfWork()`` first, or wrap the work in
    ///   `DeferredTask { try await work.execute() }`.
    @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, visionOS 1.0, *)
    public func timeout<C: Clock>(
        _ duration: C.Duration, clock: C, tolerance: C.Duration? = nil, customError: Error? = nil
    ) -> some AsynchronousUnitOfWork<Success> {
        Workers.Timeout(
            upstream: self, customError: customError, clock: clock, limit: .after(duration),
            tolerance: tolerance)
    }

    /// Adds a deadline to this unit of work, cancelling it if it does not complete before the clock reaches the given
    /// instant.
    ///
    /// The deadline is fixed when you build the operator, not when the work starts, so it doesn't move with
    /// scheduling: a test can advance a test clock to the deadline whether or not the timer has started sleeping.
    /// A deadline that has already passed when the work starts fails at once, without starting the upstream.
    ///
    /// ## Example
    /// ```swift
    /// let clock = ContinuousClock()
    /// let deadline = clock.now.advanced(by: .seconds(5))
    /// let profile = try await DeferredTask { try await fetchProfile() }
    ///     .timeout(until: deadline, clock: clock)
    ///     .execute()
    /// // Throws TimeoutError.timedOut if the clock passes the deadline first
    /// ```
    ///
    /// - Parameter deadline: The instant on `clock` by which the work must complete.
    /// - Parameter clock: The clock the deadline is measured on.
    /// - Parameter tolerance: Optional tolerance for the timer's sleep (defaults to `nil`).
    /// - Parameter customError: Optional error to throw if the deadline passes. Defaults to `TimeoutError.timedOut`,
    ///   whose duration is the time from when the work started to the deadline.
    /// - Returns: An `AsynchronousUnitOfWork` that throws if the deadline passes before the work completes.
    /// - Throws: `TimeoutError` (or `customError`) if the deadline passes first; otherwise whatever the upstream throws.
    ///
    /// - Note: On WASI, a sleep on a real clock (`ContinuousClock`, `SuspendingClock`) holds the one thread
    ///   until its deadline, even when other work is ready, and cancelling it doesn't end it sooner. A test clock
    ///   is unaffected.
    @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, visionOS 1.0, *)
    public func timeout<C: Clock>(
        until deadline: C.Instant, clock: C, tolerance: C.Duration? = nil, customError: Error? = nil
    ) -> some AsynchronousUnitOfWork<Success> {
        Workers.Timeout(
            upstream: self, customError: customError, clock: clock, limit: .at(deadline),
            tolerance: tolerance)
    }
}

