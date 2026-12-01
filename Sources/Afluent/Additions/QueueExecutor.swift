//
//  QueueExecutor.swift
//
//
//  Created by Annalise Mariottini on 10/10/24.
//

// Guarded on the Dispatch module rather than on `!os(WASI)`: the executor needs dispatch queues,
// and WASI's SDK ships no Dispatch, so the check follows the capability wherever it appears.
#if canImport(Dispatch)
    import Foundation

    /// A task executor that runs each job on a dispatch queue.
    ///
    /// Give it to `Task(executorPreference:)`, `withTaskExecutorPreference(_:operation:)` or a unit
    /// of work's `execute(executorPreference:)` / `run(executorPreference:)`, and nonisolated async
    /// code in that task runs on the queue. Jobs run in the queue's order: a serial queue, such as
    /// one from `.queue(label:)` with the default attributes, runs them one at a time, first in
    /// first out. `.mainQueue` runs them one at a time on the main thread, alongside the main
    /// queue's other work. `.globalQueue(qos:)` and a queue made with `.concurrent` run them
    /// concurrently, in no order.
    ///
    /// The preference has limits:
    /// - Actor isolation, `@MainActor` included, takes precedence. Code isolated to an actor runs
    ///   on that actor's executor, not on the queue.
    /// - An unstructured `Task { }` doesn't inherit the preference, and neither does the task a
    ///   unit of work's `execute()` or `run()` starts. Pass the executor to
    ///   `execute(executorPreference:)` or `run(executorPreference:)` instead.
    /// - Child tasks of a task group inherit it.
    ///
    /// `QueueExecutor` needs Dispatch, so it doesn't exist where Dispatch doesn't, such as WASI.
    ///
    /// ## Example
    ///
    /// A test that gives itself a serial executor runs its nonisolated work one job at a time, in
    /// the order they were scheduled, unaffected by other tests. Here the reader subscribes
    /// and signals the test, which only then sends.
    ///
    /// ```swift
    /// let executor: QueueExecutor = .queue(label: "subject-test")
    /// let subject = PassthroughSubject<Int>()
    /// let subscribed = SingleValueSubject<Void>()
    ///
    /// try await withTaskExecutorPreference(executor) {
    ///     let reader = Task(executorPreference: executor) {
    ///         var iterator = subject.makeAsyncIterator()
    ///         try? subscribed.send()
    ///         return try await iterator.next()
    ///     }
    ///     try await subscribed.execute()
    ///
    ///     subject.send(1)
    ///
    ///     let actual = try await reader.value  // 1
    /// }
    /// ```
    @available(macOS 15.0, iOS 18.0, watchOS 11.0, tvOS 18.0, visionOS 2.0, *)
    public final class QueueExecutor: TaskExecutor, Sendable, CustomStringConvertible {
        let queue: DispatchQueue

        init(queue: DispatchQueue) {
            self.queue = queue
        }

        /// Runs a job asynchronously on this executor's dispatch queue.
        ///
        /// The Swift runtime calls this; code doesn't call it directly.
        ///
        /// - Parameter job: The job to run.
        public func enqueue(_ job: consuming ExecutorJob) {
            let job = UnownedJob(job)
            queue.async {
                job.runSynchronously(on: self.asUnownedTaskExecutor())
            }
        }

        /// The type's name followed by this executor's object identifier.
        public var description: String {
            "\(Self.self)\(ObjectIdentifier(self))"
        }

        fileprivate static let main = QueueExecutor(queue: .main)
        fileprivate static let globalBackground = QueueExecutor(queue: .global(qos: .background))
        fileprivate static let globalUtility = QueueExecutor(queue: .global(qos: .utility))
        fileprivate static let globalDefault = QueueExecutor(queue: .global(qos: .default))
        fileprivate static let globalUserInitiated = QueueExecutor(
            queue: .global(qos: .userInitiated))
        fileprivate static let globalUserInteractive = QueueExecutor(
            queue: .global(qos: .userInteractive))
        fileprivate static let globalUnspecified = QueueExecutor(queue: .global(qos: .unspecified))
    }

    @available(macOS 15.0, iOS 18.0, watchOS 11.0, tvOS 18.0, visionOS 2.0, *)
    extension TaskExecutor where Self == QueueExecutor {
        /// An executor that runs jobs on the main dispatch queue.
        ///
        /// Jobs run one at a time on the main thread, interleaved with the main queue's other work.
        /// The preference doesn't isolate code to the main actor; use `@MainActor` for that.
        public static var mainQueue: QueueExecutor {
            QueueExecutor.main
        }

        /// An executor that runs jobs on the global concurrent dispatch queue for a quality of service.
        ///
        /// The queue is concurrent, so jobs run in no order. Each quality of service has one shared
        /// executor.
        ///
        /// - Parameter qos: The quality of service of the global queue. Defaults to `.default`.
        /// - Returns: The executor for that global queue.
        public static func globalQueue(qos: DispatchQoS.QoSClass = .default) -> QueueExecutor {
            switch qos {
                case .background:
                    return .globalBackground
                case .utility:
                    return .globalUtility
                case .default:
                    return .globalDefault
                case .userInitiated:
                    return .globalUserInitiated
                case .userInteractive:
                    return .globalUserInteractive
                case .unspecified:
                    return .globalUnspecified
                @unknown default:
                    return .init(queue: .global(qos: qos))
            }
        }

        /// An executor that runs jobs on a new dispatch queue.
        ///
        /// With the default `attributes`, the queue is serial, so jobs run one at a time, first in
        /// first out. With `.concurrent`, they run in no order.
        ///
        /// - Parameters:
        ///   - label: The queue's label, shown in debuggers and crash reports.
        ///   - qos: The queue's quality of service. Defaults to `.unspecified`.
        ///   - attributes: The queue's attributes. Defaults to none, a serial queue.
        ///   - autoreleaseFrequency: How often the queue drains its autorelease pool. Defaults to
        ///     `.inherit`.
        ///   - target: The queue that the new queue's jobs run on, or `nil` for the default.
        /// - Returns: An executor for the new queue.
        public static func queue(
            label: String,
            qos: DispatchQoS = .unspecified,
            attributes: DispatchQueue.Attributes = [],
            autoreleaseFrequency: DispatchQueue.AutoreleaseFrequency = .inherit,
            target: DispatchQueue? = nil
        ) -> QueueExecutor {
            queue(
                DispatchQueue(
                    label: label, qos: qos, attributes: attributes,
                    autoreleaseFrequency: autoreleaseFrequency, target: target))
        }

        /// An executor that runs jobs on the given dispatch queue.
        ///
        /// Jobs run in that queue's order: first in first out on a serial queue, in no order on a
        /// concurrent one.
        ///
        /// - Parameter queue: The queue to run jobs on.
        /// - Returns: An executor for `queue`.
        public static func queue(_ queue: DispatchQueue) -> QueueExecutor {
            QueueExecutor(queue: queue)
        }
    }
#endif
