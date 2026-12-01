//
//  Encode.swift
//
//
//  Created by Tyler Thompson on 10/28/23.
//

import Foundation

/// An encoder that turns a whole `Encodable` value into its encoded form, such as `Data`.
///
/// `JSONEncoder` and `PropertyListEncoder` conform. A file that imports both Afluent and Combine
/// sees two protocols named `TopLevelEncoder`; spell this one `Afluent.TopLevelEncoder` there.
public protocol TopLevelEncoder<Output> {
    /// The encoded form the encoder writes, such as `Data`.
    associatedtype Output

    /// Encodes a value.
    ///
    /// - Parameter value: The value to encode.
    /// - Returns: The encoded value.
    /// - Throws: Whatever error the encoder throws when it can't encode `value`.
    func encode<T: Encodable>(_ value: T) throws -> Output
}

extension JSONEncoder: TopLevelEncoder {}

extension PropertyListEncoder: TopLevelEncoder {}

extension Workers {
    struct Encode<Upstream: AsynchronousUnitOfWork, Encoder: TopLevelEncoder, Success: Sendable>:
        AsynchronousUnitOfWork
    where Success == Encoder.Output, Upstream.Success: Encodable {
        let state = TaskState<Success>()
        let upstream: Upstream
        let encode: SynchronizedFunction<Upstream.Success, Success>

        init(upstream: Upstream, encoder: Encoder) {
            self.upstream = upstream
            encode = SynchronizedFunction { try encoder.encode($0) }
        }

        func _operation() async throws -> AsynchronousOperation<Success> {
            AsynchronousOperation { [encode, upstream] in
                try encode(await upstream.operation())
            }
        }
    }
}

extension AsynchronousUnitOfWork {
    /// Encodes the successful output value from the upstream `AsynchronousUnitOfWork` using the provided encoder.
    ///
    /// Use this operator when you want to transform an encodable output (such as a model or primitive value) into an encoded form (like Data) using a given encoder (e.g., JSONEncoder).
    ///
    /// ## Example
    /// ```swift
    /// struct Person: Encodable { let name: String }
    /// let work = DeferredTask { Person(name: "Alice") }
    /// let encoded: some AsynchronousUnitOfWork<Data> = work.encode(encoder: JSONEncoder())
    /// let data = try await encoded.execute()
    /// // 'data' now contains the encoded JSON representation of the Person
    /// ```
    ///
    /// - Parameter encoder: The encoder to use for encoding the successful output value.
    /// - Returns: An `AsynchronousUnitOfWork` emitting the encoded value as output of type `E.Output`.
    /// - Note: The returned unit of work will fail if the encoding process throws an error.
    /// - Note: Where Combine is also imported, write the encoder's protocol as
    ///   `Afluent.TopLevelEncoder`.
    public func encode<E: TopLevelEncoder>(encoder: E) -> some AsynchronousUnitOfWork<E.Output>
    where Success: Encodable, E.Output: Sendable {
        Workers.Encode(upstream: self, encoder: encoder)
    }
}
