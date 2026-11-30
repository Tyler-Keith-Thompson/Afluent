//
//  URLSessionTaskDelegateTests.swift
//  Afluent
//

// The library's own condition for the URLSession additions. These run against a loopback server,
// so URLSession's own HTTP code runs, on Linux as on Apple platforms.
#if canImport(Darwin) || canImport(FoundationNetworking)
    import Foundation
    #if canImport(FoundationNetworking)
        import FoundationNetworking
    #endif
    #if canImport(OHHTTPStubs)
        import OHHTTPStubs
    #endif
    import Testing

    @testable import Afluent

    @Suite(.timeLimit(.minutes(1)))
    struct URLSessionTaskDelegateTests {
        /// Records each redirect it is asked about, and follows it or refuses it.
        final class RedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
            let follows: Bool
            let redirects = CriticalState<[URL]>([])

            init(follows: Bool) {
                self.follows = follows
            }

            func urlSession(
                _ session: URLSession, task: URLSessionTask,
                willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                completionHandler: @escaping @Sendable (URLRequest?) -> Void
            ) {
                redirects.withCriticalRegion { $0.append(request.url ?? URL(fileURLWithPath: "/")) }
                completionHandler(follows ? request : nil)
            }
        }

        @Test("The task delegate hears of a redirect, and the work loads where it leads")
        func delegateHearsRedirect() async throws {
            let server = try LoopbackHTTPServer(["/start": .redirect(to: "/end"), "/end": .ok("done")])
            // A session of its own: on Apple platforms OHHTTPStubs, which other suites turn on
            // while this one runs, answers every session it hasn't been turned off for.
            let configuration = URLSessionConfiguration.ephemeral
            #if canImport(OHHTTPStubs)
                HTTPStubs.setEnabled(false, for: configuration)
            #endif
            let session = URLSession(configuration: configuration)
            defer { session.invalidateAndCancel() }
            defer { server.stop() }
            let delegate = RedirectDelegate(follows: true)
            let expectedRedirects = [server.url("/end")]
            let expectedBody = "done"

            let actual = try await session
                .deferredDataTask(for: URLRequest(url: server.url("/start")), delegate: delegate)
                .execute()

            let actualRedirects = delegate.redirects.withCriticalRegion { $0 }
            #expect(actualRedirects == expectedRedirects)
            #expect(String(decoding: actual.data, as: UTF8.self) == expectedBody)
        }

        @Test("deferredDataTask(from:delegate:) gives the task the delegate too")
        func urlFormHearsRedirect() async throws {
            let server = try LoopbackHTTPServer(["/start": .redirect(to: "/end"), "/end": .ok("done")])
            // A session of its own: on Apple platforms OHHTTPStubs, which other suites turn on
            // while this one runs, answers every session it hasn't been turned off for.
            let configuration = URLSessionConfiguration.ephemeral
            #if canImport(OHHTTPStubs)
                HTTPStubs.setEnabled(false, for: configuration)
            #endif
            let session = URLSession(configuration: configuration)
            defer { session.invalidateAndCancel() }
            defer { server.stop() }
            let delegate = RedirectDelegate(follows: true)
            let expectedRedirects = [server.url("/end")]

            _ = try await session
                .deferredDataTask(from: server.url("/start"), delegate: delegate)
                .execute()

            let actualRedirects = delegate.redirects.withCriticalRegion { $0 }
            #expect(actualRedirects == expectedRedirects)
        }

        @Test("A redirect the task delegate refuses is the response")
        func refusedRedirectIsTheResponse() async throws {
            let server = try LoopbackHTTPServer(["/start": .redirect(to: "/end"), "/end": .ok("done")])
            // A session of its own: on Apple platforms OHHTTPStubs, which other suites turn on
            // while this one runs, answers every session it hasn't been turned off for.
            let configuration = URLSessionConfiguration.ephemeral
            #if canImport(OHHTTPStubs)
                HTTPStubs.setEnabled(false, for: configuration)
            #endif
            let session = URLSession(configuration: configuration)
            defer { session.invalidateAndCancel() }
            defer { server.stop() }
            let delegate = RedirectDelegate(follows: false)
            let expectedStatus = 302

            let actual = try await session
                .deferredDataTask(for: URLRequest(url: server.url("/start")), delegate: delegate)
                .execute()

            let actualStatus = (actual.response as? HTTPURLResponse)?.statusCode
            #expect(actualStatus == expectedStatus)
        }

        @Test("Each execution makes a new task, which asks the delegate again")
        func eachExecutionAsksAgain() async throws {
            let server = try LoopbackHTTPServer(["/start": .redirect(to: "/end"), "/end": .ok("done")])
            // A session of its own: on Apple platforms OHHTTPStubs, which other suites turn on
            // while this one runs, answers every session it hasn't been turned off for.
            let configuration = URLSessionConfiguration.ephemeral
            #if canImport(OHHTTPStubs)
                HTTPStubs.setEnabled(false, for: configuration)
            #endif
            let session = URLSession(configuration: configuration)
            defer { session.invalidateAndCancel() }
            defer { server.stop() }
            let delegate = RedirectDelegate(follows: true)
            let sut = session
                .deferredDataTask(for: URLRequest(url: server.url("/start")), delegate: delegate)
            let expectedRedirects = [server.url("/end"), server.url("/end")]

            _ = try await sut.execute()
            _ = try await sut.execute()

            let actualRedirects = delegate.redirects.withCriticalRegion { $0 }
            #expect(actualRedirects == expectedRedirects)
        }

        @Test("Cancelling the work while its request waits cancels the data task")
        func cancellingInFlightCancelsTheTask() async throws {
            let server = try LoopbackHTTPServer(["/hold": .hold])
            // A session of its own: on Apple platforms OHHTTPStubs, which other suites turn on
            // while this one runs, answers every session it hasn't been turned off for.
            let configuration = URLSessionConfiguration.ephemeral
            #if canImport(OHHTTPStubs)
                HTTPStubs.setEnabled(false, for: configuration)
            #endif
            let session = URLSession(configuration: configuration)
            defer { session.invalidateAndCancel() }
            defer { server.stop() }
            let sut = session
                .deferredDataTask(for: URLRequest(url: server.url("/hold")), delegate: RedirectDelegate(follows: true))
            let expected = URLError.Code.cancelled

            let task = Task { try await sut.execute() }
            for await path in server.requests where path == "/hold" { break }
            task.cancel()

            let actual = await #expect(throws: URLError.self) { try await task.value }
            #expect(actual?.code == expected)
        }

        @Test("Work run by a task already cancelled throws CancellationError and sends no request")
        func cancelledBeforeStartSendsNothing() async throws {
            let server = try LoopbackHTTPServer(["/end": .ok("done")])
            // A session of its own: on Apple platforms OHHTTPStubs, which other suites turn on
            // while this one runs, answers every session it hasn't been turned off for.
            let configuration = URLSessionConfiguration.ephemeral
            #if canImport(OHHTTPStubs)
                HTTPStubs.setEnabled(false, for: configuration)
            #endif
            let session = URLSession(configuration: configuration)
            defer { session.invalidateAndCancel() }
            let sut = session
                .deferredDataTask(for: URLRequest(url: server.url("/end")), delegate: RedirectDelegate(follows: true))
            let expectedRequests: [String] = []

            let task = Task {
                withUnsafeCurrentTask { $0?.cancel() }
                return try await sut.execute()
            }

            await #expect(throws: CancellationError.self) { try await task.value }
            server.stop()
            var actualRequests = [String]()
            for await path in server.requests { actualRequests.append(path) }
            #expect(actualRequests == expectedRequests)
        }

        @Test("A host that refuses the connection fails the work with a URLError")
        func refusedConnectionThrows() async throws {
            let server = try LoopbackHTTPServer([:])
            // A session of its own: on Apple platforms OHHTTPStubs, which other suites turn on
            // while this one runs, answers every session it hasn't been turned off for.
            let configuration = URLSessionConfiguration.ephemeral
            #if canImport(OHHTTPStubs)
                HTTPStubs.setEnabled(false, for: configuration)
            #endif
            let session = URLSession(configuration: configuration)
            defer { session.invalidateAndCancel() }
            let url = server.url("/end")
            server.stop()
            let sut = session.deferredDataTask(for: URLRequest(url: url), delegate: RedirectDelegate(follows: true))

            await #expect(throws: URLError.self) { try await sut.execute() }
        }
    }
#endif
