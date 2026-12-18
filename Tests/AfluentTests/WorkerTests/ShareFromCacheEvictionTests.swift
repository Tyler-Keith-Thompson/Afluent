//
//  ShareFromCacheEvictionTests.swift
//  Afluent
//

import Atomics
import ConcurrencyExtras
import Foundation
import Testing

@testable import Afluent

@Suite(.timeLimit(.minutes(1)))
struct ShareFromCacheEvictionTests {
    @Test("After a caller cancelled before it starts, the next call with that key runs the work")
    func callAfterAPreStartCancellationRunsTheWork() async throws {
        let cache = AUOWCache()
        let runs = ManagedAtomic(0)
        @Sendable func unitOfWork() -> some AsynchronousUnitOfWork<Int> {
            DeferredTask { runs.wrappingIncrementThenLoad(ordering: .relaxed) }
                .shareFromCache(cache, strategy: .cacheUntilCompletionOrCancellation, keys: "key")
        }
        let cancelledCaller = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await unitOfWork().execute()
        }
        let cancelledResult = await cancelledCaller.result

        let actual = try await unitOfWork().execute()

        #expect(throws: CancellationError.self) { try cancelledResult.get() }
        #expect(actual == 1)
        #expect(runs.load(ordering: .relaxed) == 1)
    }

    @Test("Work cancelled before it starts leaves the cache by the time cancel() returns")
    func cancellingBeforeTheStartEvictsAtOnce() {
        let cache = AUOWCache()
        let sut = DeferredTask { 1 }
            .shareFromCache(cache, strategy: .cacheUntilCompletionOrCancellation, keys: "key")
        let countBeforeCancel = cache.cache.count

        sut.cancel()

        #expect(countBeforeCancel == 1)
        #expect(cache.cache.isEmpty)
    }

    @Test("Cancelled work that ends late leaves the new work for its key in the cache")
    func cancelledWorkDoesNotEvictItsReplacement() async throws {
        let cache = AUOWCache()
        let started = SingleValueSubject<Void>()
        let finishFirst = SingleValueSubject<Void>()
        @Sendable func unitOfWork(_ body: @escaping @Sendable () async throws -> Void) -> some AsynchronousUnitOfWork<Void> {
            DeferredTask { try await body() }
                .shareFromCache(cache, strategy: .cacheUntilCompletionOrCancellation, keys: "key")
        }
        let first = unitOfWork {
            try started.send()
            // Waits in a task of its own, which the cancellation doesn't reach, so this work outlives its cancellation.
            try await Task { try await finishFirst.execute() }.value
        }
        let execution = Task { try await first.execute() }
        try await started.execute()
        first.cancel()
        let second = unitOfWork {}
        let expected = try #require(cache.cache.values.first)

        try finishFirst.send()
        let firstResult = await execution.result

        #expect(throws: CancellationError.self) { try firstResult.get() }
        #expect(cache.cache.values.first === expected)
        try await second.execute()
        #expect(cache.cache.isEmpty)
    }

    @Test("Work that cancelAndRestart replaced leaves its replacement in the cache when it ends")
    func cancelAndRestartKeepsTheReplacementCached() async throws {
        let cache = AUOWCache()
        let started = SingleValueSubject<Void>()
        let finishFirst = SingleValueSubject<Void>()
        @Sendable func unitOfWork(_ body: @escaping @Sendable () async throws -> Void) -> some AsynchronousUnitOfWork<Void> {
            DeferredTask { try await body() }
                .shareFromCache(cache, strategy: .cancelAndRestart, keys: "key")
        }
        let first = unitOfWork {
            try started.send()
            try await Task { try await finishFirst.execute() }.value
        }
        let execution = Task { try await first.execute() }
        try await started.execute()
        let second = unitOfWork {}
        let expected = try #require(cache.cache.values.first)

        try finishFirst.send()
        let firstResult = await execution.result

        #expect(throws: CancellationError.self) { try firstResult.get() }
        #expect(cache.cache.values.first === expected)
        try await second.execute()
        #expect(cache.cache.isEmpty)
    }
}
