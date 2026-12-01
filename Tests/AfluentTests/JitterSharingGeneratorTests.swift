//
//  JitterSharingGeneratorTests.swift
//  Afluent
//

import Afluent
import Clocks
import Foundation
import Generators
import Testing

struct JitterSharingGeneratorTests {
    @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, *)
    @Test(
        "Strategies given sharingGenerator() jitter draw their waits from one seeded generator, in one sequence",
        .timeLimit(.minutes(1)))
    func strategiesDrawFromOneGeneratorInOrder() async throws {
        let seed: UInt64 = 0x5EED
        let nominal: Duration = .seconds(1)
        let reference = BackoffJitter.full(using: SplitMix64(seed: seed))
        let expected = (0 ..< 4).map { _ in reference.jittered(nominal) }
        let jitter = BackoffJitter.full(using: SplitMix64(seed: seed))
        let clock = ImmediateClock<Duration>()
        let first = ExponentialBackoffStrategy<ImmediateClock<Duration>>(
            initialDelay: nominal, multiplier: 1, maxDelay: .seconds(60),
            jitter: jitter.sharingGenerator())
        let second = ExponentialBackoffStrategy<ImmediateClock<Duration>>(
            initialDelay: nominal, multiplier: 1, maxDelay: .seconds(60),
            jitter: jitter.sharingGenerator())

        var actual = [Duration]()
        for strategy in [first, second, first, second] {
            let start = clock.now
            _ = try await strategy.backoff(clock: clock, durationUnit: { (n: Int) in .seconds(n) })
            actual.append(start.duration(to: clock.now))
        }

        #expect(actual == expected)
    }

    @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, *)
    @Test("A decorrelated sharingGenerator() value starts with no previous wait")
    func decorrelatedValuesDoNotSharePreviousWait() {
        let nominal: Duration = .seconds(1)
        let jitter = BackoffJitter.decorrelated(using: SplitMix64(seed: 0x5EED))
        _ = jitter.jittered(nominal, upTo: .seconds(60))
        let sut = jitter.sharingGenerator()
        let expected = nominal

        let actual = sut.jittered(nominal, upTo: .seconds(60))

        #expect(actual == expected)
    }

    @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, *)
    @Test("A decorrelated sharingGenerator() value keeps its own previous wait after the original resets")
    func decorrelatedResetLeavesTheOtherValueAlone() {
        let nominal: Duration = .seconds(1)
        let limit: Duration = .seconds(60)
        let jitter = BackoffJitter.decorrelated(using: SplitMix64(seed: 0x5EED))
        let sut = jitter.sharingGenerator()
        _ = sut.jittered(nominal, upTo: limit)
        _ = jitter.jittered(nominal, upTo: limit)
        jitter.reset()
        let reference = BackoffJitter.decorrelated(using: SplitMix64(seed: 0x5EED))
        _ = reference.jittered(nominal, upTo: limit)
        // A second draw from the same generator, as `jitter`'s call made, leaving `reference`'s
        // previous wait at the nominal one, as `sut`'s is.
        _ = reference.sharingGenerator().jittered(nominal, upTo: limit)
        let expected = reference.jittered(nominal, upTo: limit)

        let actual = sut.jittered(nominal, upTo: limit)

        #expect(actual == expected)
    }

    @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, *)
    @Test("sharingGenerator() of none is none: it waits the nominal wait")
    func noneSharingGeneratorIsNone() {
        let nominal: Duration = .seconds(5)
        let sut = BackoffJitter.none.sharingGenerator()
        let expected = nominal

        let actual = sut.jittered(nominal)

        #expect(actual == expected)
    }
}
