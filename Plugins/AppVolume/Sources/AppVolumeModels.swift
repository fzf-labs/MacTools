import CoreAudio
import Foundation

struct AudioApplication: Identifiable, Equatable, Sendable {
    let id: String
    let displayName: String
    let bundleIdentifier: String?
    let processObjectIDs: [AudioObjectID]
}

enum AppVolumeApplicationLocation {
    private static let applicationFolders = [
        "/Applications",
        NSHomeDirectory() + "/Applications",
        "/System/Volumes/Data/Applications",
        "/System/Applications",
        "/System/Cryptexes/App/System/Applications",
        "/System/Volumes/Preboot/Cryptexes/App/System/Applications",
    ].map { URL(fileURLWithPath: $0, isDirectory: true).pathComponents }

    static func contains(_ bundleURL: URL) -> Bool {
        guard bundleURL.isFileURL else { return false }
        let url = bundleURL.standardizedFileURL
        guard url.pathExtension.lowercased() == "app" else { return false }

        let parents = url.pathComponents.dropLast()
        return !parents.contains(where: { $0.lowercased().hasSuffix(".app") })
            && applicationFolders.contains { parents.starts(with: $0) }
    }
}

struct AudioApplicationSnapshot: Equatable, Sendable {
    let applications: [AudioApplication]
    let outputDeviceUID: String?

    static let empty = AudioApplicationSnapshot(applications: [], outputDeviceUID: nil)
}

struct ApplicationVolumeTarget: Equatable, Sendable {
    let id: String
    let processObjectIDs: [AudioObjectID]
    let gain: Double
}

enum ApplicationVolumeRouteResult: Equatable, Sendable {
    case succeeded
    case failed
}

@MainActor
protocol AudioApplicationMonitoring: AnyObject {
    var onUpdate: ((AudioApplicationSnapshot) -> Void)? { get set }

    func start()
    func refresh()
    func stop()
}

@MainActor
protocol ApplicationVolumeRouting: AnyObject {
    var isSupported: Bool { get }

    func update(targets: [ApplicationVolumeTarget], outputDeviceUID: String?)
    func applyAndWait(
        targets: [ApplicationVolumeTarget],
        outputDeviceUID: String?
    ) async -> ApplicationVolumeRouteResult
    func requestSystemAudioAccess() async -> Bool
    func stop()
}

extension ApplicationVolumeRouting {
    func applyAndWait(
        targets: [ApplicationVolumeTarget],
        outputDeviceUID: String?
    ) async -> ApplicationVolumeRouteResult {
        update(targets: targets, outputDeviceUID: outputDeviceUID)
        await Task.yield()
        return .succeeded
    }
}

enum AppVolumeAccessState: Equatable {
    case unknown
    case requesting
    case granted
    case denied
}
