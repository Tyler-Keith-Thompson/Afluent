//
//  EncodeSequenceTests.swift
//
//
//  Created by Tyler Thompson on 12/10/23.
//

import Afluent
import Foundation
import Testing

struct EncodeSequenceTests {
    @Test func encodingSuccess() async throws {
        struct MyType: Codable {
            let val: String
        }

        let random = UUID().uuidString
        let res = try await DeferredTask {
            MyType(val: random)
        }
        .toAsyncSequence()
        .encode(encoder: JSONEncoder())
        .first()

        try #expect(JSONDecoder().decode(MyType.self, from: #require(res)).val == random)
    }

    @Test("An async sequence encodes to property-list Data with a PropertyListEncoder")
    func encodingAPropertyList() async throws {
        struct MyType: Codable {
            let val: String
        }
        let expected = UUID().uuidString

        let actual = try await DeferredTask { MyType(val: expected) }
            .toAsyncSequence()
            .encode(encoder: PropertyListEncoder())
            .first()

        let decoded = try PropertyListDecoder().decode(MyType.self, from: #require(actual))
        #expect(decoded.val == expected)
    }
}
