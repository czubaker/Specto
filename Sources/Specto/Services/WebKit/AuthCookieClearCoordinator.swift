import Foundation

/// Runs one clear of the website data at a time: a clear asked for while
/// another runs waits for that one and shares its result.
@MainActor
final class AuthCookieClearCoordinator {
    private struct ActiveClear {
        let id: UInt64
        let task: Task<Bool, Never>
    }

    private var nextID: UInt64 = 0
    private var activeClear: ActiveClear?

    var isBusy: Bool {
        self.activeClear != nil
    }

    func run(operation: @escaping @MainActor @Sendable () async -> Bool) async -> Bool {
        if let activeClear {
            let result = await activeClear.task.value
            self.finishActiveClear(id: activeClear.id)
            return result
        }

        self.nextID &+= 1
        let clearID = self.nextID
        let task = Task { @MainActor in
            await operation()
        }
        self.activeClear = ActiveClear(id: clearID, task: task)

        let result = await task.value
        self.finishActiveClear(id: clearID)
        return result
    }

    private func finishActiveClear(id: UInt64) {
        guard self.activeClear?.id == id else { return }
        self.activeClear = nil
    }
}
