//
//  AnyCancellableTests.swift
//  Afluent
//

import Afluent
import Atomics
import Testing

@Suite(.timeLimit(.minutes(1)))
struct AnyCancellableTests {
    @Test("Making a handle from a closure doesn't run it")
    func makingAHandleDoesNotRunTheClosure() {
        let runs = ManagedAtomic(0)

        let sut = AnyCancellable { runs.wrappingIncrement(ordering: .relaxed) }

        withExtendedLifetime(sut) {
            #expect(runs.load(ordering: .relaxed) == 0)
        }
    }

    @Test("However often a handle is cancelled before its release, the closure runs once", arguments: [0, 1, 2, 10])
    func closureRunsOnce(cancels: Int) {
        let runs = ManagedAtomic(0)
        var sut: AnyCancellable? = AnyCancellable { runs.wrappingIncrement(ordering: .relaxed) }

        for _ in 0 ..< cancels { sut?.cancel() }
        let actualBeforeRelease = runs.load(ordering: .relaxed)
        sut = nil
        let actualAfterRelease = runs.load(ordering: .relaxed)

        #expect(actualBeforeRelease == min(cancels, 1))
        #expect(actualAfterRelease == 1)
    }

    @Test("Concurrent cancels run the closure once")
    func concurrentCancelsRunTheClosureOnce() async {
        for _ in 0 ..< 100 {
            let runs = ManagedAtomic(0)
            let sut = AnyCancellable { runs.wrappingIncrement(ordering: .relaxed) }

            await withTaskGroup(of: Void.self) { group in
                for _ in 0 ..< 20 {
                    group.addTask { sut.cancel() }
                }
            }

            #expect(runs.load(ordering: .relaxed) == 1)
        }
    }

    @Test("A closure that cancels its own handle runs once, without deadlock")
    func closureMayCancelItsOwnHandle() {
        let runs = ManagedAtomic(0)
        let handle = ManagedAtomicLazyReference<AnyCancellable>()
        let sut = handle.storeIfNilThenLoad(
            AnyCancellable {
                runs.wrappingIncrement(ordering: .relaxed)
                handle.load()?.cancel()
            })

        sut.cancel()

        #expect(runs.load(ordering: .relaxed) == 1)
    }

    @Test("Cancelling releases what the closure captured while the handle is still held")
    func cancellingReleasesTheClosure() {
        final class Resource: Sendable {}
        var resource: Resource? = Resource()
        weak let weakResource = resource
        let sut = AnyCancellable { [resource] in _ = resource }
        resource = nil
        let heldBeforeCancel = weakResource != nil

        sut.cancel()

        withExtendedLifetime(sut) {
            #expect(heldBeforeCancel)
            #expect(weakResource == nil)
        }
    }

    @Test("Handles stored in a set run their closures when the set is emptied")
    func storedHandlesRunWhenTheSetIsEmptied() {
        let runs = ManagedAtomic(0)
        var cancellables = Set<AnyCancellable>()
        for _ in 0 ..< 3 {
            AnyCancellable { runs.wrappingIncrement(ordering: .relaxed) }.store(in: &cancellables)
        }
        let actualWhileStored = runs.load(ordering: .relaxed)

        cancellables.removeAll()

        #expect(actualWhileStored == 0)
        #expect(runs.load(ordering: .relaxed) == 3)
    }
}
