//
//  ExponentialBackoffScheduleTests.swift
//  Afluent
//

import Afluent
import Clocks
import Foundation
import PropertyBased
import Testing

struct ExponentialBackoffScheduleTests {
    @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, *)
    @Test("Retry n waits the initial delay times the multiplier to the n, capped at the maximum")
    func delaysGrowFromTheInitialDelayUpToTheCap() throws {
        let sut = try ExponentialBackoffSchedule(
            initialDelay: .seconds(1), multiplier: 2, maxDelay: .seconds(60))
        let expected: [Duration] = [1, 2, 4, 8, 16, 32, 60, 60].map { .seconds($0) }
        let retries: [UInt] = Array(0..<8)

        let actual = retries.map { sut.delay(forRetry: $0) }

        #expect(actual == expected)
    }

    @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, *)
    @Test("A fractional multiplier grows the delay by that factor each retry")
    func fractionalMultiplier() throws {
        let sut = try ExponentialBackoffSchedule(
            initialDelay: .milliseconds(400), multiplier: 1.5, maxDelay: .seconds(1))
        let expected: [Duration] = [.milliseconds(400), .milliseconds(600), .milliseconds(900), .seconds(1)]
        let retries: [UInt] = Array(0..<4)

        let actual = retries.map { sut.delay(forRetry: $0) }

        #expect(actual == expected)
    }

    @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, *)
    @Test("The defaults double the delay with no practical cap")
    func defaults() throws {
        let sut = try ExponentialBackoffSchedule(initialDelay: .seconds(3))
        let expectedMultiplier = 2.0
        let expectedMaxDelay: Duration = .seconds(Int.max)
        let expected: Duration = .seconds(3 * 1024)

        let actual = sut.delay(forRetry: 10)

        #expect(sut.multiplier == expectedMultiplier)
        #expect(sut.maxDelay == expectedMaxDelay)
        #expect(actual == expected)
    }

    @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, *)
    @Test("An initial delay of zero waits nothing, whatever the retry")
    func zeroInitialDelay() throws {
        let sut = try ExponentialBackoffSchedule(initialDelay: .zero, multiplier: 10)
        let expected: Duration = .zero
        let retries: [UInt] = [0, 1, 50, .max]

        for retry in retries {
            let actual = sut.delay(forRetry: retry)

            #expect(actual == expected)
        }
    }

    @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, *)
    @Test("A multiplier of 1 waits the initial delay for every retry")
    func multiplierOfOne() throws {
        let sut = try ExponentialBackoffSchedule(initialDelay: .milliseconds(250), multiplier: 1)
        let expected: Duration = .milliseconds(250)
        let retries: [UInt] = [0, 1, 50, .max]

        for retry in retries {
            let actual = sut.delay(forRetry: retry)

            #expect(actual == expected)
        }
    }

    @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, *)
    @Test("An initial delay past the maximum waits the maximum from the first retry")
    func initialDelayPastTheCap() throws {
        let sut = try ExponentialBackoffSchedule(
            initialDelay: .seconds(30), multiplier: 2, maxDelay: .seconds(10))
        let expected: Duration = .seconds(10)
        let retries: [UInt] = [0, 1, 2]

        for retry in retries {
            let actual = sut.delay(forRetry: retry)

            #expect(actual == expected)
        }
    }

    @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, *)
    @Test("A maximum delay of zero waits nothing")
    func zeroMaxDelay() throws {
        let sut = try ExponentialBackoffSchedule(
            initialDelay: .seconds(1), multiplier: 2, maxDelay: .zero)
        let expected: Duration = .zero

        let actual = sut.delay(forRetry: 3)

        #expect(actual == expected)
    }

    @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, *)
    @Test("The largest retry number waits the maximum without trapping")
    func largestRetryNumber() throws {
        let sut = try ExponentialBackoffSchedule(
            initialDelay: .nanoseconds(1), multiplier: 1.000001, maxDelay: .seconds(5))
        let expected: Duration = .seconds(5)

        let actual = sut.delay(forRetry: .max)

        #expect(actual == expected)
    }

    @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, *)
    @Test("A delay near the largest duration grows to the cap without trapping")
    func growthNearTheLargestDuration() throws {
        let initialDelay: Duration = .seconds(Int64.max / 2)
        let cap: Duration = .seconds(Int64.max)
        let sut = try ExponentialBackoffSchedule(
            initialDelay: initialDelay, multiplier: 3, maxDelay: cap)
        let expected: [Duration] = [initialDelay, cap, cap]
        let retries: [UInt] = [0, 1, .max]

        let actual = retries.map { sut.delay(forRetry: $0) }

        #expect(actual == expected)
    }

    @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, *)
    @Test(
        "With no growth, a delay just under the cap waits itself, though their ratio rounds to 1")
    func noGrowthJustUnderTheCap() throws {
        let initialDelay: Duration = .seconds(Int64.max - 1)
        let cap: Duration = .seconds(Int64.max)
        let constant = try ExponentialBackoffSchedule(
            initialDelay: initialDelay, multiplier: 1, maxDelay: cap)
        let doubling = try ExponentialBackoffSchedule(
            initialDelay: initialDelay, multiplier: 2, maxDelay: cap)
        let expected = initialDelay
        let retries: [UInt] = [0, 1, .max]
        let expectedConstant = retries.map { _ in expected }

        let actualConstant = retries.map { constant.delay(forRetry: $0) }
        let actualFirstDoubling = doubling.delay(forRetry: 0)

        #expect(actualConstant == expectedConstant)
        #expect(actualFirstDoubling == expected)
    }

    @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, *)
    @Test("A negative initial delay throws negativeInitialDelay")
    func negativeInitialDelayThrows() {
        let expected = ExponentialBackoffSchedule.InvalidArgument.negativeInitialDelay

        #expect(throws: expected) {
            try ExponentialBackoffSchedule(initialDelay: .milliseconds(-1))
        }
    }

    @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, *)
    @Test(
        "A multiplier below 1 or not finite throws invalidMultiplier",
        arguments: [0.999, 0, -2, Double.nan, Double.infinity])
    func invalidMultiplierThrows(multiplier: Double) {
        let expected = ExponentialBackoffSchedule.InvalidArgument.invalidMultiplier

        #expect(throws: expected) {
            try ExponentialBackoffSchedule(initialDelay: .seconds(1), multiplier: multiplier)
        }
    }

    @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, *)
    @Test("A negative maximum delay throws negativeMaxDelay")
    func negativeMaxDelayThrows() {
        let expected = ExponentialBackoffSchedule.InvalidArgument.negativeMaxDelay

        #expect(throws: expected) {
            try ExponentialBackoffSchedule(initialDelay: .seconds(1), maxDelay: .seconds(-1))
        }
    }

    @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, *)
    @Test("The initializer accepts the edges of each range: a zero delay and a multiplier of 1")
    func rangeEdgesAreAccepted() throws {
        let expected: Duration = .zero

        let actual = try ExponentialBackoffSchedule(
            initialDelay: .zero, multiplier: 1, maxDelay: .zero
        ).delay(forRetry: 0)

        #expect(actual == expected)
    }

    @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, *)
    @Test(
        "Two users of one schedule keep their own retry numbers and never affect each other",
        .timeLimit(.minutes(1)))
    func usersOfOneScheduleAreIndependent() async throws {
        /// Each user counts its own retries and asks the shared schedule for each wait.
        struct Reconnector {
            let schedule: ExponentialBackoffSchedule
            var retry: UInt = 0
            mutating func nextWait() -> Duration {
                defer { retry += 1 }
                return schedule.delay(forRetry: retry)
            }
            mutating func connected() { retry = 0 }
        }
        let schedule = try ExponentialBackoffSchedule(
            initialDelay: .seconds(1), multiplier: 2, maxDelay: .seconds(60))
        var first = Reconnector(schedule: schedule)
        var second = Reconnector(schedule: schedule)
        let expectedFirst: [Duration] = [1, 2, 4, 1, 2].map { .seconds($0) }
        let expectedSecond: [Duration] = [1, 2, 4, 8, 16].map { .seconds($0) }

        var actualFirst = [Duration]()
        var actualSecond = [Duration]()
        for step in 0..<5 {
            if step == 3 { first.connected() }
            actualFirst.append(first.nextWait())
            actualSecond.append(second.nextWait())
        }
        func concurrentWaits() async -> [[Duration]] {
            await withTaskGroup(of: [Duration].self) { group in
                for _ in 0..<8 {
                    group.addTask {
                        var user = Reconnector(schedule: schedule)
                        return (0..<5).map { _ in user.nextWait() }
                    }
                }
                return await group.reduce(into: []) { $0.append($1) }
            }
        }
        let concurrent = await concurrentWaits()

        #expect(actualFirst == expectedFirst)
        #expect(actualSecond == expectedSecond)
        for waits in concurrent {
            #expect(waits == expectedSecond)
        }
    }

    @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, *)
    @Test("The delays match min(initialDelay × multiplierⁿ, maxDelay) computed naively in seconds")
    func delaysMatchANaiveReference() async throws {
        let tolerance = 1e-9
        let retries: [UInt] = Array(0..<40)
        await propertyCheck(
            count: 200, input: Gen.int(in: 0...5000), Gen.double(in: 1...4),
            Gen.int(in: 0...600)
        ) { initialMilliseconds, multiplier, maxSeconds in
            let initial = Double(initialMilliseconds) / 1000
            let cap = Double(maxSeconds)
            let expected = retries.map { min(initial * pow(multiplier, Double($0)), cap) }
            let sut = try ExponentialBackoffSchedule(
                initialDelay: .milliseconds(initialMilliseconds), multiplier: multiplier,
                maxDelay: .seconds(maxSeconds))

            let actual = retries.map { retry in
                let wait = sut.delay(forRetry: retry)
                return Double(wait.components.seconds) + Double(wait.components.attoseconds) / 1e18
            }

            for (wait, reference) in zip(actual, expected) {
                #expect(abs(wait - reference) <= reference * tolerance, "\(actual) vs \(expected)")
            }
        }
    }

    @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, *)
    @Test(
        "ExponentialBackoffStrategy made from the same arguments waits the schedule's delays",
        .timeLimit(.minutes(1)))
    func strategyWaitsTheScheduleDelays() async throws {
        let clock = ImmediateClock<Duration>()
        let schedule = try ExponentialBackoffSchedule(
            initialDelay: .milliseconds(300), multiplier: 1.7, maxDelay: .seconds(20))
        let strategy = ExponentialBackoffStrategy<ImmediateClock<Duration>>(
            initialDelay: .milliseconds(300), multiplier: 1.7, maxDelay: .seconds(20))
        let retries: [UInt] = Array(0..<12)
        let expected = retries.map { schedule.delay(forRetry: $0) }

        var actual = [Duration]()
        for _ in retries {
            let start = clock.now
            _ = try await strategy.backoff(clock: clock, durationUnit: { (n: Int) in .seconds(n) })
            actual.append(start.duration(to: clock.now))
        }

        #expect(actual == expected)
    }
}
