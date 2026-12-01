//
//  SingleValueSubjectIsCompletedTests.swift
//

import ConcurrencyExtras
import Foundation
import PropertyBased
import Testing

@testable import Afluent

@Suite(.timeLimit(.minutes(1)))
struct SingleValueSubjectIsCompletedTests {
    @Test("A new subject is not completed")
    func newSubjectIsNotCompleted() {
        let sut = SingleValueSubject<Int>()

        let actual = sut.isCompleted

        #expect(actual == false)
    }

    @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, visionOS 1.0, *)
    @Test("A subject with only pending awaiters is not completed")
    func pendingAwaitersDoNotCompleteTheSubject() async throws {
        try await withMainSerialExecutor {
            let sut = SingleValueSubject<Int>()
            let waiters = (0..<3).map { _ in Task { try await sut.execute() } }
            await Task.megaYield()

            let actual = sut.isCompleted

            #expect(actual == false)
            try sut.send(1)
            for waiter in waiters { _ = try await waiter.value }
        }
    }

    @Test("send(_:) completes the subject")
    func sendingAValueCompletesTheSubject() throws {
        let sut = SingleValueSubject<Int>()

        try sut.send(1)

        let actual = sut.isCompleted
        #expect(actual == true)
    }

    @Test("send() completes a Void subject")
    func sendingVoidCompletesTheSubject() throws {
        let sut = SingleValueSubject<Void>()

        try sut.send()

        let actual = sut.isCompleted
        #expect(actual == true)
    }

    @Test("send(error:) completes the subject")
    func sendingAnErrorCompletesTheSubject() throws {
        struct Sent: Error {}
        let sut = SingleValueSubject<Int>()

        try sut.send(error: Sent())

        let actual = sut.isCompleted
        #expect(actual == true)
    }

    @Test("cancel() completes the subject")
    func cancelCompletesTheSubject() {
        let sut = SingleValueSubject<Int>()

        sut.cancel()

        let actual = sut.isCompleted
        #expect(actual == true)
    }

    @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, visionOS 1.0, *)
    @Test("Cancelling a task awaiting execute() completes the subject")
    func cancellingAnExecuteCompletesTheSubject() async {
        await withMainSerialExecutor {
            let sut = SingleValueSubject<Int>()
            let waiter = Task { try await sut.execute() }
            await Task.megaYield()

            waiter.cancel()
            _ = await waiter.result

            let actual = sut.isCompleted
            #expect(actual == true)
        }
    }

    @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, visionOS 1.0, *)
    @Test("Cancelling one wait through the subject's operation leaves it pending, not completed")
    func cancellingOneOperationWaitLeavesTheSubjectPending() async throws {
        try await withMainSerialExecutor {
            let expected = 7
            let sut = SingleValueSubject<Int>()
            let cancelled = Task { try await sut._operation()() }
            let remaining = Task { try await sut._operation()() }
            await Task.megaYield()

            cancelled.cancel()
            _ = await cancelled.result

            let actual = sut.isCompleted
            #expect(actual == false)
            try sut.send(expected)
            let received = try await remaining.value
            #expect(received == expected)
        }
    }

    @Test("isCompleted is true exactly when a send, an error send or a cancel has happened")
    func isCompletedMatchesWhetherAnyCompletionHappened() async {
        await propertyCheck(count: 200, input: Gen.int(in: 0...3).array(of: 0...6)) { operations in
            struct Sent: Error {}
            let sut = SingleValueSubject<Int>()
            var reference = false
            var expected = [Bool]()
            var actual = [Bool]()

            for operation in operations {
                switch operation {
                    case 0: try? sut.send(operation)
                    case 1: try? sut.send(error: Sent())
                    case 2: sut.cancel()
                    default: break
                }
                if operation < 3 { reference = true }
                expected.append(reference)
                actual.append(sut.isCompleted)
            }

            #expect(actual == expected)
        }
    }
}
