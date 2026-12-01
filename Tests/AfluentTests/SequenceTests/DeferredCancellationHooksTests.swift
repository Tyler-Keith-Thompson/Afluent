//
//  DeferredCancellationHooksTests.swift
//  Afluent
//

import Afluent
import Atomics
import Foundation
import Testing

struct DeferredCancellationHooksTests {
    @Test(
        "A task cancelled between elements of Deferred { … handleEvents } runs receiveCancel and throws CancellationError",
        .timeLimit(.minutes(1)))
    func cancellationBetweenElementsReachesTheUpstreamsHooks() async throws {
        let cancels = ManagedAtomic(0)
        let expectedCancels = 1
        let sut = Deferred {
            CurrentValueSubject(1).handleEvents(receiveCancel: {
                cancels.wrappingIncrement(ordering: .relaxed)
            })
        }

        let task = Task { () -> Result<Int?, Error> in
            var iterator = sut.makeAsyncIterator()
            let first = try await iterator.next()
            withUnsafeCurrentTask { $0?.cancel() }
            do {
                _ = try await iterator.next()
                return .success(first)
            } catch {
                return .failure(error)
            }
        }
        let result = try await task.value

        #expect(throws: CancellationError.self) { try result.get() }
        let actualCancels = cancels.load(ordering: .relaxed)
        #expect(actualCancels == expectedCancels)
    }

    @Test(
        "A task cancelled before iterating Deferred never makes the upstream",
        .timeLimit(.minutes(1)))
    func cancellationBeforeTheFirstElementDoesNotStartTheUpstream() async throws {
        let made = ManagedAtomic(0)
        let expectedMade = 0
        let sut = Deferred { () -> CurrentValueSubject<Int> in
            made.wrappingIncrement(ordering: .relaxed)
            return CurrentValueSubject(1)
        }

        let task = Task { () -> Result<Int?, Error> in
            withUnsafeCurrentTask { $0?.cancel() }
            var iterator = sut.makeAsyncIterator()
            do {
                return .success(try await iterator.next())
            } catch {
                return .failure(error)
            }
        }
        let result = await task.value

        #expect(throws: CancellationError.self) { try result.get() }
        let actualMade = made.load(ordering: .relaxed)
        #expect(actualMade == expectedMade)
    }
}
