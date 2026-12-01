//
//  HandleEventsSequence.swift
//
//
//  Created by Tyler Thompson on 12/1/23.
//

import Foundation

extension AsyncSequences {
    /// Used as the implementation detail for the ``_Concurrency/AsyncSequence/handleEvents(receiveMakeIterator:receiveNext:receiveOutput:receiveError:receiveComplete:receiveCancel:)`` operator.
    public struct HandleEvents<Upstream: AsyncSequence & Sendable>: AsyncSequence, Sendable {
        public typealias Element = Upstream.Element
        let upstream: Upstream
        let receiveMakeIterator: (@Sendable () -> Void)?
        let receiveNext: (@Sendable () async throws -> Void)?
        let receiveOutput: (@Sendable (Element) async throws -> Void)?
        let receiveError: (@Sendable (Error) async throws -> Void)?
        let receiveComplete: (@Sendable () async throws -> Void)?
        let receiveCancel: (@Sendable () async throws -> Void)?

        public struct AsyncIterator: AsyncIteratorProtocol {
            var upstream: Upstream.AsyncIterator
            let receiveNext: (() async throws -> Void)?
            let receiveOutput: ((Element) async throws -> Void)?
            let receiveError: ((Error) async throws -> Void)?
            let receiveComplete: (() async throws -> Void)?
            let receiveCancel: (() async throws -> Void)?

            public mutating func next() async throws -> Element? {
                do {
                    try Task.checkCancellation()
                    try await receiveNext?()
                    if let val = try await upstream.next() {
                        try await receiveOutput?(val)
                        return val
                    } else {
                        try await receiveComplete?()
                        return nil
                    }
                } catch {
                    if !(error is CancellationError) {
                        try await receiveError?(error)
                    } else {
                        try await receiveCancel?()
                    }
                    throw error
                }
            }
        }

        public func makeAsyncIterator() -> AsyncIterator {
            // Create the upstream iterator first so that, when the hook runs, the upstream already has its
            // iterator (and for subjects, the subscription exists). This mirrors Combine's `receiveSubscription`.
            let iterator = AsyncIterator(
                upstream: upstream.makeAsyncIterator(),
                receiveNext: receiveNext,
                receiveOutput: receiveOutput,
                receiveError: receiveError,
                receiveComplete: receiveComplete,
                receiveCancel: receiveCancel)
            receiveMakeIterator?()
            return iterator
        }
    }
}

extension AsyncSequence where Self: Sendable {
    /// Adds side-effects to the lifetime events of the sequence.
    ///
    /// Use this to observe or act on events like output, error, completion, or cancellation.
    ///
    /// `receiveMakeIterator` runs in `makeAsyncIterator()`; the other hooks run from the iterator's
    /// `next()`. A call that finds the task cancelled runs `receiveCancel` and throws
    /// `CancellationError`. A call that ends the sequence runs `receiveComplete` or `receiveError`.
    /// An iteration that stops calling `next()`, such as a `for` loop that breaks or returns early,
    /// runs no hook. To release a resource however the iteration ends, create it inside
    /// ``AsyncSequences/Deferred`` so each iteration gets its own, capture it in a hook there, and
    /// free it in its `deinit`: the iteration's sequence and iterator are its only owners.
    ///
    /// ## Example
    /// ```swift
    /// for try await value in Just(1).handleEvents(receiveOutput: { print("Saw value: \($0)") }) {
    ///     print("Received: \(value)")
    /// }
    /// ```
    ///
    /// - Parameters:
    ///   - receiveMakeIterator: A closure that is invoked when an iterator is requested from this sequence, after the
    ///     upstream's iterator has been created. For `PassthroughSubject` and `CurrentValueSubject`, this means the
    ///     consumer is already subscribed when the closure runs.
    ///   - receiveNext: A closure that is invoked when the next element is requested from this sequence. The closure can throw errors.
    ///   - receiveOutput: A closure that is invoked when the upstream emits a successful output. The closure can throw errors.
    ///   - receiveError: A closure that is invoked when the upstream emits an error. The closure can throw errors.
    ///   - receiveComplete: A closure that is invoked when the upstream completes. The closure can throw errors.
    ///   - receiveCancel: A closure that is invoked when the sequence is cancelled. The closure can throw errors.
    ///
    /// - Returns: An async sequence that performs the side-effects for the specified events.
    ///
    /// - Note: The returned sequence forwards all events from the upstream.
    public func handleEvents(
        @_implicitSelfCapture receiveMakeIterator: (@Sendable () -> Void)? = nil,
        @_inheritActorContext @_implicitSelfCapture receiveNext: (
            @Sendable () async throws -> Void
        )? = nil,
        @_inheritActorContext @_implicitSelfCapture receiveOutput: (
            @Sendable (Element) async throws -> Void
        )? = nil,
        @_inheritActorContext @_implicitSelfCapture receiveError: (
            @Sendable (Error) async throws -> Void
        )? = nil,
        @_inheritActorContext @_implicitSelfCapture receiveComplete: (
            @Sendable () async throws -> Void
        )? = nil,
        @_inheritActorContext @_implicitSelfCapture receiveCancel: (
            @Sendable () async throws -> Void
        )? = nil
    ) -> AsyncSequences.HandleEvents<Self> {
        AsyncSequences.HandleEvents(
            upstream: self, receiveMakeIterator: receiveMakeIterator, receiveNext: receiveNext,
            receiveOutput: receiveOutput, receiveError: receiveError,
            receiveComplete: receiveComplete, receiveCancel: receiveCancel)
    }
}

