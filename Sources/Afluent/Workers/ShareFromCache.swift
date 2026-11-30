//
//  ShareFromCache.swift
//
//
//  Created by Tyler Thompson on 10/28/23.
//

import Foundation

extension AsynchronousUnitOfWork {
    func _shareFromCache(
        _ cache: AUOWCache, strategy: any AUOWCacheStrategy, hasher: inout Hasher,
        fileId: String = "",
        function: String = "", line: UInt = 0, column: UInt = 0
    ) -> some AsynchronousUnitOfWork<Success> {
        hasher.combine(fileId)
        hasher.combine(function)
        hasher.combine(line)
        hasher.combine(column)
        let key = hasher.finalize()

        return strategy.handle(unitOfWork: self, keyedBy: key, storedIn: cache)
    }

    /// Shares the result of this unit of work from the given cache using the specified strategy and call-site context (file, function, line, column).
    ///
    /// Use this operator to ensure that the same cache entry is used for identical call sites, preventing duplicate work and sharing cached results.
    ///
    /// ## Example
    /// ```swift
    /// let cache = AUOWCache()
    /// let shared = DeferredTask { UUID() }
    ///     .shareFromCache(cache, strategy: .cacheUntilCompletionOrCancellation)
    /// async let a = shared.execute()
    /// async let b = shared.execute()
    /// let (val1, val2) = try await (a, b)
    /// // val1 and val2 are guaranteed to be identical (from cache)
    /// ```
    ///
    /// - Parameters:
    ///   - cache: The cache to share results from.
    ///   - strategy: The caching strategy.
    ///   - fileId: Call site file identifier (default: #fileID).
    ///   - function: Caller function (default: #function).
    ///   - line: Line number (default: #line).
    ///   - column: Column number (default: #column).
    /// - Returns: An `AsynchronousUnitOfWork` that shares its results from cache.
    /// - Important: This operator should generally be placed at the end of an operator chain. Any operators applied after `shareFromCache` will not be shared and may result in duplicated work or side effects.
    public func shareFromCache(
        _ cache: AUOWCache, strategy: any AUOWCacheStrategy, fileId: String = #fileID,
        function: String = #function, line: UInt = #line, column: UInt = #column
    ) -> some AsynchronousUnitOfWork<Success> {
        var hasher = Hasher()
        return _shareFromCache(
            cache, strategy: strategy, hasher: &hasher, fileId: fileId, function: function,
            line: line, column: column)
    }

    /// Shares the result of this unit of work from a cache, using a caching strategy and one or more hashable keys.
    ///
    /// Calls with equal keys, in the same order, share one cache entry, so expensive work runs once.
    ///
    /// ## Example
    /// ```swift
    /// let cache = AUOWCache()
    /// let shared = DeferredTask { UUID() }
    ///     .shareFromCache(cache, strategy: .cacheUntilCompletionOrCancellation, keys: "user", 42)
    /// async let a = shared.execute()
    /// async let b = shared.execute()
    /// let (val1, val2) = try await (a, b)
    /// // val1 and val2 are guaranteed to be identical (from cache)
    /// ```
    ///
    /// - Parameters:
    ///   - cache: The cache to share results from.
    ///   - strategy: The caching strategy.
    ///   - key: The first hashable key.
    ///   - otherKeys: Any further hashable keys, combined with `key` in order; together the keys identify the cache entry.
    /// - Returns: An `AsynchronousUnitOfWork` that shares its results from cache.
    /// - Important: This operator should generally be placed at the end of an operator chain. Any operators applied after `shareFromCache` will not be shared and may result in duplicated work or side effects.
    public func shareFromCache<Key: Hashable, each OtherKey: Hashable>(
        _ cache: AUOWCache, strategy: any AUOWCacheStrategy, keys key: Key,
        _ otherKeys: repeat each OtherKey
    ) -> some AsynchronousUnitOfWork<Success> {
        var hasher = Hasher()
        hasher.combine(key)
        repeat hasher.combine(each otherKeys)
        return _shareFromCache(cache, strategy: strategy, hasher: &hasher)
    }
}
