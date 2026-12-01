//
//  BackoffJitter.swift
//  Afluent
//

/// How a wait is randomized, so many clients that started waiting together don't all wake together.
///
/// Jitter takes a nominal wait and picks the wait to use instead. It works on any clock's
/// `Duration`, and the operators that wait take it as a `jitter:` parameter:
/// ``ExponentialBackoffStrategy`` (each backoff delay), ``AsyncSequences/TimerSequence`` (where
/// each tick falls inside its period) and `delay` on units of work and sequences (each wait).
///
/// The kinds follow "Exponential Backoff and Jitter" (AWS Architecture Blog):
/// - ``none``: the nominal wait, exactly.
/// - ``full(using:)``: anywhere from zero up to the nominal wait.
/// - ``equal(using:)``: half the nominal wait, plus anywhere up to the other half.
/// - ``decorrelated(using:)``: at least the nominal wait, and up to three times the previous wait
///   this jitter produced, so the waits spread further apart the longer they go on.
///
/// Each random kind draws from the generator it was given, one value per wait, so a seeded
/// generator makes the waits reproducible.
///
/// ## Sharing
///
/// A jitter value holds its generator by reference, and ``decorrelated(using:)`` also holds the
/// previous wait it produced. Copies of a value share both, and so do the operators it is passed to:
/// - ``full(using:)`` and ``equal(using:)`` keep nothing per operator, so sharing one of them
///   shares only the generator. The operators' waits come from one sequence of draws.
/// - Sharing a ``decorrelated(using:)`` value also shares its previous wait, so each operator's
///   wait grows from whichever operator waited last.
///
/// To give each operator its own jitter that still draws from one generator, make each one with
/// ``sharingGenerator()``, which returns a value of the same kind that draws from the same
/// generator and has no previous wait.
///
/// ## Example
/// ```swift
/// let backoff = ExponentialBackoffStrategy(base: 2, maxDelay: .seconds(60), jitter: .equal())
/// let heartbeat = TimerSequence.publish(every: .seconds(30), jitter: .full())
///
/// let seeded = BackoffJitter.decorrelated(using: Xoshiro256StarStar(seed: 42))
/// let perRequest = (0 ..< 3).map { _ in
///     ExponentialBackoffStrategy(base: 2, maxDelay: .seconds(60), jitter: seeded.sharingGenerator())
/// }
/// ```
@available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, *)
public struct BackoffJitter: Sendable {
    enum Kind: Sendable {
        case full
        case equal
        case decorrelated
    }

    struct State: Sendable {
        let generator: CriticalState<any RandomNumberGenerator & Sendable>
        /// The last wait this jitter produced, for ``BackoffJitter/decorrelated(using:)``.
        let previous: CriticalState<(any DurationProtocol)?>
    }

    /// `nil` for ``none``.
    let kind: Kind?
    let state: State?

    init(kind: Kind, generator: some RandomNumberGenerator & Sendable) {
        self.init(
            kind: kind,
            generator: CriticalState<any RandomNumberGenerator & Sendable>(generator))
    }

    private init(kind: Kind, generator: CriticalState<any RandomNumberGenerator & Sendable>) {
        self.kind = kind
        self.state = State(generator: generator, previous: CriticalState(nil))
    }

    private init() {
        kind = nil
        state = nil
    }

    /// A jitter of the same kind that draws from this jitter's generator, with no previous wait.
    ///
    /// Use it to give each operator its own jitter while all of them draw from one generator,
    /// such as one seeded generator for every request's backoff. Waits drawn through either value
    /// advance the same generator. A decorrelated result keeps its own previous wait, so its first
    /// wait is the nominal one.
    ///
    /// ```swift
    /// let jitter = BackoffJitter.full(using: Xoshiro256StarStar(seed: 42))
    /// let first = ExponentialBackoffStrategy(base: 2, maxDelay: .seconds(60), jitter: jitter.sharingGenerator())
    /// let second = ExponentialBackoffStrategy(base: 2, maxDelay: .seconds(60), jitter: jitter.sharingGenerator())
    /// ```
    ///
    /// - Returns: A new jitter value sharing this one's generator; ``none`` for ``none``.
    public func sharingGenerator() -> BackoffJitter {
        guard let kind, let state else { return .none }
        return BackoffJitter(kind: kind, generator: state.generator)
    }

    /// Waits exactly the nominal wait.
    public static var none: BackoffJitter { BackoffJitter() }

    /// Waits a random duration from zero up to the nominal wait.
    ///
    /// - Parameter generator: The source of randomness. Defaults to the system's generator; pass a
    ///   seeded one to make the waits reproducible.
    /// - Returns: Jitter that spreads each wait over the whole nominal wait: a wait `d` becomes one
    ///   in `0 ..< d`.
    public static func full(
        using generator: some RandomNumberGenerator & Sendable = SystemRandomNumberGenerator()
    ) -> BackoffJitter {
        BackoffJitter(kind: .full, generator: generator)
    }

