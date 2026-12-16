import Foundation

@MainActor
final class TranslationRun: ObservableObject {
    @Published var state: TranslationState
    private var tasks: [TranslationProviderID: Task<Void, Never>] = [:]

    init(_ state: TranslationState) {
        self.state = state
    }

    func start(_ id: TranslationProviderID, perform: @escaping @MainActor () async -> Void) {
        tasks[id]?.cancel()
        tasks[id] = Task { @MainActor in
            guard !Task.isCancelled else { return }
            await perform()
        }
    }

    func cancel(_ id: TranslationProviderID) {
        tasks.removeValue(forKey: id)?.cancel()
    }

    func cancel() {
        for task in tasks.values { task.cancel() }
        tasks.removeAll()
    }

    func update(_ id: TranslationProviderID, _ state: SegmentState, failures: Int = 0) {
        guard case .text(var segments) = self.state else { return }
        if let index = segments.api.firstIndex(where: { $0.id == id }) {
            segments.api[index].state = state
            segments.api[index].consecutiveFailures = failures
        } else if segments.ai?.id == id {
            segments.ai?.state = state
            segments.ai?.consecutiveFailures = failures
        } else {
            return
        }
        self.state = .text(segments)
    }
}

struct ProviderFailures {
    static let limit = 3
    private(set) var count = 0
    private var lastFailure: Date?

    func paused(at date: Date) -> Bool {
        guard let lastFailure else { return false }
        return count >= Self.limit && date.timeIntervalSince(lastFailure) < 60
    }

    mutating func record(at date: Date) {
        if count >= Self.limit && !paused(at: date) { count = 0 }
        count += 1
        lastFailure = date
    }
}
