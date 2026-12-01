//
//  ShareCancellationRaceTests.swift
//  Afluent
//

import Afluent
import Testing

// Each test races the upstream emitting or finishing against cancelling a task that waits in a shared iterator's
// next(). A shared sequence that resumed the waiting continuation while holding its lock could deadlock against the
// cancellation handler, which the runtime runs under the task's own lock and which takes the shared sequence's lock;
// the time limit turns that hang into a failure. The race is forced by repetition rather than by gates, since no gate
// can stand between the runtime taking a task's lock and its cancellation handler running.
@Suite(.timeLimit(.minutes(1)))
struct ShareCancellationRaceTests {
    @Test("Finishing the upstream while a waiting share() consumer is cancelled never hangs")
    func finishRacingCancelNeverHangs() async throws {
        let iterations = 2_000
        for _ in 0..<iterations {
            let (upstream, continuation) = AsyncStream<Int>.makeStream()
            let shared = upstream.share()
            let consumer = Task.detached { for await _ in shared {} }
            let canceller = Task.detached { consumer.cancel() }
            let finisher = Task.detached { continuation.finish() }

            await canceller.value
            await finisher.value

            await consumer.value
        }
    }

    @Test("Emitting from the upstream while a waiting share() consumer is cancelled never hangs")
    func emitRacingCancelNeverHangs() async throws {
        let iterations = 2_000
        for iteration in 0..<iterations {
            let (upstream, continuation) = AsyncStream<Int>.makeStream()
            let shared = upstream.share()
            let consumer = Task.detached { for await _ in shared {} }
            let canceller = Task.detached { consumer.cancel() }
            let emitter = Task.detached { _ = continuation.yield(iteration) }

            await canceller.value
            await emitter.value

            continuation.finish()
            await consumer.value
        }
    }

    @Test("Failing the upstream while one of two waiting share() consumers is cancelled never hangs")
    func failureRacingCancelNeverHangs() async throws {
        struct Upstream: Error {}
        let iterations = 2_000
        for _ in 0..<iterations {
            let (upstream, continuation) = AsyncThrowingStream<Int, any Error>.makeStream()
            let shared = upstream.share()
            let cancelled = Task.detached { for try await _ in shared {} }
            let remaining = Task.detached { for try await _ in shared {} }
            let canceller = Task.detached { cancelled.cancel() }
            let failer = Task.detached { continuation.finish(throwing: Upstream()) }

            await canceller.value
            await failer.value

            _ = await cancelled.result
            _ = await remaining.result
        }
    }
}
