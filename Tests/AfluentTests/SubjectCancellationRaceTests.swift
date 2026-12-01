//
//  SubjectCancellationRaceTests.swift
//  Afluent
//

import Afluent
import Testing

// Each test races a send or a completion against cancelling a task that waits in the subject's iterator. A
// subject that resumed the waiting continuation while holding its lock could deadlock against the cancellation
// handler, which the runtime runs under the task's own lock and which takes the subject's lock; the time limit
// turns that hang into a failure. The race is forced by repetition rather than by gates, since no gate can stand
// between the runtime taking a task's lock and its cancellation handler running.
@Suite(.timeLimit(.minutes(1)))
struct SubjectCancellationRaceTests {
    @Test("Finishing a PassthroughSubject while a waiting consumer is cancelled never hangs")
    func passthroughFinishRacingCancelNeverHangs() async throws {
        let iterations = 2_000
        for _ in 0..<iterations {
            let subject = PassthroughSubject<Int>()
            let consumer = Task.detached { for try await _ in subject {} }
            let canceller = Task.detached { consumer.cancel() }
            let finisher = Task.detached { subject.send(completion: .finished) }

            await canceller.value
            await finisher.value

            _ = await consumer.result
        }
    }

    @Test("Sending to a PassthroughSubject while a waiting consumer is cancelled never hangs")
    func passthroughSendRacingCancelNeverHangs() async throws {
        let iterations = 2_000
        for iteration in 0..<iterations {
            let subject = PassthroughSubject<Int>()
            let consumer = Task.detached { for try await _ in subject {} }
            let canceller = Task.detached { consumer.cancel() }
            let sender = Task.detached { subject.send(iteration) }

            await canceller.value
            await sender.value

            subject.send(completion: .finished)
            _ = await consumer.result
        }
    }

    @Test("Finishing a CurrentValueSubject while a waiting consumer is cancelled never hangs")
    func currentValueFinishRacingCancelNeverHangs() async throws {
        let iterations = 2_000
        for _ in 0..<iterations {
            let subject = CurrentValueSubject(0)
            let consumer = Task.detached { for try await _ in subject {} }
            let canceller = Task.detached { consumer.cancel() }
            let finisher = Task.detached { subject.send(completion: .finished) }

            await canceller.value
            await finisher.value

            _ = await consumer.result
        }
    }

    @Test("Sending to a CurrentValueSubject while a waiting consumer is cancelled never hangs")
    func currentValueSendRacingCancelNeverHangs() async throws {
        let iterations = 2_000
        for iteration in 0..<iterations {
            let subject = CurrentValueSubject(0)
            let consumer = Task.detached { for try await _ in subject {} }
            let canceller = Task.detached { consumer.cancel() }
            let sender = Task.detached { subject.send(iteration) }

            await canceller.value
            await sender.value

            subject.send(completion: .finished)
            _ = await consumer.result
        }
    }

    @Test("Finishing a subject while a waiting SubjectSubscription is cancelled never hangs")
    func subscriptionFinishRacingCancelNeverHangs() async throws {
        let iterations = 2_000
        for _ in 0..<iterations {
            let subject = PassthroughSubject<Int>()
            let subscription = subject.makeSubscription()
            let consumer = Task.detached { try await subscription.next() }
            let canceller = Task.detached { consumer.cancel() }
            let finisher = Task.detached { subject.send(completion: .finished) }

            await canceller.value
            await finisher.value

            _ = await consumer.result
        }
    }
}
