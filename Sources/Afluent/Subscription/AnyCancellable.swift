//
//  AnyCancellable.swift
//
//
//  Created by Tyler Thompson on 10/30/23.
//

import Foundation

/// A handle that cancels something when it is asked to, or when it is released.
///
/// `subscribe()` and `sink(receiveCompletion:receiveOutput:)` return one for the work they start. Hold it for as long
/// as the work should run: when the handle is deinitialized, the work is cancelled.
///
/// ```swift
/// let cancellable = someAsynchronousUnitOfWork.subscribe()
/// // To cancel explicitly:
/// cancellable.cancel()
/// // Or let `cancellable` go out of scope to cancel automatically.
/// ```
///
/// To return a handle from an API that starts and stops callbacks, make one from a closure with ``init(_:)``.
public final class AnyCancellable: Hashable, Sendable {
    public static func == (lhs: AnyCancellable, rhs: AnyCancellable) -> Bool {
        lhs === rhs
    }

    private enum Cancellation: Sendable {
        case unitOfWork(any AsynchronousUnitOfWork)
        /// The closure to run, or `nil` once a call to `cancel()` has taken it.
        case closure(CriticalState<(@Sendable () -> Void)?>)
    }

    private let cancellation: Cancellation

    init<U: AsynchronousUnitOfWork>(_ upstream: U) {
        cancellation = .unitOfWork(upstream)
    }

    /// Creates a handle that runs a closure when it is cancelled.
    ///
    /// The closure runs exactly once: on the first call to ``cancel()``, or when the handle is deinitialized if
    /// nothing cancelled it before. It runs synchronously on the thread that cancels or releases the handle, and is
    /// released once it has run.
    ///
    /// Use it to return a handle from an API that starts and stops callbacks:
    ///
    /// ```swift
    /// func observe(_ name: Notification.Name, handler: @escaping @Sendable () -> Void) -> AnyCancellable {
    ///     let id = observers.add(name, handler)
    ///     return AnyCancellable { observers.remove(id) }
    /// }
    /// ```
    ///
    /// - Parameter cancel: The closure to run on cancellation.
    public init(_ cancel: @escaping @Sendable () -> Void) {
        cancellation = .closure(CriticalState(cancel))
    }

    deinit {
        cancel()
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(ObjectIdentifier(self))
    }

    /// Cancels the unit of work, or runs the closure the handle was made with.
    ///
    /// A closure runs on the first call only. A call made while another thread is running the closure returns without
    /// waiting for it.
    ///
    /// - Important: If not called manually, cancellation will occur automatically when this instance is deinitialized.
    public func cancel() {
        switch cancellation {
            case .unitOfWork(let unitOfWork):
                unitOfWork.cancel()
            case .closure(let state):
                // Taken under the lock but run outside it, so the closure may call cancel() itself.
                let cancel = state.withCriticalRegion { $0.take() }
                cancel?()
        }
    }

    /// Stores this type-erasing cancellable instance in the specified collection.
    ///
    /// This is useful for managing multiple cancellables together, such as storing them in an array
    /// to maintain their lifetime for the duration of a scope.
    ///
    /// - Parameter collection: A range-replaceable collection of `AnyCancellable` to append to.
    /// 
    /// ```swift
    /// var cancellables: [AnyCancellable] = []
    /// someUnitOfWork.subscribe().store(in: &cancellables)
    /// ```
    public func store(in collection: inout some RangeReplaceableCollection<AnyCancellable>) {
        collection.append(self)
    }

    /// Stores this type-erasing cancellable instance in the specified set.
    ///
    /// This allows efficient management of cancellables with uniqueness guaranteed.
    ///
    /// - Parameter set: A set of `AnyCancellable` instances to insert into.
    ///
    /// ```swift
    /// var cancellableSet: Set<AnyCancellable> = []
    /// someUnitOfWork.subscribe().store(in: &cancellableSet)
    /// ```
    public func store(in set: inout Set<AnyCancellable>) {
        set.insert(self)
    }
}

