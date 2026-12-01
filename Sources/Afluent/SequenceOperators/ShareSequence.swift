//===----------------------------------------------------------------------===//
//
// This source file is part of the Swift Async Algorithms open source project
//
// Copyright (c) 2022 Apple Inc. and the Swift project authors
// Licensed under Apache License v2.0 with Runtime Library Exception
//
// See https://swift.org/LICENSE.txt for license information
//
//===----------------------------------------------------------------------===//

//
//  ShareSequence.swift
//  Afluent
//
//  Modified by Tyler Thompson on 9/29/24.
//

extension AsyncSequence where Self: Sendable, Element: Sendable {
    /// Returns a sequence that multicasts elements to multiple concurrent consumers.
    ///
    /// This operator enables multicasting of values from the upstream sequence to
    /// multiple consumers that iterate concurrently. Each consumer sees the same
    /// sequence of elements, and elements are only fetched once from the upstream
    /// sequence.
    ///
    /// `broadcast` creates a new shared sequence that manages buffering and
    /// distribution of elements to all active iterators. A consumer receives the
    /// elements the shared sequence reads from the upstream after the consumer
    /// creates its iterator; elements already read and handed out are not replayed.
    ///
    /// The `broadcast` and `share` operators are functionally equivalent and
    /// can be used interchangeably.
    ///
    /// ## Example
    /// ```swift
    /// // Create an AsyncStream that emits 3 random values between 1 and 5
    /// let upstream = AsyncStream<Int> { continuation in
    ///     continuation.yield(Int.random(in: 1...5))
    ///     continuation.yield(Int.random(in: 1...5))
    ///     continuation.yield(Int.random(in: 1...5))
    ///     continuation.finish()
    /// }
    ///
    /// let sharedSequence = upstream.broadcast()
    ///
    /// async let firstConsumer = Task {
    ///     for await value in sharedSequence {
    ///         print("First consumer received \(value)")
    ///     }
    ///     // prints the values the shared sequence reads after this consumer subscribed
    /// }
    ///
    /// async let secondConsumer = Task {
    ///     for await value in sharedSequence {
    ///         print("Second consumer received \(value)")
    ///     }
    ///     // prints the values the shared sequence reads after this consumer subscribed
    /// }
    ///
    /// // A consumer that subscribes after the shared sequence has handed out values misses them.
    /// await firstConsumer.value
    /// await secondConsumer.value
    /// ```
    ///
    /// - Parameters: None
    /// - Returns: An `AsyncBroadcastSequence` that multicasts elements to multiple consumers concurrently.
    public func broadcast() -> AsyncBroadcastSequence<Self> {
        AsyncBroadcastSequence(self)
    }

    /// Returns a sequence that multicasts elements to multiple concurrent consumers.
    ///
    /// This operator is an alias for `broadcast()`, providing identical behavior.
    /// It enables multicasting of values from the upstream sequence to multiple
    /// concurrent consumers without duplicating upstream work. A consumer receives
    /// the elements the shared sequence reads from the upstream after the consumer
    /// creates its iterator; elements already read and handed out are not replayed.
    ///
    /// ## Example
    /// ```swift
    /// // Create an AsyncStream that emits 3 random values between 1 and 5
    /// let upstream = AsyncStream<Int> { continuation in
    ///     continuation.yield(Int.random(in: 1...5))
    ///     continuation.yield(Int.random(in: 1...5))
    ///     continuation.yield(Int.random(in: 1...5))
    ///     continuation.finish()
    /// }
    ///
    /// let sharedSequence = upstream.share()
    ///
    /// async let firstConsumer = Task {
    ///     for await value in sharedSequence {
    ///         print("First consumer received \(value)")
    ///     }
    ///     // prints the values the shared sequence reads after this consumer subscribed
    /// }
    ///
    /// async let secondConsumer = Task {
    ///     for await value in sharedSequence {
    ///         print("Second consumer received \(value)")
    ///     }
    ///     // prints the values the shared sequence reads after this consumer subscribed
    /// }
    ///
    /// // A consumer that subscribes after the shared sequence has handed out values misses them.
    /// await firstConsumer.value
    /// await secondConsumer.value
    /// ```
    ///
    /// - Parameters: None
    /// - Returns: An `AsyncBroadcastSequence` that multicasts elements to multiple consumers concurrently.
    public func share() -> AsyncBroadcastSequence<Self> {
        AsyncBroadcastSequence(self)
    }
}

