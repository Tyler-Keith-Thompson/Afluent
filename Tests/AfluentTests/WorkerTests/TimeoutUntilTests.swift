//
//  TimeoutUntilTests.swift
//

import Afluent
import Clocks
import Foundation
import PropertyBased
import Testing

@Suite(.timeLimit(.minutes(1)))
struct TimeoutUntilTests {
    @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, visionOS 1.0, *)
    @Test("timeout(until:) fails with TimeoutError once the clock passes the deadline")
    func failsOnceTheClockPassesTheDeadline() async throws {
        let clock = TrackedTestClock()
        let deadline = clock.now.advanced(by: .seconds(1))
        let gate = SingleValueSubject<Void>()
        let sut = DeferredTask { try await gate.execute() }
            .timeout(until: deadline, clock: clock)
        let task = Task { try await sut.execute() }

        try await clock.advance(by: .seconds(1), whenSleeping: 1)

        let result = await task.result
        func getResult() throws { try result.get() }
        #expect(throws: TimeoutError.self, performing: getResult)
        try? gate.send()
    }

    @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, visionOS 1.0, *)
    @Test("A clock advanced to the deadline before the timer sleeps still times out the work")
    func clockAdvancedBeforeTheTimerSleepsStillTimesOut() async throws {
        let clock = TestClock()
        let deadline = clock.now.advanced(by: .seconds(1))
        let gate = SingleValueSubject<Void>()
        let sut = DeferredTask { try await gate.execute() }
            .timeout(until: deadline, clock: clock)
        let task = Task { try await sut.execute() }

        // No wait for the timer's sleep: the deadline holds wherever the work has got to.
        await clock.advance(by: .seconds(1))

        let result = await task.result
        func getResult() throws { try result.get() }
        #expect(throws: TimeoutError.self, performing: getResult)
        try? gate.send()
    }

    @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, visionOS 1.0, *)
    @Test("Work that finishes before the deadline returns its value without the clock moving")
    func workThatFinishesInTimeReturnsItsValue() async throws {
        // Never advanced: the work returns only if the timer is cancelled rather than waited out.
        let clock = TestClock()
        let deadline = clock.now.advanced(by: .seconds(1))
        let expected = "value"

        let actual = try await DeferredTask { expected }
            .timeout(until: deadline, clock: clock)
            .execute()

        #expect(actual == expected)
    }

    @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, visionOS 1.0, *)
    @Test("timeout(until:) throws the custom error when the deadline passes")
    func throwsTheCustomError() async throws {
        struct Late: Error {}
        let clock = TrackedTestClock()
        let deadline = clock.now.advanced(by: .seconds(1))
        let gate = SingleValueSubject<Void>()
        let sut = DeferredTask { try await gate.execute() }
            .timeout(until: deadline, clock: clock, customError: Late())
        let task = Task { try await sut.execute() }

        try await clock.advance(by: .seconds(1), whenSleeping: 1)

        let result = await task.result
        func getResult() throws { try result.get() }
        #expect(throws: Late.self, performing: getResult)
        try? gate.send()
    }

    @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, visionOS 1.0, *)
    @Test("A deadline already passed fails without starting the upstream")
    func pastDeadlineFailsWithoutStartingTheUpstream() async throws {
        let clock = TestClock()
        let deadline = clock.now
        await clock.advance(by: .seconds(1))

        try await confirmation("the upstream starts", expectedCount: 0) { upstreamStarted in
            let result = try await DeferredTask { upstreamStarted() }
                .timeout(until: deadline, clock: clock)
                .result

            func getResult() throws { try result.get() }
            #expect(throws: TimeoutError.self, performing: getResult)
        }
    }

    @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, visionOS 1.0, *)
    @Test("Cancelling the consumer cancels the upstream and the timer")
    func cancellingTheConsumerCancelsTheUpstreamAndTimer() async throws {
        // The upstream waits on a stream that never yields, so only cancellation ends it; it reports what it saw.
        let (neverYields, neverYieldsContinuation) = AsyncStream<Void>.makeStream()
        let (upstreamStarted, upstreamStartedContinuation) = AsyncStream<Void>.makeStream()
        let (upstreamEnded, upstreamEndedContinuation) = AsyncStream<Bool>.makeStream()
        // Never advanced: the task ends only if the timer's sleep is cancelled too.
        let clock = TestClock()
        let deadline = clock.now.advanced(by: .seconds(1))
        let task = Task {
            try await DeferredTask {
                upstreamStartedContinuation.yield()
                for await _ in neverYields {}
                upstreamEndedContinuation.yield(Task.isCancelled)
            }
            .timeout(until: deadline, clock: clock)
            .execute()
        }
        for await _ in upstreamStarted { break }

        task.cancel()

        let result = await task.result
        func getResult() throws { try result.get() }
        #expect(throws: CancellationError.self, performing: getResult)
        var upstreamWasCancelled: Bool?
        for await value in upstreamEnded {
            upstreamWasCancelled = value
            break
        }
        #expect(upstreamWasCancelled == true)
        neverYieldsContinuation.finish()
    }

    @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, visionOS 1.0, *)
    @Test("Immediate work returns its value exactly when its deadline is still ahead of the clock")
    func immediateWorkMatchesWhetherTheDeadlineIsAhead() async {
        await propertyCheck(count: 100, input: Gen.int(in: -3...3)) { offset in
            let clock = TestClock()
            let deadline = clock.now.advanced(by: .seconds(offset))
            let expected = offset > 0 ? "value" : "timed out"

            let result = try await DeferredTask { "value" }
                .timeout(until: deadline, clock: clock)
                .result

            let actual = (try? result.get()) ?? "timed out"
            #expect(actual == expected)
        }
    }
}
