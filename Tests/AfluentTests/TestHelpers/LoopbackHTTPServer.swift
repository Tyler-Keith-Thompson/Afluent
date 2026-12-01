//
//  LoopbackHTTPServer.swift
//  Afluent
//

// Beside URLSession, which WASI's SDK lacks; Thread and sockets are missing there too.
#if canImport(Darwin) || canImport(FoundationNetworking)
    #if canImport(Darwin)
        import Darwin
    #elseif canImport(Glibc)
        import Glibc
    #elseif canImport(Musl)
        import Musl
    #endif
    import Foundation

    @testable import Afluent

    /// An HTTP/1.1 server on 127.0.0.1 that answers each path with a fixed reply, so URLSession's
    /// own HTTP code (and its redirects) runs in tests on every platform with sockets.
    ///
    /// OHHTTPStubs is Apple-only, and a URLProtocol stub stands in for the HTTP code whose redirect
    /// handling these tests pin, so neither fits. swift-nio would, at the cost of a dependency for
    /// one fixture that answers a few fixed requests; this needs nothing past the C library.
    final class LoopbackHTTPServer: Sendable {
        enum Reply: Sendable {
            /// 200 with this body.
            case ok(String)
            /// 302 to this path on the same server.
            case redirect(to: String)
            /// No answer: the connection stays open until the server stops.
            case hold
        }

        /// The paths requested, in order, as each request arrives.
        let requests: AsyncStream<String>
        let port: UInt16

        private let listener: Int32
        private let replies: [String: Reply]
        private let requestsContinuation: AsyncStream<String>.Continuation
        // Connections answered `.hold`, closed by `stop()`; whether `stop()` has run, so a hold that
        // arrives after it is closed at once; and whether the accept thread has finished. Behind a
        // lock: the accept thread reads and adds to them while a test calls `stop()`.
        //
        // The accept thread closes the listener itself, never `stop()`, unless the thread has
        // already finished. Closing it from `stop()` while the thread was between two `accept`
        // calls let the next socket the process opened (often the next test's listener) reuse the
        // descriptor, and the stale thread then answered that server's requests from this one's
        // replies: a 404 for a redirect, a redirect never asked about, a held request never
        // announced.
        private let held = CriticalState<(connections: [Int32], stopped: Bool, acceptorDone: Bool)>(
            ([], false, false))

        /// Starts a server that answers each path in `replies`, and any other with 404.
        init(_ replies: [String: Reply]) throws {
            self.replies = replies
            (requests, requestsContinuation) = AsyncStream.makeStream()
            let listener = socket(AF_INET, Self.streamType, 0)
            guard listener >= 0 else { throw POSIXError(.EIO) }
            self.listener = listener
            var address = sockaddr_in()
            address.sin_family = sa_family_t(AF_INET)
            address.sin_addr.s_addr = inet_addr("127.0.0.1")
            address.sin_port = 0
            let length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let bound = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, length) }
            }
            guard bound == 0, listen(listener, 16) == 0 else { throw POSIXError(.EADDRNOTAVAIL) }
            var boundAddress = sockaddr_in()
            var boundLength = length
            _ = withUnsafeMutablePointer(to: &boundAddress) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(listener, $0, &boundLength) }
            }
            port = UInt16(bigEndian: boundAddress.sin_port)
            let thread = Thread { [self] in acceptConnections() }
            thread.start()
        }

        /// The URL of `path` on this server.
        func url(_ path: String) -> URL {
            // A literal scheme and host and a path the test wrote: the URL always parses.
            URL(string: "http://127.0.0.1:\(port)\(path)")!
        }

        /// Stops accepting, so the listening socket closes, and closes every held connection.
        func stop() {
            let connections: [Int32] = held.withCriticalRegion { held in
                guard !held.stopped else { return [] }
                held.stopped = true
                if held.acceptorDone {
                    close(listener)
                } else {
                    // Under the lock, so the thread can't close the listener (and free its
                    // descriptor for reuse) between the check above and these calls. Shutting
                    // down wakes a blocked `accept` on Linux; on Darwin it doesn't, so a connection
                    // of its own wakes it. Neither blocks: the kernel completes a loopback connect
                    // into the listen backlog without the accept.
                    shutdown(listener, Int32(SHUT_RDWR))
                    wakeAcceptingThread()
                }
                return held.connections
            }
            for connection in connections {
                shutdown(connection, Int32(SHUT_RDWR))
                close(connection)
            }
            requestsContinuation.finish()
        }

        private func acceptConnections() {
            while true {
                let connection = accept(listener, nil, nil)
                let stopped = held.withCriticalRegion { held in
                    guard held.stopped || connection < 0 else { return false }
                    held.acceptorDone = true
                    if held.stopped { close(listener) }
                    return true
                }
                if stopped {
                    if connection >= 0 { close(connection) }
                    return
                }
                answer(connection)
            }
        }

        /// Connects to the listener and hangs up, so a thread blocked in `accept` returns.
        private func wakeAcceptingThread() {
            let waker = socket(AF_INET, Self.streamType, 0)
            guard waker >= 0 else { return }
            var address = sockaddr_in()
            address.sin_family = sa_family_t(AF_INET)
            address.sin_addr.s_addr = inet_addr("127.0.0.1")
            address.sin_port = port.bigEndian
            _ = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    connect(waker, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            close(waker)
        }

        private func answer(_ connection: Int32) {
            guard let path = Self.requestPath(from: connection) else {
                close(connection)
                return
            }
            let response: String
            switch replies[path] {
                case .ok(let body):
                    response = "HTTP/1.1 200 OK\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
                case .redirect(let location):
                    response = "HTTP/1.1 302 Found\r\nLocation: \(url(location).absoluteString)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                case .hold:
                    // Held before the request is announced, so a `stop()` the announcement
                    // prompts always finds it.
                    let stopped = held.withCriticalRegion { held in
                        if !held.stopped { held.connections.append(connection) }
                        return held.stopped
                    }
                    if stopped { close(connection) }
                    requestsContinuation.yield(path)
                    return
                case nil:
                    response = "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
            }
            requestsContinuation.yield(path)
            let bytes = Array(response.utf8)
            _ = bytes.withUnsafeBytes { send(connection, $0.baseAddress, $0.count, 0) }
            shutdown(connection, Int32(SHUT_RDWR))
            close(connection)
        }

        private static var streamType: Int32 {
            #if canImport(Glibc)
                Int32(SOCK_STREAM.rawValue)
            #else
                SOCK_STREAM
            #endif
        }
    }

    extension LoopbackHTTPServer {
        /// The path of the request line, read up to the end of the request's header fields.
        fileprivate static func requestPath(from connection: Int32) -> String? {
            var received = [UInt8]()
            var buffer = [UInt8](repeating: 0, count: 1024)
            while !received.ends(withHeaderTerminator: headerTerminator) {
                let count = buffer.withUnsafeMutableBytes { recv(connection, $0.baseAddress, $0.count, 0) }
                guard count > 0 else { return nil }
                received += buffer[..<count]
            }
            let requestLine = String(decoding: received, as: UTF8.self).prefix { $0 != "\r" }
            let parts = requestLine.split(separator: " ")
            return parts.count > 1 ? String(parts[1]) : nil
        }

        private static let headerTerminator = Array("\r\n\r\n".utf8)
    }

    extension [UInt8] {
        fileprivate func ends(withHeaderTerminator terminator: [UInt8]) -> Bool {
            count >= terminator.count && Array(suffix(terminator.count)) == terminator
        }
    }
#endif
