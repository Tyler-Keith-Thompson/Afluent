//
//  JitterOfAComputedWaitTests.swift
//  Afluent
//

import Afluent
import Generators
import Testing

struct JitterOfAComputedWaitTests {
    @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, *)
    @Test("No jitter returns the wait it is given")
    func noneReturnsTheWait() {
        let expected: Duration = .seconds(8)

        let actual = BackoffJitter.none.jittered(expected)

        #expect(actual == expected)
    }

    @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, *)
    @Test("Full jitter of a computed wait lands in 0 ..< wait and reproduces from its seed")
    func fullJitter() {
        let seed: UInt64 = 0xA81
        let waits: [Duration] = (1...200).map { .milliseconds($0 * 37) }
        let first = BackoffJitter.full(using: SplitMix64(seed: seed))
        let again = BackoffJitter.full(using: SplitMix64(seed: seed))

        let actual = waits.map { first.jittered($0) }
        let actualAgain = waits.map { again.jittered($0) }

        #expect(actual == actualAgain)
        for (jittered, wait) in zip(actual, waits) {
            #expect(jittered >= .zero && jittered < wait, "seed \(seed)")
        }
        #expect(Set(actual).count > 1, "seed \(seed)")
    }

    @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, *)
    @Test("Equal jitter of a computed wait lands in wait / 2 ..< wait and reproduces from its seed")
    func equalJitter() {
        let seed: UInt64 = 0xA82
        let waits: [Duration] = (1...200).map { .milliseconds($0 * 37) }
        let first = BackoffJitter.equal(using: SplitMix64(seed: seed))
        let again = BackoffJitter.equal(using: SplitMix64(seed: seed))

        let actual = waits.map { first.jittered($0) }
        let actualAgain = waits.map { again.jittered($0) }

        #expect(actual == actualAgain)
        for (jittered, wait) in zip(actual, waits) {
            #expect(jittered >= wait / 2 && jittered < wait, "seed \(seed)")
        }
    }

    @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, *)
    @Test(
        "Decorrelated jitter of a computed wait starts at the wait, then stays in wait ..< max(wait, 3 × previous), within the limit"
    )
    func decorrelatedJitter() {
        let seed: UInt64 = 0xA83
        let wait: Duration = .seconds(1)
        let limit: Duration = .seconds(30)
        let first = BackoffJitter.decorrelated(using: SplitMix64(seed: seed))
        let again = BackoffJitter.decorrelated(using: SplitMix64(seed: seed))

        let actual = (0..<200).map { _ in first.jittered(wait, upTo: limit) }
        let actualAgain = (0..<200).map { _ in again.jittered(wait, upTo: limit) }

        #expect(actual == actualAgain)
        #expect(actual.first == wait)
        for (previous, jittered) in zip(actual, actual.dropFirst()) {
            #expect(jittered >= wait, "seed \(seed)")
            #expect(jittered < min(limit, max(wait, previous * 3)), "seed \(seed)")
            #expect(jittered <= limit, "seed \(seed)")
        }
        #expect(actual.contains { $0 > wait * 3 }, "seed \(seed)")
    }

    @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, *)
    @Test("Decorrelated jitter with no limit never waits three times the computed wait or more")
    func decorrelatedJitterWithoutALimit() {
        let seed: UInt64 = 0xA84
        let wait: Duration = .seconds(2)
        let sut = BackoffJitter.decorrelated(using: SplitMix64(seed: seed))

        let actual = (0..<200).map { _ in sut.jittered(wait) }

        #expect(actual.first == wait)
        for jittered in actual {
            #expect(jittered >= wait && jittered < wait * 3, "seed \(seed)")
        }
    }

    @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, *)
    @Test("reset() makes decorrelated jitter's next wait the computed wait again")
    func resetForgetsThePreviousWait() {
        let seed: UInt64 = 0xA85
        let wait: Duration = .seconds(1)
        let sut = BackoffJitter.decorrelated(using: SplitMix64(seed: seed))
        for _ in 0..<5 { _ = sut.jittered(wait, upTo: .seconds(60)) }

        sut.reset()
        let actual = sut.jittered(wait, upTo: .seconds(60))

        #expect(actual == wait)
    }

    @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, *)
    @Test("A computed wait of zero or less comes back unchanged", arguments: [0, -5])
    func nonPositiveWaitIsUnchanged(milliseconds: Int) {
        let expected: Duration = .milliseconds(milliseconds)
        let jitters: [BackoffJitter] = [
            .full(using: SplitMix64(seed: 1)), .equal(using: SplitMix64(seed: 2)),
            .decorrelated(using: SplitMix64(seed: 3)),
        ]

        for jitter in jitters {
            let actual = jitter.jittered(expected)

            #expect(actual == expected)
        }
    }

    @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, *)
    @Test("Jitter applies to a schedule's delays: equal jitter keeps each in its upper half")
    func jitterOfAScheduleDelay() throws {
        let seed: UInt64 = 0xA86
        let schedule = try ExponentialBackoffSchedule(
            initialDelay: .seconds(1), multiplier: 2, maxDelay: .seconds(60))
        let jitter = BackoffJitter.equal(using: SplitMix64(seed: seed))
        let retries: [UInt] = Array(0..<10)

        let actual = retries.map { jitter.jittered(schedule.delay(forRetry: $0)) }

        for (jittered, retry) in zip(actual, retries) {
            let delay = schedule.delay(forRetry: retry)
            #expect(jittered >= delay / 2 && jittered < delay, "seed \(seed)")
        }
    }
}
