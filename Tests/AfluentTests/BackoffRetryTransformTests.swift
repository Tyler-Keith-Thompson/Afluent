//
//  BackoffRetryTransformTests.swift
//  Afluent
//

import Afluent
import Clocks
import Foundation
import Testing

struct BackoffRetryTransformTests {
    @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, *)
    @Test(
        "A backoff retry runs its transform once per retry, after the wait, and not when it stops",
        .timeLimit(.minutes(1)))
    func transformRunsAfterEachBackoffWaitThatRetries() async throws {
        let clock = TrackedTestClock()
        let strategy = ExponentialBackoffStrategy<TrackedTestClock>(
            initialDelay: .seconds(1), multiplier: 2, maxCount: 2, maxDelay: .seconds(60))
        let transforms = TransformCounter()
        let expectedBeforeTheWait = 0
        let expectedAfterAll = 1

        let sut = DeferredTask { throw GeneralError.e1 }
            .retry(RetryByBackoffStrategy(strategy, clock: clock), on: GeneralError.self) { _ in
                DeferredTask { await transforms.increment() }
            }
        let task = Task { try await sut.execute() }
        try await clock.advance(by: .milliseconds(999), whenSleeping: 1)
        let actualBeforeTheWait = await transforms.count
        await clock.advance(by: .milliseconds(1))
        let result = await task.result

        #expect(actualBeforeTheWait == expectedBeforeTheWait)
        #expect(throws: GeneralError.e1) { try result.get() }
        let actual = await transforms.count
        #expect(actual == expectedAfterAll)
    }
}

private actor TransformCounter {
    private(set) var count = 0

    func increment() { count += 1 }
}
