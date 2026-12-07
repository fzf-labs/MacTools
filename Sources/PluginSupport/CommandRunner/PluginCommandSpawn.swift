import Darwin
import Foundation

extension PluginCommand {
    func spawn() throws -> (pid: pid_t, outputDescriptor: Int32, errorDescriptor: Int32) {
        let output = try Self.makePipe()
        var keepReaders = false
        defer {
            Darwin.close(output.writer)
            if !keepReaders { Darwin.close(output.reader) }
        }

        let error = try Self.makePipe()
        defer {
            Darwin.close(error.writer)
            if !keepReaders { Darwin.close(error.reader) }
        }

        var actions: posix_spawn_file_actions_t?
        try Self.check(posix_spawn_file_actions_init(&actions))
        defer { posix_spawn_file_actions_destroy(&actions) }
        var attributes: posix_spawnattr_t?
        try Self.check(posix_spawnattr_init(&attributes))
        defer { posix_spawnattr_destroy(&attributes) }

        try Self.check(posix_spawn_file_actions_adddup2(&actions, output.writer, STDOUT_FILENO))
        try Self.check(posix_spawn_file_actions_adddup2(&actions, error.writer, STDERR_FILENO))
        let inputFlags = fcntl(STDIN_FILENO, F_GETFD)
        if inputFlags >= 0, inputFlags & FD_CLOEXEC == 0 {
            try Self.check(posix_spawn_file_actions_addinherit_np(&actions, STDIN_FILENO))
        }
        if let workingDirectory {
            try Self.check(posix_spawn_file_actions_addchdir_np(&actions, workingDirectory))
        }

        // Only descriptors named in the file actions reach the child. In
        // particular, concurrent commands cannot inherit each other's pipes.
        try Self.check(posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT)))
        try Self.check(posix_spawnattr_setpgroup(&attributes, 0))

        var pid: pid_t = 0
        let environmentEntries = environment.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
        let status = try Self.withCStringArray([executable] + arguments) { argv in
            try Self.withCStringArray(environmentEntries) { envp in
                posix_spawn(&pid, executable, &actions, &attributes, argv, envp)
            }
        }
        try Self.check(status)
        keepReaders = true
        return (pid, output.reader, error.reader)
    }

    private static func makePipe() throws -> (reader: Int32, writer: Int32) {
        var descriptors: [Int32] = [-1, -1]
        guard pipe(&descriptors) == 0 else { throw posixError(errno) }

        do {
            for index in descriptors.indices {
                let descriptor = descriptors[index]
                if descriptor <= STDERR_FILENO {
                    let moved = fcntl(descriptor, F_DUPFD_CLOEXEC, STDERR_FILENO + 1)
                    guard moved >= 0 else { throw posixError(errno) }
                    Darwin.close(descriptor)
                    descriptors[index] = moved
                } else {
                    guard fcntl(descriptor, F_SETFD, FD_CLOEXEC) == 0 else { throw posixError(errno) }
                }
            }
            let flags = fcntl(descriptors[0], F_GETFL)
            guard flags >= 0, fcntl(descriptors[0], F_SETFL, flags | O_NONBLOCK) == 0 else {
                throw posixError(errno)
            }
            return (descriptors[0], descriptors[1])
        } catch {
            for descriptor in descriptors { Darwin.close(descriptor) }
            throw error
        }
    }

    private static func check(_ status: Int32) throws {
        if status != 0 { throw posixError(status) }
    }

    private static func posixError(_ code: Int32) -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
    }

    private static func withCStringArray<Result>(
        _ strings: [String],
        _ body: (UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) throws -> Result
    ) throws -> Result {
        var pointers = strings.map { strdup($0) }
        defer { for pointer in pointers { free(pointer) } }
        guard !pointers.contains(where: { $0 == nil }) else { throw POSIXError(.ENOMEM) }
        pointers.append(nil)
        return try pointers.withUnsafeMutableBufferPointer { try body($0.baseAddress!) }
    }
}
