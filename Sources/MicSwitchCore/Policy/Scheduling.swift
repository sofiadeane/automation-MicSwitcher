import Foundation

/// One-shot delayed work. Abstracted so tests can fast-forward time instead of sleeping.
@MainActor
public protocol Scheduling: AnyObject {
    @discardableResult
    func schedule(after delay: TimeInterval, _ work: @escaping @MainActor () -> Void) -> any Cancellable
}

@MainActor
public protocol Cancellable: AnyObject {
    func cancel()
}

/// The production scheduler: plain `asyncAfter` on the main queue. Nothing repeats.
@MainActor
public final class MainQueueScheduler: Scheduling {
    public init() {}

    public func schedule(after delay: TimeInterval, _ work: @escaping @MainActor () -> Void) -> any Cancellable {
        let item = DispatchWorkItem { MainActor.assumeIsolated { work() } }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        return WorkItemToken(item: item)
    }

    private final class WorkItemToken: Cancellable {
        let item: DispatchWorkItem
        init(item: DispatchWorkItem) { self.item = item }
        func cancel() { item.cancel() }
    }
}

/// A scheduler you drive by hand. Used by the tests and the `simulate` command,
/// so a dry run finishes instantly instead of waiting on real delays.
@MainActor
public final class ManualScheduler: Scheduling {
    private final class Entry: Cancellable {
        let fireTime: TimeInterval
        let sequence: Int
        let work: @MainActor () -> Void
        var isCancelled = false
        init(fireTime: TimeInterval, sequence: Int, work: @escaping @MainActor () -> Void) {
            self.fireTime = fireTime
            self.sequence = sequence
            self.work = work
        }
        func cancel() { isCancelled = true }
    }

    public private(set) var now: TimeInterval = 0
    private var entries: [Entry] = []
    private var sequence = 0

    public init() {}

    public func schedule(after delay: TimeInterval, _ work: @escaping @MainActor () -> Void) -> any Cancellable {
        sequence += 1
        let entry = Entry(fireTime: now + delay, sequence: sequence, work: work)
        entries.append(entry)
        return entry
    }

    public var pendingCount: Int { entries.filter { !$0.isCancelled }.count }

    /// Moves the clock forward, running anything that comes due along the way (in order).
    public func advance(by interval: TimeInterval) {
        let target = now + interval
        while let next = nextDue(before: target) {
            entries.removeAll { $0 === next }
            now = next.fireTime
            next.work()
        }
        now = target
    }

    /// Runs everything that's queued, including work scheduled by that work.
    public func runUntilIdle(limit: Int = 1_000) {
        var remaining = limit
        while remaining > 0, let next = nextDue(before: .infinity) {
            entries.removeAll { $0 === next }
            now = max(now, next.fireTime)
            next.work()
            remaining -= 1
        }
    }

    private func nextDue(before target: TimeInterval) -> Entry? {
        entries.removeAll(where: \.isCancelled)
        return entries
            .filter { $0.fireTime <= target }
            .min { ($0.fireTime, $0.sequence) < ($1.fireTime, $1.sequence) }
    }
}
