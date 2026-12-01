//
//  Decode.swift
//
//
//  Created by Tyler Thompson on 10/28/23.
//

import Foundation

/// A decoder that turns a whole encoded value, such as `Data`, into a `Decodable` type.
///
/// `JSONDecoder` and `PropertyListDecoder` conform. A file that imports both Afluent and Combine
/// sees two protocols named `TopLevelDecoder`; spell this one `Afluent.TopLevelDecoder` there.
public protocol TopLevelDecoder<Input> {
    /// The encoded form the decoder reads, such as `Data`.
    associatedtype Input

    /// Decodes a value of the given type from `from`.
    ///
    /// - Parameters:
    ///   - type: The type to decode.
    ///   - from: The encoded value.
    /// - Returns: The decoded value.
    /// - Throws: Whatever error the decoder throws when `from` is not a valid encoding of `type`.
    func decode<T: Decodable>(_ type: T.Type, from: Self.Input) throws -> T
}

extension JSONDecoder: TopLevelDecoder {}

extension PropertyListDecoder: TopLevelDecoder {}

extension Workers {
    struct Decode<
        Upstream: AsynchronousUnitOfWork, Decoder: TopLevelDecoder, Success: Sendable & Decodable
    >: AsynchronousUnitOfWork where Upstream.Success == Decoder.Input {
        let state = TaskState<Success>()
        let upstream: Upstream
        let decode: SynchronizedFunction<Upstream.Success, Success>

        init(upstream: Upstream, decoder: Decoder) {
            self.upstream = upstream
            decode = SynchronizedFunction { try decoder.decode(Success.self, from: $0) }
        }

        func _operation() async throws -> AsynchronousOperation<Success> {
            AsynchronousOperation { [decode, upstream] in
                try decode(await upstream.operation())
            }
        }
    }
}

extension AsynchronousUnitOfWork {
    /// Decodes the output from the upstream `AsynchronousUnitOfWork` into a model of type `T` using the given top-level decoder.
    ///
    /// This operator transforms the upstream's output by applying the specified decoder to convert the data into a `Decodable` type.
    /// The upstream's output must be compatible with the input type expected by the provided decoder (e.g., `Data` for `JSONDecoder`).
    ///
    /// ## Discussion
    /// This is typically used to decode raw data (such as JSON `Data`) emitted by an upstream asynchronous unit of work into a strongly typed model.
    /// It simplifies chaining asynchronous operations that involve fetching raw encoded data and decoding it into usable Swift types.
    ///
    /// ## Example
    /// ```swift
    /// struct User: Decodable, Sendable {
    ///     let id: Int
    ///     let name: String
    /// }
    ///
    /// let jsonDataTask: DeferredTask<Data> = DeferredTask {
    ///     // Imagine this fetches JSON data asynchronously
    ///     Data("""{"id": 1, "name": "Alice"}""".utf8)
    /// }
    ///
    /// let userTask = jsonDataTask.decode(type: User.self, decoder: JSONDecoder())
    ///
    /// let user = try await userTask.operation()
    /// print(user.name) // prints "Alice"
    /// ```
    ///
    /// - Parameters:
    ///   - type: The type `T` to decode into, conforming to the `Decodable` protocol.
    ///   - decoder: The top-level decoder `D` used for decoding the upstream data.
    ///
    /// - Returns: An `AsynchronousUnitOfWork` whose output is the decoded `T` type object.
    ///
    /// - Note: The generic constraint `Success == D.Input` ensures that the upstream unit of work emits a compatible type for the decoder.
    /// - Note: Where Combine is also imported, write the decoder's protocol as `Afluent.TopLevelDecoder`.
    public func decode<T: Decodable & Sendable, D: TopLevelDecoder>(type _: T.Type, decoder: D)
        -> some AsynchronousUnitOfWork<T> where Success == D.Input
    {
        Workers.Decode(upstream: self, decoder: decoder)
    }
}
