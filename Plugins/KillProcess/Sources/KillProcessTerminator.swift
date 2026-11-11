import AppKit
import Darwin

enum KillProcessResult: Equatable, Sendable {
    case requested
    case protected
    case exited
    case reused
    case denied
    case failed
}

enum KillProcessSignalOutcome: Equatable, Sendable {
    case sent
    case exited
    case denied
    case failed
}

struct KillProcessApplicationHandle {
    var terminate: () -> Bool
    var forceTerminate: () -> Bool
}

struct KillProcessSignalClient {
    var identity: (Int32) -> KillProcessIdentity?
    var application: (Int32) -> KillProcessApplicationHandle?
    var signal: (Int32, Int32) -> KillProcessSignalOutcome

    @MainActor
    static var system: KillProcessSignalClient {
        KillProcessSignalClient(
            identity: { pid in
                var info = proc_bsdinfo()
                let size = Int32(MemoryLayout<proc_bsdinfo>.size)
                guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
                      info.pbi_pid == UInt32(bitPattern: pid) else {
                    return nil
                }
                return KillProcessIdentity(
                    pid: pid,
                    startMicroseconds: KillProcessIdentity.startMicroseconds(
                        seconds: info.pbi_start_tvsec,
                        microseconds: info.pbi_start_tvusec
                    )
                )
            },
            application: { pid in
                guard let application = NSRunningApplication(processIdentifier: pid),
                      !application.isTerminated else {
                    return nil
                }
                return KillProcessApplicationHandle(
                    terminate: { application.terminate() },
                    forceTerminate: { application.forceTerminate() }
                )
            },
            signal: { pid, signal in
                guard kill(pid, signal) == 0 else {
                    switch errno {
                    case ESRCH: return .exited
                    case EPERM: return .denied
                    default: return .failed
                    }
                }
                return .sent
            }
        )
    }
}

@MainActor
enum KillProcessTerminator {
    static func end(
        _ target: KillProcessIdentity,
        force: Bool,
        currentPID: Int32,
        isProtected: Bool,
        client: KillProcessSignalClient
    ) -> KillProcessResult {
        if isProtected || target.pid <= 1 || target.pid == currentPID {
            return .protected
        }
        guard let identity = client.identity(target.pid) else { return .exited }
        guard identity == target else { return .reused }
        if let application = client.application(target.pid) {
            let sent = force ? application.forceTerminate() : application.terminate()
            if sent { return .requested }
        }
        let outcome = client.signal(target.pid, force ? SIGKILL : SIGTERM)
        switch outcome {
        case .sent: return .requested
        case .exited: return .exited
        case .denied: return .denied
        case .failed: return .failed
        }
    }
}
