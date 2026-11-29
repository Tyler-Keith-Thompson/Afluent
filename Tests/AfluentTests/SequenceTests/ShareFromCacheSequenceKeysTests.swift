import PropertyBased
import Testing

@testable import Afluent

@Suite(.timeLimit(.minutes(1)))
struct ShareFromCacheSequenceKeysTests {
    @Test("Calls with equal keys share one cache entry, for one to twelve keys")
    func equalKeysShareOneEntry() {
        let cache = AsyncSequenceCache()
        let expected = 12

        for _ in 0..<2 {
            _ = DeferredTask { 0 }.toAsyncSequence().shareFromCache(cache, strategy: .cacheUntilCompletionOrCancellation, keys: "1")
            _ = DeferredTask { 0 }.toAsyncSequence().shareFromCache(cache, strategy: .cacheUntilCompletionOrCancellation, keys: "2", 1)
            _ = DeferredTask { 0 }.toAsyncSequence().shareFromCache(
                cache, strategy: .cacheUntilCompletionOrCancellation, keys: "3", 1, 2)
            _ = DeferredTask { 0 }.toAsyncSequence().shareFromCache(
                cache, strategy: .cacheUntilCompletionOrCancellation, keys: "4", 1, 2, 3)
            _ = DeferredTask { 0 }.toAsyncSequence().shareFromCache(
                cache, strategy: .cacheUntilCompletionOrCancellation, keys: "5", 1, 2, 3, 4)
            _ = DeferredTask { 0 }.toAsyncSequence().shareFromCache(
                cache, strategy: .cacheUntilCompletionOrCancellation, keys: "6", 1, 2, 3, 4, 5)
            _ = DeferredTask { 0 }.toAsyncSequence().shareFromCache(
                cache, strategy: .cacheUntilCompletionOrCancellation, keys: "7", 1, 2, 3, 4, 5, 6)
            _ = DeferredTask { 0 }.toAsyncSequence().shareFromCache(
                cache, strategy: .cacheUntilCompletionOrCancellation, keys: "8", 1, 2, 3, 4, 5, 6, 7)
            _ = DeferredTask { 0 }.toAsyncSequence().shareFromCache(
                cache, strategy: .cacheUntilCompletionOrCancellation, keys: "9", 1, 2, 3, 4, 5, 6, 7, 8)
            _ = DeferredTask { 0 }.toAsyncSequence().shareFromCache(
                cache, strategy: .cacheUntilCompletionOrCancellation, keys: "10", 1, 2, 3, 4, 5, 6, 7, 8,
                9)
            _ = DeferredTask { 0 }.toAsyncSequence().shareFromCache(
                cache, strategy: .cacheUntilCompletionOrCancellation, keys: "11", 1, 2, 3, 4, 5, 6, 7, 8,
                9, 10)
            _ = DeferredTask { 0 }.toAsyncSequence().shareFromCache(
                cache, strategy: .cacheUntilCompletionOrCancellation, keys: "12", 1, 2, 3, 4, 5, 6, 7, 8,
                9, 10, 11)
        }

        let actual = cache.cache.count
        #expect(actual == expected)
    }

    @Test("Keys of different types make one key together")
    func mixedKeyTypes() {
        let cache = AsyncSequenceCache()
        let expected = 1

        _ = DeferredTask { 0 }.toAsyncSequence().shareFromCache(
            cache, strategy: .cacheUntilCompletionOrCancellation, keys: "user", 42, true, 1.5)
        _ = DeferredTask { 0 }.toAsyncSequence().shareFromCache(
            cache, strategy: .cacheUntilCompletionOrCancellation, keys: "user", 42, true, 1.5)

        let actual = cache.cache.count
        #expect(actual == expected)
    }

    @Test("The same keys in another order make a different cache entry")
    func keyOrderMatters() {
        let cache = AsyncSequenceCache()
        let expected = 2

        _ = DeferredTask { 0 }.toAsyncSequence().shareFromCache(cache, strategy: .cacheUntilCompletionOrCancellation, keys: 1, 2)
        _ = DeferredTask { 0 }.toAsyncSequence().shareFromCache(cache, strategy: .cacheUntilCompletionOrCancellation, keys: 2, 1)

        let actual = cache.cache.count
        #expect(actual == expected)
    }

    @Test("A different twelfth key makes a different cache entry")
    func lastOfTwelveKeysCounts() {
        let cache = AsyncSequenceCache()
        let expected = 2

        _ = DeferredTask { 0 }.toAsyncSequence().shareFromCache(
            cache, strategy: .cacheUntilCompletionOrCancellation, keys: 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11)
        _ = DeferredTask { 0 }.toAsyncSequence().shareFromCache(
            cache, strategy: .cacheUntilCompletionOrCancellation, keys: 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 12)

        let actual = cache.cache.count
        #expect(actual == expected)
    }

    @Test("A keyed call and a call-site call make separate cache entries")
    func keysAreNotTheCallSite() {
        let cache = AsyncSequenceCache()
        let expected = 2

        _ = DeferredTask { 0 }.toAsyncSequence().shareFromCache(cache, strategy: .cacheUntilCompletionOrCancellation)
        _ = DeferredTask { 0 }.toAsyncSequence().shareFromCache(cache, strategy: .cacheUntilCompletionOrCancellation, keys: 1)

        let actual = cache.cache.count
        #expect(actual == expected)
    }

    @Test("Two calls share a cache entry exactly when their keys are equal")
    func sharesExactlyWhenKeysAreEqual() async {
        // A small range, so equal keys come up often.
        let key = Gen.int(in: 0...2)
        await propertyCheck(count: 200, input: key, key, key, key, key, key) { a0, a1, a2, b0, b1, b2 in
            let cache = AsyncSequenceCache()
            let expected = (a0, a1, a2) == (b0, b1, b2) ? 1 : 2

            _ = DeferredTask { 0 }.toAsyncSequence().shareFromCache(
                cache, strategy: .cacheUntilCompletionOrCancellation, keys: a0, a1, a2)
            _ = DeferredTask { 0 }.toAsyncSequence().shareFromCache(
                cache, strategy: .cacheUntilCompletionOrCancellation, keys: b0, b1, b2)

            let actual = cache.cache.count
            #expect(actual == expected)
        }
    }
}
