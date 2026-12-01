//
//  ExponentialBackoffSchedule.swift
//  Afluent
//

import Foundation

/// The waits of an exponential backoff as a value: an initial delay, multiplied after each retry,
/// up to a maximum delay.
///
/// A schedule says how long to wait before a given retry. It doesn't sleep, read a clock or count
/// retries: the caller keeps the retry number, so callers sharing one schedule never affect each
/// other. ``ExponentialBackoffStrategy`` waits the same
/// delays when it is made with
/// ``ExponentialBackoffStrategy/init(initialDelay:multiplier:maxCount:maxDelay:jitter:)``.
///
/// Retry `n` waits `min(initialDelay × multiplierⁿ, maxDelay)`, counting from `0`.
///
/// Each wait is worked out through `Double`, so it is `initialDelay × multiplierⁿ` only to
/// within `Double`'s rounding, about one part in 2⁵³. With a multiplier of `2`, an `initialDelay`
/// and a `maxDelay` that are whole numbers of milliseconds under 295 seconds give exact waits. The
/// same rounding can make the cap take effect one step early: when `maxDelay` is within a rounding
/// of the next wait, that retry waits `maxDelay`, longer than the exact wait by up to about one
/// part in 2⁵³ of it, an error that grows with the wait.
///
/// ## Example
/// ```swift
/// // Reconnects after the interval the server asked for, doubling up to a minute, with jitter.
/// let schedule = try ExponentialBackoffSchedule(
///     initialDelay: serverRetryInterval, multiplier: 2, maxDelay: .seconds(60))
/// let jitter = BackoffJitter.equal()
/// var retry: UInt = 0
/// while !Task.isCancelled {
///     do {
///         try await connect()
///         retry = 0
///     } catch {
///         try await clock.sleep(for: jitter.jittered(schedule.delay(forRetry: retry)))
///         retry += 1
///     }
/// }
/// ```
@available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, *)
public struct ExponentialBackoffSchedule: Sendable, Hashable {
    /// The wait before the first retry.
    public let initialDelay: Duration
    /// How much longer each wait is than the one before.
    public let multiplier: Double
    /// The longest wait.
    public let maxDelay: Duration

    /// The error a schedule's initializer throws for an argument out of range.
    public enum InvalidArgument: Error, Hashable {
        /// `initialDelay` is negative.
        case negativeInitialDelay
        /// `multiplier` is below `1` or isn't finite.
        case invalidMultiplier
        /// `maxDelay` is negative.
        case negativeMaxDelay
    }

    /// Creates a schedule that waits an initial delay, then multiplies it after each retry, up to a
    /// maximum delay.
    ///
    /// - Parameters:
    ///   - initialDelay: The wait before the first retry. It may exceed `maxDelay`, which caps it.
    ///   - multiplier: How much longer each wait is than the one before. Defaults to `2`.
    ///   - maxDelay: The longest wait. Defaults to `Int.max` seconds.
    /// - Throws: ``InvalidArgument/negativeInitialDelay``, ``InvalidArgument/invalidMultiplier`` or
    ///   ``InvalidArgument/negativeMaxDelay`` when that argument is out of range.
    public init(
        initialDelay: Duration, multiplier: Double = 2, maxDelay: Duration = .seconds(Int.max)
    ) throws(InvalidArgument) {
        guard initialDelay >= .zero else { throw .negativeInitialDelay }
        guard multiplier.isFinite, multiplier >= 1 else { throw .invalidMultiplier }
        guard maxDelay >= .zero else { throw .negativeMaxDelay }
        self.init(unchecked: initialDelay, multiplier: multiplier, maxDelay: maxDelay)
    }

    /// A schedule whose arguments aren't checked, for ``ExponentialBackoffStrategy``, whose
    /// initializer can't throw and which checks them before its first wait instead.
    init(unchecked initialDelay: Duration, multiplier: Double, maxDelay: Duration) {
        self.initialDelay = initialDelay
        self.multiplier = multiplier
        self.maxDelay = maxDelay
    }

    /// The wait before a retry: `min(initialDelay × multiplierʳᵉᵗʳʸ, maxDelay)`.
    ///
    /// The product is worked out through `Double`, so it is exact only to within `Double`'s
    /// rounding; the type's overview says when that matters.
    ///
    /// - Parameter retry: How many retries came before this one, so `0` is the first retry.
    /// - Returns: The wait, never more than ``maxDelay``.
    /// - Complexity: O(1).
    public func delay(forRetry retry: UInt) -> Duration {
        guard initialDelay > .zero, initialDelay < maxDelay else { return min(initialDelay, maxDelay) }
        let growth = pow(multiplier, Double(retry))
        // No growth (the first retry, or a multiplier of 1) is the initial delay exactly. Checked
        // before the ratio below, which rounds to 1 for two long, close delays, and before a
        // product, which goes through `Double` and rounds a delay longer than 2⁵³ attoseconds.
        guard growth > 1 else { return initialDelay }
        // Comparing the growth with the room left, rather than multiplying first, keeps a product
        // past `Duration`'s range from ever being formed; an infinite power counts as past it.
        guard growth < maxDelay / initialDelay else { return maxDelay }
        // `min` absorbs the rounding of a product that lands a hair past `maxDelay`.
        return min(initialDelay * growth, maxDelay)
    }
}

