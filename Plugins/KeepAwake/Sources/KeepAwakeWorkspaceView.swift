import SwiftUI
import MacToolsPluginKit

/// The plugin's own window page. The plugin owns every decision; this model only
/// carries a ready-to-render snapshot and forwards user intent back to it.
@MainActor
final class KeepAwakeWorkspaceModel: ObservableObject {
    struct Choice: Identifiable, Equatable {
        let id: String
        let title: String
        let description: String?
        let isCaution: Bool

        init(id: String, title: String, description: String? = nil, isCaution: Bool = false) {
            self.id = id
            self.title = title
            self.description = description
            self.isCaution = isCaution
        }
    }

    struct Snapshot: Equatable {
        var isRunning = false
        var statusText = ""
        var errorMessage: String?
        var warnings: [String] = []
        var durationChoices: [Choice] = []
        var selectedDurationID = ""
        var behaviorChoices: [Choice] = []
        var selectedBehaviorID = ""
    }

    @Published private(set) var snapshot = Snapshot()

    var setEnabled: ((Bool) -> Void)?
    var setDuration: ((String) -> Void)?
    var setBehavior: ((String) -> Void)?

    func apply(_ snapshot: Snapshot) {
        guard self.snapshot != snapshot else { return }
        self.snapshot = snapshot
    }
}

@MainActor
struct KeepAwakeWorkspaceView: View {
    @ObservedObject var model: KeepAwakeWorkspaceModel
    let localization: PluginLocalization

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.section) {
                statusCard
                durationCard
                behaviorCard

                if !model.snapshot.warnings.isEmpty {
                    noticeCard(
                        title: localization.string("workspace.warnings.title", defaultValue: "注意"),
                        systemImage: "exclamationmark.triangle",
                        tone: .caution,
                        messages: model.snapshot.warnings
                    )
                }

                if let errorMessage = model.snapshot.errorMessage {
                    noticeCard(
                        title: localization.string("workspace.error.title", defaultValue: "错误"),
                        systemImage: "xmark.octagon",
                        tone: .error,
                        messages: [errorMessage]
                    )
                }
            }
            .padding(PluginSettingsTheme.Spacing.pagePadding)
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(.background)
    }

    private var statusCard: some View {
        HStack(spacing: PluginSettingsTheme.Spacing.rowContentControl) {
            Image(systemName: "moon.fill")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(Color(nsColor: .systemOrange))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.rowTitleDescription) {
                Text(localization.string("metadata.title", defaultValue: "阻止休眠"))
                    .font(PluginSettingsTheme.Typography.emphasizedRowTitle)
                Text(model.snapshot.statusText)
                    .font(PluginSettingsTheme.Typography.rowDescription)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .layoutPriority(1)

            Spacer(minLength: PluginSettingsTheme.Spacing.rowContentControl)

            Toggle(
                localization.string("workspace.toggle.title", defaultValue: "阻止休眠"),
                isOn: Binding(
                    get: { model.snapshot.isRunning },
                    set: { model.setEnabled?($0) }
                )
            )
            .labelsHidden()
            .toggleStyle(.switch)
        }
        .padding(PluginSettingsTheme.Spacing.cardContent)
        .pluginSettingsCardBackground()
    }

    private var durationCard: some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
            PluginWorkspaceSectionHeader(
                localization.string("workspace.duration.title", defaultValue: "持续时间"),
                systemImage: "timer"
            )

            Picker(
                localization.string("workspace.duration.title", defaultValue: "持续时间"),
                selection: Binding(
                    get: { model.snapshot.selectedDurationID },
                    set: { model.setDuration?($0) }
                )
            ) {
                ForEach(model.snapshot.durationChoices) { choice in
                    Text(choice.title).tag(choice.id)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var behaviorCard: some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
            PluginWorkspaceSectionHeader(
                localization.string("settings.mode.section", defaultValue: "行为"),
                systemImage: "slider.horizontal.3"
            )

            VStack(spacing: 0) {
                ForEach(Array(model.snapshot.behaviorChoices.enumerated()), id: \.element.id) { index, choice in
                    if index > 0 {
                        PluginSettingsListDivider()
                    }
                    behaviorRow(choice)
                }
            }
            .pluginSettingsCardBackground()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func behaviorRow(_ choice: KeepAwakeWorkspaceModel.Choice) -> some View {
        let isSelected = choice.id == model.snapshot.selectedBehaviorID

        return Button {
            guard !isSelected else { return }
            model.setBehavior?(choice.id)
        } label: {
            HStack(alignment: .top, spacing: PluginSettingsTheme.Spacing.rowContentControl) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(PluginSettingsTheme.Typography.rowIcon)
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.rowTitleDescription) {
                    Text(choice.title)
                        .font(PluginSettingsTheme.Typography.rowTitle)
                        .foregroundStyle(.primary)
                    if let description = choice.description, !description.isEmpty {
                        Text(description)
                            .font(PluginSettingsTheme.Typography.rowDescription)
                            .foregroundStyle(choice.isCaution ? Color(nsColor: .systemOrange) : Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .layoutPriority(1)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
            .padding(.vertical, PluginSettingsTheme.Spacing.interactiveRowVertical)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private enum NoticeTone {
        case caution
        case error
    }

    private func noticeCard(
        title: String,
        systemImage: String,
        tone: NoticeTone,
        messages: [String]
    ) -> some View {
        let tint: Color = tone == .error ? Color(nsColor: .systemRed) : Color(nsColor: .systemOrange)

        return VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.rowTitleDescription) {
            Label(title, systemImage: systemImage)
                .font(PluginSettingsTheme.Typography.rowTitle)
                .foregroundStyle(tint)
                .accessibilityAddTraits(.isHeader)

            ForEach(messages, id: \.self) { message in
                Text(message)
                    .font(PluginSettingsTheme.Typography.rowDescription)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(PluginSettingsTheme.Spacing.cardContent)
        .pluginSettingsCardBackground()
    }
}
