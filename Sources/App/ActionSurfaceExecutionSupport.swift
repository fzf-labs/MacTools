import MacToolsPluginKit

enum ActionSurfaceExecutionSupport {
    static func preferredMode(for definition: ActionDefinition) -> ActionExecutionMode? {
        if definition.capabilities.contains(.foregroundInteractive) {
            return .foreground
        }
        if definition.capabilities.contains(.background) {
            return .background
        }
        return nil
    }

    static func continuesAfterSurfaceDismissal(for definition: ActionDefinition) -> Bool {
        definition.capabilities.contains(.reportsProgress)
    }

    static func feedback(for outcome: ActionExecutionOutcome) -> String? {
        switch outcome {
        case .completed(.succeeded): nil
        case let .completed(.failed(message)): message
        case .completed(.cancelled): FeatureL10n.string("操作已取消。")
        case let .rejected(rejection): message(for: rejection)
        }
    }

    static func message(for rejection: ActionExecutionRejection) -> String {
        switch rejection {
        case .unknownAction: FeatureL10n.string("找不到对应操作。")
        case let .invalidParameters(reason): FeatureL10n.format("操作参数无效：%@", reason)
        case let .unavailable(reason): reason ?? FeatureL10n.string("操作不可用。")
        case .backgroundExecutionUnsupported: FeatureL10n.string("操作不能在后台运行。")
        case .foregroundExecutionUnsupported: FeatureL10n.string("操作不能以交互方式运行。")
        case .automaticExecutionUnsupported: FeatureL10n.string("此操作未获准自动运行。")
        case .confirmationRequiredForAutomaticExecution:
            FeatureL10n.string("工作流包含需要确认的操作，无法自动运行。")
        case .externalInvocationUnavailable: FeatureL10n.string("此操作不允许从外部调用。")
        case .systemExposureUnavailable: FeatureL10n.string("操作不可用。")
        case .confirmationUnavailable: FeatureL10n.string("无法显示操作确认。")
        case .confirmationDenied: FeatureL10n.string("操作已取消。")
        case .confirmationTimedOut: FeatureL10n.string("确认已超时。")
        case .actionAlreadyRunning: FeatureL10n.string("此操作正在运行。")
        case .providerChanged: FeatureL10n.string("操作提供方已发生变化，请重试。")
        case let .providerFailure(message): message
        case .executionTimedOut: FeatureL10n.string("操作超时。")
        }
    }
}
