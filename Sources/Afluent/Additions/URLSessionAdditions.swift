// URLSession is Foundation's on Apple platforms and FoundationNetworking's elsewhere; WASI's SDK
// has neither, so the check names where the type lives rather than a list of operating systems.
#if canImport(Darwin) || canImport(FoundationNetworking)
    //
    //  URLSessionAdditions.swift
    //
    //
    //  Created by Tyler Thompson on 10/29/23.
    //

    import Foundation
    #if canImport(FoundationNetworking)
        import FoundationNetworking
    #endif

    extension URLSession {
        /// Returns a deferred data task that wraps a URL session data task for a given URL.
        ///
        /// Each execution makes and resumes a new data task.
        ///
        /// - Parameter url: The URL to load.
        /// - Returns: A unit of work giving the body and response.
        /// - Throws: The `URLError` the data task failed with. Cancelling the task that awaits
        ///   `execute()` while the request is in flight cancels the data task, which throws
        ///   `URLError(.cancelled)`, not `CancellationError`. Check `Task.isCancelled` to tell a
        ///   cancellation from a network failure. A task cancelled before the work runs throws
        ///   `CancellationError` and makes no data task. Once cancelled, the instance stays
        ///   cancelled: every later `execute()` on it throws `CancellationError` without sending a
        ///   request, so build a new one per call.
        public func deferredDataTask(from url: URL) -> some AsynchronousUnitOfWork<
            (data: Data, response: URLResponse)
        > {
            DeferredTask {
                try await data(from: url)
            }
        }

        /// Returns a deferred data task that wraps a URL session data task for a given request.
        ///
        /// Each execution makes and resumes a new data task.
        ///
        /// - Parameter urlRequest: The request to load.
        /// - Returns: A unit of work giving the body and response.
        /// - Throws: The `URLError` the data task failed with. Cancelling the task that awaits
        ///   `execute()` while the request is in flight cancels the data task, which throws
        ///   `URLError(.cancelled)`, not `CancellationError`. Check `Task.isCancelled` to tell a
        ///   cancellation from a network failure. A task cancelled before the work runs throws
        ///   `CancellationError` and makes no data task. Once cancelled, the instance stays
        ///   cancelled: every later `execute()` on it throws `CancellationError` without sending a
        ///   request, so build a new one per call.
        public func deferredDataTask(for urlRequest: URLRequest) -> some AsynchronousUnitOfWork<
            (data: Data, response: URLResponse)
        > {
            DeferredTask {
                try await data(for: urlRequest)
            }
        }

        /// Returns a deferred data task for a given URL whose task has its own delegate.
        ///
        /// The delegate becomes the data task's own `delegate`, so it hears about that task's
        /// redirects, authentication challenges and metrics on Apple platforms and on Linux. The
        /// session's delegate stays as it is. Each execution makes and resumes a new task. Linux's
        /// Foundation calls the completion-handler forms of the delegate methods, so implement those.
        ///
        /// ## Example
        /// ```swift
        /// final class RefuseRedirects: NSObject, URLSessionTaskDelegate, Sendable {
        ///     func urlSession(
        ///         _ session: URLSession, task: URLSessionTask,
        ///         willPerformHTTPRedirection response: HTTPURLResponse,
        ///         newRequest request: URLRequest,
        ///         completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ///     ) {
        ///         completionHandler(nil)
        ///     }
        /// }
        ///
        /// let (data, response) = try await URLSession.shared
        ///     .deferredDataTask(from: url, delegate: RefuseRedirects())
        ///     .execute()
        /// ```
        ///
        /// - Parameters:
        ///   - url: The URL to load.
        ///   - delegate: The delegate of each task the unit of work makes.
        /// - Returns: A unit of work giving the body and response.
        /// - Throws: The `URLError` the data task failed with. Cancelling the task that awaits
        ///   `execute()` while the request is in flight cancels the data task, which throws
        ///   `URLError(.cancelled)`, not `CancellationError`. Check `Task.isCancelled` to tell a
        ///   cancellation from a network failure. A task cancelled before the work runs throws
        ///   `CancellationError` and makes no data task. Once cancelled, the instance stays
        ///   cancelled: every later `execute()` on it throws `CancellationError` without sending a
        ///   request, so build a new one per call.
        public func deferredDataTask(
            from url: URL, delegate: some URLSessionTaskDelegate & Sendable
        ) -> some AsynchronousUnitOfWork<(data: Data, response: URLResponse)> {
            deferredDataTask(for: URLRequest(url: url), delegate: delegate)
        }

        /// Returns a deferred data task for a given request whose task has its own delegate.
        ///
        /// The delegate becomes the data task's own `delegate`, so it hears about that task's
        /// redirects, authentication challenges and metrics on Apple platforms and on Linux. The
        /// session's delegate stays as it is. Each execution makes and resumes a new task. Linux's
        /// Foundation calls the completion-handler forms of the delegate methods, so implement those.
        ///
        /// ## Example
        /// ```swift
        /// final class RedirectLog: NSObject, URLSessionTaskDelegate, Sendable {
        ///     func urlSession(
        ///         _ session: URLSession, task: URLSessionTask,
        ///         willPerformHTTPRedirection response: HTTPURLResponse,
        ///         newRequest request: URLRequest,
        ///         completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ///     ) {
        ///         print("Redirected to \(request.url?.absoluteString ?? "")")
        ///         completionHandler(request)
        ///     }
        /// }
        ///
        /// let (data, response) = try await URLSession.shared
        ///     .deferredDataTask(for: URLRequest(url: url), delegate: RedirectLog())
        ///     .execute()
        /// ```
        ///
        /// - Parameters:
        ///   - urlRequest: The request to load.
        ///   - delegate: The delegate of each task the unit of work makes.
        /// - Returns: A unit of work giving the body and response.
        /// - Throws: The `URLError` the data task failed with. Cancelling the task that awaits
        ///   `execute()` while the request is in flight cancels the data task, which throws
        ///   `URLError(.cancelled)`, not `CancellationError`. Check `Task.isCancelled` to tell a
        ///   cancellation from a network failure. A task cancelled before the work runs throws
        ///   `CancellationError` and makes no data task. Once cancelled, the instance stays
        ///   cancelled: every later `execute()` on it throws `CancellationError` without sending a
        ///   request, so build a new one per call.
        public func deferredDataTask(
            for urlRequest: URLRequest, delegate: some URLSessionTaskDelegate & Sendable
        ) -> some AsynchronousUnitOfWork<(data: Data, response: URLResponse)> {
            DeferredTask {
                try await self.data(for: urlRequest, taskDelegate: delegate)
            }
        }
    }

    extension URLSession {
        // `data(for:delegate:)` would be the shorter body, but swift-corelibs-foundation 6.4.3
        // keeps that delegate only in its task registry (URLSession.swift:735-746) and asks
        // `task.delegate`, which nothing then sets, about redirects (HTTPURLProtocol.swift:474-490),
        // so on Linux the delegate never hears of one. A completion-handler task whose `delegate`
        // is set before `resume()` is asked on both platforms. Once corelibs sets `task.delegate`
        // for `data(for:delegate:)`, this can become a call to it.
        fileprivate func data(
            for request: URLRequest, taskDelegate: some URLSessionTaskDelegate & Sendable
        ) async throws -> (data: Data, response: URLResponse) {
            // The task, once made, and whether the work was cancelled before it was. The
            // cancellation handler runs synchronously on any thread, so a lock rather than an
            // actor, whose hop would let the task start after cancellation.
            let state = CriticalState<(task: URLSessionDataTask?, cancelled: Bool)>((nil, false))
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    let task = dataTask(with: request) { data, response, error in
                        continuation.resume(
                            with: Result { try Self.dataTaskResult(data, response, error) })
                    }
                    task.delegate = taskDelegate
                    let cancelled = state.withCriticalRegion { state in
                        state.task = task
                        return state.cancelled
                    }
                    // Resumed even when already cancelled, so the completion handler runs and
                    // ends the wait with URLError(.cancelled), as a task cancelled later does.
                    task.resume()
                    if cancelled { task.cancel() }
                }
            } onCancel: {
                state.withCriticalRegion { state in
                    state.cancelled = true
                    return state.task
                }?.cancel()
            }
        }
    }

    extension URLSession {
        /// The value or error a data task's completion handler was called with.
        fileprivate static func dataTaskResult(
            _ data: Data?, _ response: URLResponse?, _ error: (any Error)?
        ) throws -> (data: Data, response: URLResponse) {
            switch (data, response, error) {
                case (_, _, let error?): throw error
                case (let data, let response?, nil): return (data ?? Data(), response)
                // URLSession calls back with a response or an error; this covers neither.
                case (_, nil, nil): throw URLError(.badServerResponse)
            }
        }
    }
#endif