/// An async sequence that multicasts elements from an upstream sequence to multiple concurrent consumers.
///
/// `AsyncBroadcastSequence` shares a single upstream sequence and distributes its elements
/// to all active consumers. This allows multiple async iterators to receive the same sequence
/// of elements without triggering duplicate work or repeated upstream iteration.
///
/// This type is typically produced by the `broadcast()` or `share()` operators on async sequences,
/// and is useful in scenarios where multiple tasks need to observe the same stream of values concurrently.
public struct AsyncBroadcastSequence<Base: AsyncSequence>: Sendable
where Base: Sendable, Base.Element: Sendable {
    /// No continuation is resumed while `state`'s lock is held. A waiting iterator's cancellation handler runs under
    /// its task's lock and takes `state`'s, and resuming a continuation takes the task's lock, so a resume inside the
    /// critical region could deadlock against a concurrent cancellation. The mutators return the `Resumption`s they
    /// settle, and the static wrappers resume them once the region ends.
    struct State: Sendable {
        /// A waiting continuation and the result it is owed, resumed after the lock is released.
        struct Resumption: Sendable {
            let continuation: UnsafeContinuation<Result<Element?, Error>, Never>
            let result: Result<Element?, Error>

            func resume() { continuation.resume(returning: result) }
        }

        enum Terminal {
            case failure(Error)
            case finished
        }

        struct Side {
            var buffer = FIFOQueue<Element>()
            var terminal: Terminal?
            var continuation: UnsafeContinuation<Result<Element?, Error>, Never>?

            /// Hands the waiting continuation its next element or the end, if either is ready, for the caller to resume
            /// after the lock is released.
            mutating func drain() -> Resumption? {
                if let continuation, let element = buffer.popFirst() {
                    self.continuation = nil
                    return Resumption(continuation: continuation, result: .success(element))
                } else if let terminal, let continuation {
                    self.continuation = nil
                    switch terminal {
                        case .failure(let error):
                            self.terminal = .finished
                            return Resumption(continuation: continuation, result: .failure(error))
                        case .finished:
                            return Resumption(continuation: continuation, result: .success(nil))
                    }
                }
                return nil
            }

            mutating func cancel() -> Resumption? {
                buffer.removeAll()
                terminal = .finished
                return drain()
            }

            mutating func next(_ continuation: UnsafeContinuation<Result<Element?, Error>, Never>) -> Resumption? {
                assert(self.continuation == nil)  // presume that the sides are NOT sendable iterators...
                self.continuation = continuation
                return drain()
            }

            mutating func emit(_ result: Result<Element?, Error>) -> Resumption? {
                switch result {
                    case .success(let element):
                        if let element {
                            buffer.append(element)
                        } else {
                            terminal = .finished
                        }
                    case .failure(let error):
                        terminal = .failure(error)
                }
                return drain()
            }
        }

        var id = 0
        var sides = [Int: Side]()
        /// The upstream's terminal event, once it has been emitted. A side established afterwards starts with it,
        /// so an iterator created after the upstream finished (or failed) completes instead of waiting forever.
        var terminal: Terminal?

        init() {}

        mutating func establish() -> Int {
            defer { id += 1 }
            var side = Side()
            side.terminal = terminal
            sides[id] = side
            return id
        }

        static func establish(_ state: CriticalState<State>) -> Int {
            state.withCriticalRegion { $0.establish() }
        }

        mutating func cancel(_ id: Int) -> Resumption? {
            guard var side = sides.removeValue(forKey: id) else { return nil }
            return side.cancel()
        }

        static func cancel(_ state: CriticalState<State>, id: Int) {
            state.withCriticalRegion { $0.cancel(id) }?.resume()
        }

        mutating func next(
            _ id: Int, continuation: UnsafeContinuation<Result<Element?, Error>, Never>
        ) -> Resumption? {
            // A side cancelled before its iterator asked for an element is already gone; it ends rather than
            // leaving the continuation unresumed.
            guard sides[id] != nil else {
                return Resumption(continuation: continuation, result: .success(nil))
            }
            return sides[id]!.next(continuation)
        }

        static func next(_ state: CriticalState<State>, id: Int) async -> Result<
            Element?, Error
        > {
            await withUnsafeContinuation { continuation in
                state.withCriticalRegion { $0.next(id, continuation: continuation) }?.resume()
            }
        }

        /// Hands `result` to every side and returns the waits it settled, to resume after the lock.
        mutating func emit(_ result: Result<Element?, Error>) -> [Resumption] {
            switch result {
                case .success(nil): terminal = .finished
                case .failure(let error): terminal = .failure(error)
                case .success: break
            }
            var resumptions = [Resumption]()
            for id in Array(sides.keys) {
                if let resumption = sides[id]!.emit(result) { resumptions.append(resumption) }
            }
            return resumptions
        }

        static func emit(_ state: CriticalState<State>, result: Result<Element?, Error>) {
            let resumptions = state.withCriticalRegion { $0.emit(result) }
            for resumption in resumptions { resumption.resume() }
        }
    }

    struct Iteration {
        enum Status {
            case initial(Base)
            case iterating(Task<Void, Never>)
            case terminal
        }

        var status: Status

        init(_ base: Base) {
            status = .initial(base)
        }

        static func task(_ state: CriticalState<State>, base: Base) -> Task<Void, Never> {
            Task {
                do {
                    for try await element in base {
                        State.emit(state, result: .success(element))
                    }
                    State.emit(state, result: .success(nil))
                } catch {
                    State.emit(state, result: .failure(error))
                }
            }
        }

        mutating func start(_ state: CriticalState<State>) -> Bool {
            switch status {
                case .terminal:
                    return false
                case .initial(let base):
                    status = .iterating(Iteration.task(state, base: base))
                default:
                    break
            }
            return true
        }

        /// Ends the iteration and returns the task that was iterating the base, for the caller to cancel once it
        /// has left the critical region.
        mutating func cancel() -> Task<Void, Never>? {
            defer { status = .terminal }
            guard case .iterating(let task) = status else { return nil }
            return task
        }

        static func start(
            _ iteration: CriticalState<Iteration>, state: CriticalState<State>
        ) -> Bool {
            iteration.withCriticalRegion { $0.start(state) }
        }

        static func cancel(_ iteration: CriticalState<Iteration>) {
            // Cancelling runs the base's cancellation handlers inline, so it happens outside the region.
            iteration.withCriticalRegion { $0.cancel() }?.cancel()
        }
    }

    let state: CriticalState<State>
    let iteration: CriticalState<Iteration>

    init(_ base: Base) {
        state = CriticalState(State())
        iteration = CriticalState(Iteration(base))
    }
}

