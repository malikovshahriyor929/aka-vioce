import Foundation

@MainActor
final class Debouncer {
    private var task: Task<Void, Never>?
    private let delay: Duration

    init(delay: Duration) {
        self.delay = delay
    }

    func schedule(after customDelay: Duration? = nil, _ operation: @escaping @MainActor () -> Void) {
        task?.cancel()
        let delay = customDelay ?? delay
        task = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            operation()
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
    }
}