    /// Waits half the nominal wait plus a random duration up to the other half.
    ///
    /// - Parameter generator: The source of randomness. Defaults to the system's generator; pass a
    ///   seeded one to make the waits reproducible.
    /// - Returns: Jitter that spreads each wait over the upper half of the nominal wait: a wait `d`
    ///   becomes one in `d / 2 ..< d`.
    public static func equal(
        using generator: some RandomNumberGenerator & Sendable = SystemRandomNumberGenerator()
    ) -> BackoffJitter {
        BackoffJitter(kind: .equal, generator: generator)
    }

    /// Waits a random duration from the nominal wait up to three times the previous wait this
    /// jitter produced.
    ///
    /// The first wait, and any wait at least three times the previous one, is exactly the nominal
    /// wait. Each operator bounds it: ``ExponentialBackoffStrategy`` at its `maxDelay`,
    /// `delay` at three times the nominal wait, and ``AsyncSequences/TimerSequence`` at its
    /// interval, which makes a timer tick exactly on schedule. ``ExponentialBackoffStrategy/reset()``
    /// forgets the previous wait.
    ///
    /// - Parameter generator: The source of randomness. Defaults to the system's generator; pass a
    ///   seeded one to make the waits reproducible.
    /// - Returns: Jitter that turns a wait `d` into one in `d ..< max(d, 3 × previous)`, where
    ///   `previous` is the last wait it produced.
    public static func decorrelated(
        using generator: some RandomNumberGenerator & Sendable = SystemRandomNumberGenerator()
    ) -> BackoffJitter {
        BackoffJitter(kind: .decorrelated, generator: generator)
    }

    /// The wait to use in place of `delay`.
    ///
    /// The operators that take a jitter call this for each wait; call it yourself to jitter a wait
    /// you computed, such as one from ``ExponentialBackoffSchedule/delay(forRetry:)``. Each call
    /// draws once from the jitter's generator, and decorrelated jitter remembers the wait it
    /// returned, so calls through copies of one jitter value affect each other.
    ///
    /// ```swift
    /// let jitter = BackoffJitter.full(using: Xoshiro256StarStar(seed: 42))
    /// let wait = jitter.jittered(Duration.seconds(8))  // somewhere in 0 ..< 8 seconds
    /// ```
    ///
    /// Full and equal jitter never exceed `delay`. Decorrelated jitter waits `delay` the first time,
    /// then from `delay` up to three times its last wait, never more than `limit`, or than three
    /// times `delay` when `limit` is `nil`. A `delay` of zero or less is returned unchanged.
    ///
    /// - Parameters:
    ///   - delay: The nominal wait.
    ///   - limit: The longest wait decorrelated jitter may produce, at least `delay`; `nil`, the
    ///     default, for three times `delay`, which is never formed unless the wait is that long.
    ///     Full and equal jitter ignore it.
    /// - Returns: The jittered wait.
    /// - Complexity: O(1): one draw from the generator and at most 32 halvings of `delay`.
    public func jittered<D: DurationProtocol>(_ delay: D, upTo limit: D? = nil) -> D {
        guard let kind, let state, delay > .zero else { return delay }
        // The generator may be shared with other jitter values (sharingGenerator()), so it has a
        // lock of its own; the draw doesn't depend on the previous wait, so it's taken first.
        let draw = state.generator.withCriticalRegion { $0.next() }
        switch kind {
            case .full:
                return Self.fraction(draw, of: delay)
            case .equal:
                let half = delay / 2
                return half + Self.fraction(draw, of: delay - half)
            case .decorrelated:
                return state.previous.withCriticalRegion { last -> D in
                    let wait: D
                    if let previous = last as? D {
                        if let limit = limit.map({ max($0, delay) }) {
                            let ceiling = previous > limit / 3 ? limit : max(delay, previous * 3)
                            wait = delay + Self.fraction(draw, of: ceiling - delay)
                        } else if previous >= delay {
                            // Uniform over [delay, 3 × delay): the top bit picks the half, the
                            // rest a point in it, so 3 × delay is never formed.
                            let upper = draw & (1 << 63) != 0 ? delay : .zero
                            wait = delay + upper + Self.fraction(draw << 1, of: delay)
                        } else {
                            wait = delay + Self.fraction(draw, of: max(delay, previous * 3) - delay)
                        }
                    } else {
                        wait = delay
                    }
                    last = wait
                    return wait
                }
        }
    }

    /// Forgets the previous wait, so the next decorrelated wait starts from the nominal one.
    ///
    /// Full and equal jitter have no previous wait, so this changes nothing for them. Values made
    /// with ``sharingGenerator()`` keep their own previous waits.
    public func reset() {
        state?.previous.withCriticalRegion { $0 = nil }
    }

    /// A point in `[0, duration)` chosen by the top 32 bits of `draw`: each bit picks the lower or
    /// upper part of what remains, keeping remainders, so an integer duration reaches every value.
    private static func fraction<D: DurationProtocol>(_ draw: UInt64, of duration: D) -> D {
        var lower = D.zero
        var size = duration
        var bit: UInt64 = 1 << 63
        while bit > 1 << 31 {
            let half = size / 2
            guard half > .zero else { break }
            if draw & bit != 0 {
                lower += half
                size -= half
            } else {
                size = half
            }
            bit >>= 1
        }
        return lower
    }
}
