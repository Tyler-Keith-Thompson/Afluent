//
//  FlatMapSequenceCancellationTests.swift
//  Afluent
//

import Afluent
import Foundation
import Testing

@Suite(.timeLimit(.minutes(1)))
struct FlatMapSequenceCancellationTests {
    @Test(
        "Cancelling the task iterating flatMap(maxSubscriptions: .unlimited) cancels the upstream and every inner sequence"
    )
    func cancellingTheConsumerCancelsUpstreamAndInnerSequences() async throws {
        let upstreamCancelled = SingleValueSubject<Bool>()
        let innerCancelled = SingleValueSubject<Bool>()
        let firstElementReceived = SingleValueSubject<Void>()
        let (inner, innerContinuation) = AsyncThrowingStream<Int, Error>.makeStream()
        innerContinuation.onTermination = { try? innerCancelled.send($0.isCancelled) }
        innerContinuation.yield(1)
        let (upstream, upstreamContinuation) = AsyncThrowingStream<
            AsyncThrowingStream<Int, Error>, Error
        >.makeStream()
        upstreamContinuation.onTermination = { try? upstreamCancelled.send($0.isCancelled) }
        upstreamContinuation.yield(inner)
        let sut = upstream.flatMap(maxSubscriptions: .unlimited) { $0 }
        let consumer = Task {
            for try await _ in sut {
                try? firstElementReceived.send()
            }
        }
        try await firstElementReceived.execute()

        consumer.cancel()

        let actualUpstreamCancelled = try await upstreamCancelled.execute()
        let actualInnerCancelled = try await innerCancelled.execute()
        #expect(actualUpstreamCancelled)
        #expect(actualInnerCancelled)
    }

    @Test(
        "Dropping the iterator of flatMap(maxSubscriptions: .unlimited) cancels the upstream and every inner sequence"
    )
    func droppingTheIteratorCancelsUpstreamAndInnerSequences() async throws {
        let upstreamCancelled = SingleValueSubject<Bool>()
        let innerCancelled = SingleValueSubject<Bool>()
        let (inner, innerContinuation) = AsyncThrowingStream<Int, Error>.makeStream()
        innerContinuation.onTermination = { try? innerCancelled.send($0.isCancelled) }
        innerContinuation.yield(1)
        let (upstream, upstreamContinuation) = AsyncThrowingStream<
            AsyncThrowingStream<Int, Error>, Error
        >.makeStream()
        upstreamContinuation.onTermination = { try? upstreamCancelled.send($0.isCancelled) }
        upstreamContinuation.yield(inner)
        let sut = upstream.flatMap(maxSubscriptions: .unlimited) { $0 }
        let expectedFirst = 1

        var iterator: AsyncSequences.FlatMap<
            AsyncThrowingStream<AsyncThrowingStream<Int, Error>, Error>,
            AsyncThrowingStream<Int, Error>
        >.AsyncIterator? = sut.makeAsyncIterator()
        let actualFirst = try await iterator?.next()
        iterator = nil

        #expect(actualFirst == expectedFirst)
        let actualUpstreamCancelled = try await upstreamCancelled.execute()
        let actualInnerCancelled = try await innerCancelled.execute()
        #expect(actualUpstreamCancelled)
        #expect(actualInnerCancelled)
    }

    @Test(
        "An inner sequence's error ends flatMap(maxSubscriptions: .unlimited) at once and cancels its open siblings"
    )
    func innerErrorEndsTheSequenceAndCancelsSiblings() async throws {
        enum InnerFailure: Error { case failed }
        let siblingCancelled = SingleValueSubject<Bool>()
        let (sibling, siblingContinuation) = AsyncThrowingStream<Int, Error>.makeStream()
        siblingContinuation.onTermination = { try? siblingCancelled.send($0.isCancelled) }
        siblingContinuation.yield(1)
        let (failing, failingContinuation) = AsyncThrowingStream<Int, Error>.makeStream()
        // The upstream never finishes, so the error must not wait for it.
        let (upstream, upstreamContinuation) = AsyncThrowingStream<
            AsyncThrowingStream<Int, Error>, Error
        >.makeStream()
        upstreamContinuation.yield(sibling)
        upstreamContinuation.yield(failing)
        let sut = upstream.flatMap(maxSubscriptions: .unlimited) { $0 }
        var iterator = sut.makeAsyncIterator()
        let expectedFirst = 1
        let actualFirst = try await iterator.next()

        failingContinuation.finish(throwing: InnerFailure.failed)
        let actualError: Error?
        do {
            _ = try await iterator.next()
            actualError = nil
        } catch {
            actualError = error
        }
        #expect(actualFirst == expectedFirst)
        #expect(actualError as? InnerFailure == .failed)
        let actualSiblingCancelled = try await siblingCancelled.execute()
        #expect(actualSiblingCancelled)
        upstreamContinuation.finish()
    }
}

extension AsyncThrowingStream.Continuation.Termination {
    fileprivate var isCancelled: Bool {
        guard case .cancelled = self else { return false }
        return true
    }
}
