import AppKit
import Foundation
import MacToolsPluginKit

enum SelectedTextCaptureStrategyID: String, Equatable, Sendable {
    case accessibility
    case browserAppleScript
    case simulatedCopy
}

struct SelectedTextCaptureContext: Sendable {
    let frontmostApplicationBundleID: String?
    let frontmostApplicationLocalizedName: String?
    let frontmostApplicationProcessIdentifier: pid_t?

    init(
        frontmostApplicationBundleID: String? = nil,
        frontmostApplicationLocalizedName: String? = nil,
        frontmostApplicationProcessIdentifier: pid_t? = nil
    ) {
        self.frontmostApplicationBundleID = frontmostApplicationBundleID
        self.frontmostApplicationLocalizedName = frontmostApplicationLocalizedName
        self.frontmostApplicationProcessIdentifier = frontmostApplicationProcessIdentifier
    }

    init(frontmostApplication: NSRunningApplication?) {
        frontmostApplicationBundleID = frontmostApplication?.bundleIdentifier
        frontmostApplicationLocalizedName = frontmostApplication?.localizedName
        frontmostApplicationProcessIdentifier = frontmostApplication?.processIdentifier
    }
}

struct SelectedTextCaptureResult: Equatable, Sendable {
    let text: String?
    let strategyID: SelectedTextCaptureStrategyID?
    let isEditable: Bool
    let sourceApplicationBundleID: String?
    let failureReason: String?
    var requiresAccessibilityPermission = false

    static func failure(
        strategyID: SelectedTextCaptureStrategyID,
        context: SelectedTextCaptureContext,
        reason: String,
        requiresAccessibilityPermission: Bool = false
    ) -> SelectedTextCaptureResult {
        SelectedTextCaptureResult(
            text: nil,
            strategyID: strategyID,
            isEditable: false,
            sourceApplicationBundleID: context.frontmostApplicationBundleID,
            failureReason: reason,
            requiresAccessibilityPermission: requiresAccessibilityPermission
        )
    }

    static func permissionRequired(
        strategyID: SelectedTextCaptureStrategyID,
        context: SelectedTextCaptureContext,
        localization: PluginLocalization
    ) -> SelectedTextCaptureResult {
        failure(
            strategyID: strategyID,
            context: context,
            reason: localization.string("capture.error.permissionRequired", defaultValue: "需要辅助功能授权"),
            requiresAccessibilityPermission: true
        )
    }

    static let missing = missing()

    static func missing(
        localization: PluginLocalization = PluginLocalization(bundle: .main)
    ) -> SelectedTextCaptureResult {
        SelectedTextCaptureResult(
            text: nil,
            strategyID: nil,
            isEditable: false,
            sourceApplicationBundleID: nil,
            failureReason: localization.string("capture.error.missingSelection", defaultValue: "未找到选中文本")
        )
    }
}

@MainActor
protocol SelectedTextCaptureProviding {
    func capture(context: SelectedTextCaptureContext) async -> SelectedTextCaptureResult
}

@MainActor
protocol SelectedTextCapturing: SelectedTextCaptureProviding {
    var strategyID: SelectedTextCaptureStrategyID { get }
}