extension AsynchronousUnitOfWork {
    /// Executes the current asynchronous unit of work and returns an `AnyCancellable` token to cancel the subscription.
    ///
    /// Calling this method starts the asynchronous operation immediately.
    /// The returned `AnyCancellable` instance can be held to keep the operation alive or cancelled to stop it early.
    ///
    /// - Parameter priority: Optional priority value to run the unit of work.
    /// - Returns: An `AnyCancellable` token that can be used to cancel the running operation.
    ///
    /// - Note: The operation will also be cancelled automatically when the returned token is deinitialized.
    ///
    /// Usage example:
    /// ```swift
    /// let cancellable = networkRequest.subscribe(priority: .userInitiated)
    /// // Later, if needed:
    /// cancellable.cancel()
    /// ```
    public func subscribe(priority: TaskPriority? = nil) -> AnyCancellable {
        defer { run(priority: priority) }
        return AnyCancellable(self)
    }

    /// Executes the current asynchronous unit of work and returns an AnyCancellable token to cancel the subscription
    @available(macOS 15.0, iOS 18.0, watchOS 11.0, tvOS 18.0, visionOS 2.0, *)
    public func subscribe(
        executorPreference taskExecutor: (any TaskExecutor)?, priority: TaskPriority? = nil
    ) -> AnyCancellable {
        defer { run(executorPreference: taskExecutor, priority: priority) }
        return AnyCancellable(self)
    }
}

extension AsyncSequence where Self: Sendable {
    /// Starts processing the elements of this async sequence, handling output and completion events,
    /// and returns an `AnyCancellable` token that can be used to cancel the subscription.
    ///
    /// This method allows you to asynchronously receive each element emitted by the sequence and respond
    /// to completion or failure. The stream runs until all elements are consumed, an error occurs,
    /// or cancellation is triggered via the returned token.
    ///
    /// - Parameters:
    ///   - receiveCompletion: An optional async closure invoked when the sequence completes, either normally with `.finished`
    ///                        or with an error `.failure`. Called exactly once.
    ///   - receiveOutput: An optional async throwing closure invoked for each element produced by the sequence.
    ///                    If this closure throws an error, the sequence is terminated and completion closure is called with `.failure`.
    ///
    /// - Returns: An `AnyCancellable` token that can be stored and used to cancel the ongoing subscription.
    ///
    /// Usage example:
    /// ```swift
    /// let publisher: AsyncStream<Int> = AsyncStream { continuation in
    ///     Task {
    ///         for i in 1...5 {
    ///             continuation.yield(i)
    ///             try await Task.sleep(nanoseconds: 500_000_000)
    ///         }
    ///         continuation.finish()
    ///     }
    /// }
    ///
    /// let cancellable = publisher.sink(
    ///     receiveCompletion: { completion in
    ///         switch completion {
    ///         case .finished:
    ///             print("Stream completed successfully")
    ///         case .failure(let error):
    ///             print("Stream failed with error: \(error)")
    ///         }
    ///     },
    ///     receiveOutput: { value in
    ///         print("Received value: \(value)")
    ///     }
    /// )
    ///
    /// // To cancel early:
    /// // cancellable.cancel()
    /// ```
    public func sink(
        receiveCompletion: (@Sendable (AsyncSequences.Completion<Error>) async -> Void)? = nil,
        receiveOutput: (@Sendable (Element) async throws -> Void)? = nil
    ) -> AnyCancellable {
        DeferredTask {
            do {
                for try await output in self {
                    try await receiveOutput?(output)
                }
                await receiveCompletion?(.finished)
            } catch {
                await receiveCompletion?(.failure(error))
            }
        }
        .subscribe()
    }
}

extension AsyncSequences {
    /// A type that represents the completion of a sequence, either due to a normal completion or an error.
    ///
    /// - `finished`: Indicates that the sequence completed normally without errors.
    /// - `failure`: Indicates that the sequence terminated with the specified error.
    public enum Completion<Failure: Error> {
        /// The sequence finished normally.
        case finished
        /// The sequence completed due to the indicated error.
        case failure(Failure)
    }
}
