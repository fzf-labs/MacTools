import AppKit
import Foundation
import OSLog

@MainActor
protocol AppRelaunching {
    func relaunch()
}

@MainActor
struct AppRelauncher: AppRelaunching {
    func relaunch() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        // Reopen only after shutdown releases the single-instance lock.
        process.arguments = [
            "-c",
            """
            attempts=0
            while kill -0 "$1" 2>/dev/null; do
                [ "$attempts" -lt 240 ] || exit 1
                /bin/sleep 0.25
                attempts=$((attempts + 1))
            done
            exec /usr/bin/open "$2"
            """,
            "mactools-relaunch",
            String(ProcessInfo.processInfo.processIdentifier),
            Bundle.main.bundleURL.path
        ]

        do {
            try process.run()
        } catch {
            AppLog.appLifecycle.error("Could not schedule MacTools relaunch: \(error.localizedDescription)")
            return
        }
        NSApplication.shared.terminate(nil)
    }
}