extension AsyncBroadcastSequence: AsyncSequence {
    public typealias Element = Base.Element

    public struct Iterator: AsyncIteratorProtocol {
        final class Context {
            let state: CriticalState<State>
            var iteration: CriticalState<Iteration>
            let id: Int

            init(_ state: CriticalState<State>, _ iteration: CriticalState<Iteration>)
            {
                self.state = state
                self.iteration = iteration
                self.id = State.establish(state)
            }

            deinit {
                State.cancel(state, id: id)
                if iteration.isKnownUniquelyReferenced() {
                    Iteration.cancel(iteration)
                }
            }

            func next() async rethrows -> Element? {
                guard Iteration.start(iteration, state: state) else {
                    return nil
                }
                defer {
                    if Task.isCancelled && iteration.isKnownUniquelyReferenced() {
                        Iteration.cancel(iteration)
                    }
                }
                return try await withTaskCancellationHandler {
                    let result = await State.next(state, id: id)
                    return try result._rethrowGet()
                } onCancel: { [state, id] in
                    State.cancel(state, id: id)
                }
            }
        }

        let context: Context

        init(_ state: CriticalState<State>, _ iteration: CriticalState<Iteration>) {
            context = Context(state, iteration)
        }

        public mutating func next() async rethrows -> Element? {
            try await context.next()
        }
    }

    public func makeAsyncIterator() -> Iterator {
        Iterator(state, iteration)
    }
}

@available(*, unavailable)
extension AsyncBroadcastSequence.Iterator: Sendable {}

