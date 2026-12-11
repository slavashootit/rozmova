import Foundation

/// Waits for work no longer than a deadline, even when the work cannot be cancelled: a Core Audio
/// call held up by a system permission window, for one. A task group would wait for it anyway.
/// The work keeps running after the deadline.
@MainActor
enum Deadline {
    /// nil when the time ran out.
    static func run<T: Sendable, Failure: Error>(seconds: Double, _ work: Task<T, Failure>) async -> Result<T, Failure>? {
        await withCheckedContinuation { continuation in
            let once = Once(continuation)
            Task { @MainActor in once.resume(await work.result) }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                once.resume(nil)
            }
        }
    }

    private final class Once<Value> {
        private var continuation: CheckedContinuation<Value, Never>?

        init(_ continuation: CheckedContinuation<Value, Never>) { self.continuation = continuation }

        @MainActor func resume(_ value: Value) {
            continuation?.resume(returning: value)
            continuation = nil
        }
    }
}
