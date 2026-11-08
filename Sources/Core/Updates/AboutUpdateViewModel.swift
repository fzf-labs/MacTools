import Combine
import SwiftUI

@MainActor
protocol AppUpdating: AnyObject {
    var availableUpdateVersion: String? { get }
    var availableUpdateURL: URL? { get }
    func checkForUpdateInformation() async -> AppUpdateProbeResult
    func openReleasePage()
}

enum AppUpdateProbeResult: Equatable {
    case upToDate
    case updateAvailable(version: String, pageURL: URL)
    case error(message: String)
}

enum AboutUpdateState: Equatable {
    case idle
    case checking
    case upToDate
    case updateAvailable(version: String)
    case error(message: String)
}

@MainActor
final class AboutUpdateViewModel: ObservableObject {
    @Published private(set) var state: AboutUpdateState = .idle

    private let updater: any AppUpdating

    init(updater: any AppUpdating) {
        self.updater = updater
    }

    var primaryButtonTitle: String {
        shouldOfferDownload
            ? AppL10n.settings("about.update.openRelease", defaultValue: "前往下载")
            : AppL10n.settings("about.update.check", defaultValue: "检查更新")
    }

    var isPrimaryButtonDisabled: Bool {
        state == .checking
    }

    var statusHeadline: String {
        switch state {
        case .idle:
            return AppL10n.settings("about.update.headline.idle", defaultValue: "检查最新版本")
        case .checking:
            return AppL10n.settings("about.update.headline.checking", defaultValue: "正在检查更新…")
        case .upToDate:
            return AppL10n.settings("about.update.headline.upToDate", defaultValue: "当前已是最新版本")
        case let .updateAvailable(version):
            return AppL10n.settingsFormat("about.update.headline.availableFormat", defaultValue: "检测到新版本 %@", version)
        case .error:
            return AppL10n.settings("about.update.headline.failed", defaultValue: "检查更新失败")
        }
    }

    var statusDetail: String? {
        switch state {
        case .idle:
            return nil
        case .checking:
            return AppL10n.settings("about.update.detail.checking", defaultValue: "正在获取最新 Release 信息，请稍候。")
        case .upToDate:
            return AppL10n.settings("about.update.detail.upToDate", defaultValue: "当前已是最新版本。")
        case .updateAvailable:
            return AppL10n.settings(
                "about.update.detail.available",
                defaultValue: "已发现更高版本，点击“前往下载”打开 GitHub Release。"
            )
        case let .error(message):
            return message
        }
    }

    var statusSystemImage: String {
        switch state {
        case .idle:
            return "arrow.triangle.2.circlepath"
        case .checking:
            return "clock.arrow.circlepath"
        case .upToDate:
            return "checkmark.seal.fill"
        case .updateAvailable:
            return "sparkles"
        case .error:
            return "exclamationmark.triangle.fill"
        }
    }

    var statusColor: Color {
        switch state {
        case .idle, .checking:
            return .accentColor
        case .upToDate:
            return .green
        case .updateAvailable:
            return .orange
        case .error:
            return .red
        }
    }

    func performPrimaryAction() async {
        if shouldOfferDownload {
            updater.openReleasePage()
        } else {
            await probeForUpdates()
        }
    }

    func performRequestedUpdateAction(version: String?) async {
        guard let version, updater.availableUpdateURL != nil else {
            await probeForUpdates()
            return
        }
        state = .updateAvailable(version: version)
    }

    private var shouldOfferDownload: Bool {
        if case .updateAvailable = state {
            return true
        }
        return false
    }

    private func probeForUpdates() async {
        guard state != .checking else {
            return
        }

        state = .checking
        switch await updater.checkForUpdateInformation() {
        case .upToDate:
            state = .upToDate
        case let .updateAvailable(version, _):
            state = .updateAvailable(version: version)
        case let .error(message):
            state = .error(message: message)
        }
    }
}
