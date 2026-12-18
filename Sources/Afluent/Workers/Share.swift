//
//  Share.swift
//
//
//  Created by Tyler Thompson on 10/27/23.
//

import Foundation

extension Workers {
    actor Share<Upstream: AsynchronousUnitOfWork, Success: Sendable>: AsynchronousUnitOfWork
    where Upstream.Success == Success {
        let state = TaskState<Success>()
        let upstream: Upstream
        /// Runs when the work ends and when it is cancelled, so it may run more than once.
        private let onEnd: (@Sendable (Share) -> Void)?
        private lazy var task = Task {
            defer { onEnd?(self) }
            return try await upstream.operation()
        }

        init(upstream: Upstream, onEnd: (@Sendable (Share) -> Void)? = nil) {
            self.upstream = upstream
            self.onEnd = onEnd
        }

        public var result: Result<Success, Error> {
            get async {
                await task.result
            }
        }

        public func _operation() async throws -> AsynchronousOperation<Success> {
            AsynchronousOperation { [weak self] in
                guard let self else { throw CancellationError() }
                return try await self.task.value
            }
        }

        @discardableResult public func execute() async throws -> Success {
            try await result.get()
        }

        public nonisolated func run() {
            // Only starts the shared work; callers read its result, and its error, through execute().
            _ = Task { try await task.value }
        }

        public nonisolated func cancel() {
            state.cancel()
            // Here as well as when the task ends: a caller arriving before then would join work that can only throw.
            onEnd?(self)
            Task { await task.cancel() }
        }
    }
}

extension AsynchronousUnitOfWork {
    /// Shares the result of this unit of work among multiple subscribers, ensuring the upstream operation is only performed once.
    ///
    /// Use this operator to avoid duplicate work when multiple parts of your code need the result of the same asynchronous operation.
    ///
    /// ## Example
    /// ```swift
    /// let sharedTask = DeferredTask { UUID() }
    ///     .share()
    ///
    /// async let value1 = sharedTask.execute()
    /// async let value2 = sharedTask.execute()
    /// let (a, b) = try await (value1, value2)
    /// // 'a' and 'b' are guaranteed to be the same UUID instance
    /// ```
    ///
    /// - Returns: An `AsynchronousUnitOfWork` that shares a single execution among all subscribers.
    /// - Note: The upstream operation runs only once, regardless of the number of calls to `execute()`.
    public func share() -> some AsynchronousUnitOfWork<Success> & Actor {
        Workers.Share(upstream: self)
    }
}
