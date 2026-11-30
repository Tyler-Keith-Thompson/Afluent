//
//  DecodeSequenceTests.swift
//
//
//  Created by Tyler Thompson on 12/10/23.
//

import Afluent
import Foundation
import Testing

struct DecodeSequenceTests {
    @Test func testDecodingSuccess() async throws {
        struct MyType: Codable {
            let val: String
        }

        let random = UUID().uuidString
        let res = try await DeferredTask {
            try JSONEncoder().encode(MyType(val: random))
        }
        .toAsyncSequence()
        .decode(type: MyType.self, decoder: JSONDecoder())
        .first()

        #expect(res?.val == random)
    }

    @Test("An async sequence decodes property-list Data with a PropertyListDecoder")
    func decodingAPropertyList() async throws {
        struct MyType: Codable {
            let val: String
        }
        let expected = UUID().uuidString
        let encoded = try PropertyListEncoder().encode(MyType(val: expected))

        let actual = try await DeferredTask { encoded }
            .toAsyncSequence()
            .decode(type: MyType.self, decoder: PropertyListDecoder())
            .first()

        #expect(actual?.val == expected)
    }
}
