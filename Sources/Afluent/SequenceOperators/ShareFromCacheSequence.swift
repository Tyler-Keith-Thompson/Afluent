//
//  ShareFromCacheSequence.swift
//  Afluent
//
//  Created by Tyler Thompson on 10/19/24.
//

import Foundation

extension AsyncSequence where Self: Sendable, Element: Sendable {
    func _shareFromCache(
        _ cache: AsyncSequenceCache, strategy: AsyncSequenceCache.Strategy, hasher: inout Hasher,
        fileId: String = "",
        function: String = "", line: UInt = 0, column: UInt = 0
    ) -> AsyncBroadcastSequence<AsyncSequences.HandleEvents<Self>> {
        hasher.combine(fileId)
        hasher.combine(function)
        hasher.combine(line)
        hasher.combine(column)
        let key = hasher.finalize()
        switch strategy {
            case .cacheUntilCompletionOrCancellation:
                return cache.retrieveOrCreate(
                    unitOfWork: handleEvents(
                        receiveError: { [weak cache] _ in
                            cache?.clearAsynchronousUnitOfWork(withKey: key)
                        },
                        receiveComplete: { [weak cache] in
                            cache?.clearAsynchronousUnitOfWork(withKey: key)
                        },
                        receiveCancel: { [weak cache] in
                            cache?.clearAsynchronousUnitOfWork(withKey: key)
                        }
                    ).share(),
                    keyedBy: key)
        }
    }

    /// This operator enables sharing and caching of results from an async sequence
    /// based on a specified caching strategy and the context in which it is called
    /// (file, function, line, column). The cache keys uniquely identify the shared sequence 
    /// in the cache using these call-site identifiers.
    ///
    /// ## Example
    /// ```swift
    /// let cache = AsyncSequenceCache()
    /// let sequence = fetchNetworkData() // Some async sequence fetching network data
    /// let sharedSequence = sequence.shareFromCache(cache, strategy: .cacheUntilCompletionOrCancellation)
    ///
    /// Task {
    ///     for await data in sharedSequence {
    ///         print("Received data: \(data)")
    ///     }
    /// }
    /// ```
    ///
    /// In this example, calls from the same file, function, line, and column will share and cache
    /// the results of `fetchNetworkData()`, preventing redundant network requests within the same call site.
    ///
    /// - Parameters:
    ///   - cache: The cache from which to share data.
    ///   - strategy: The caching strategy to use.
    ///   - fileId: The ID of the file where this function is called. Defaults to `#fileID`.
    ///   - function: The name of the calling function. Defaults to `#function`.
    ///   - line: The line number where this function is called. Defaults to `#line`.
    ///   - column: The column where this function is called. Defaults to `#column`.
    /// - Returns: An asynchronous broadcast sequence that shares the underlying sequence's values according to the cache and strategy.
    /// - Important: This operator should generally be placed at the end of an operator chain. Any operators applied after `shareFromCache` will not be shared and may result in duplicated work or side effects.
    public func shareFromCache(
        _ cache: AsyncSequenceCache, strategy: AsyncSequenceCache.Strategy,
        fileId: String = #fileID,
        function: String = #function, line: UInt = #line, column: UInt = #column
    ) -> AsyncBroadcastSequence<AsyncSequences.HandleEvents<Self>> {
        var hasher = Hasher()
        return _shareFromCache(
            cache, strategy: strategy, hasher: &hasher, fileId: fileId, function: function,
            line: line, column: column)
    }
    /// Shares this sequence's values from a cache, using a caching strategy and one or more
    /// hashable keys that, in order, identify the shared sequence in the cache.
    ///
    /// ## Example
    /// ```swift
    /// let cache = AsyncSequenceCache()
    /// let sequence = expensiveComputation(param1: "abc", param2: 123)
    /// let sharedSequence = sequence.shareFromCache(cache, strategy: .cacheUntilCompletionOrCancellation, keys: "abc", 123)
    ///
    /// Task {
    ///     for await result in sharedSequence {
    ///         print("Computation result: \(result)")
    ///     }
    /// }
    /// ```
    ///
    /// Together, `"abc"` and `123` identify the cached sequence, so every request with those
    /// parameters shares one underlying sequence.
    ///
    /// - Parameters:
    ///   - cache: The cache from which to share data.
    ///   - strategy: The caching strategy to use.
    ///   - key: The first hashable key.
    ///   - otherKeys: Any further hashable keys, combined with `key` in order.
    /// - Returns: An asynchronous broadcast sequence that shares the underlying sequence's values according to the cache and strategy.
    /// - Important: This operator should generally be placed at the end of an operator chain. Any operators applied after `shareFromCache` will not be shared and may result in duplicated work or side effects.
    public func shareFromCache<Key: Hashable, each OtherKey: Hashable>(
        _ cache: AsyncSequenceCache, strategy: AsyncSequenceCache.Strategy, keys key: Key,
        _ otherKeys: repeat each OtherKey
    ) -> AsyncBroadcastSequence<AsyncSequences.HandleEvents<Self>> {
        var hasher = Hasher()
        hasher.combine(key)
        repeat hasher.combine(each otherKeys)
        return _shareFromCache(cache, strategy: strategy, hasher: &hasher)
    }
}
