import Darwin
import Foundation

/// One capture session for the whole process. Screenshot and Screen Recording each keep
/// their own copy of this lock and share one flag through the same temporary file.
@MainActor
enum CaptureSessionGate {
    private static var held: UnsafeMutablePointer<Int32>?

    static func tryBegin() -> Bool {
        guard let held = storage() else { return false }
        return OSAtomicCompareAndSwap32Barrier(0, 1, held)
    }

    static func end() {
        guard let held = storage() else { return }
        _ = OSAtomicCompareAndSwap32Barrier(1, 0, held)
    }

    private static func storage() -> UnsafeMutablePointer<Int32>? {
        if let held { return held }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("mactools-capture-\(getpid()).lock")
        let descriptor = open(url.path, O_CREAT | O_RDWR, 0o600)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        let size = MemoryLayout<Int32>.size
        guard ftruncate(descriptor, off_t(size)) == 0,
              let raw = mmap(nil, size, PROT_READ | PROT_WRITE, MAP_SHARED, descriptor, 0),
              raw != MAP_FAILED else { return nil }
        let pointer = raw.bindMemory(to: Int32.self, capacity: 1)
        held = pointer
        return pointer
    }
}
