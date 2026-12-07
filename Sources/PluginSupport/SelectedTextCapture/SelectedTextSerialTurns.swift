import Foundation

/// FIFO turns for capture work that can only run one operation at a time.
actor SelectedTextSerialTurns {
    private struct Waiter {
        let id: UInt64
        let continuation: CheckedContinuation<Bool, Never>
    }

    private var occupied = false
    private var pending: [Waiter] = []
    private var nextID: UInt64 = 0

    func waitTurn() async -> Bool {
        guard !Task.isCancelled else { return false }
        if !occupied {
            occupied = true
            return true
        }

        let id = nextID
        nextID &+= 1
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                // The check and queue insertion have no actor suspension between them.
                guard !Task.isCancelled else {
                    continuation.resume(returning: false)
                    return
                }
                pending.append(Waiter(id: id, continuation: continuation))
            }
        } onCancel: {
            Task { await self.cancelWaiter(id) }
        }
    }

    func finishTurn() {
        if pending.isEmpty {
            occupied = false
        } else {
            pending.removeFirst().continuation.resume(returning: true)
        }
    }

    private func cancelWaiter(_ id: UInt64) {
        guard let index = pending.firstIndex(where: { $0.id == id }) else { return }
        pending.remove(at: index).continuation.resume(returning: false)
    }
}
