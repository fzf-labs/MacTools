import AppKit
import SwiftUI
import MacToolsPluginKit

private struct ScopedCollectionField: Identifiable {
    let scope: String
    let field: PluginSettingsCollectionField

    var id: String { "\(scope):\(field.id)" }
}

struct PluginSettingsCollectionView: View {
    let pluginID: String
    let access: PluginSettingsCollectionAccess?
    var externalRevision: UInt64 = 0
    let reload: () -> Void
    @State private var revision = 0
    @FocusState private var focusedField: String?

    var body: some View {
        let _ = (revision, externalRevision)
        if let snapshot = access?.snapshot() {
            ScrollViewReader { proxy in
                Form {
                    Section {
                        ForEach(snapshot.items) { item in
                            itemRow(item, selected: snapshot.editor?.itemID == item.id)
                        }
                        if !snapshot.commands.isEmpty {
                            commands(snapshot.commands)
                        }
                    }
                    if let editor = snapshot.editor {
                        let scope = editor.itemID ?? "__addition__"
                        Section(editor.title) {
                            ForEach(editor.fields.map { ScopedCollectionField(scope: scope, field: $0) }) { scoped in
                                fieldRow(scoped.field, itemID: editor.itemID, error: snapshot.error)
                                    .focused($focusedField, equals: scoped.field.id)
                                    .id(scoped.field.id)
                            }
                            if !editor.commands.isEmpty {
                                commands(editor.commands, itemID: editor.itemID)
                            }
                        }
                        .id("collection-editor")
                    }
                }
                .task(id: snapshot.error) {
                    guard let fieldID = snapshot.error?.fieldID else { return }
                    await Task.yield()
                    guard !Task.isCancelled else { return }
                    proxy.scrollTo(fieldID, anchor: .center)
                    focusedField = fieldID
                }
                .onChange(of: snapshot.editor?.itemID) { _, _ in
                    if snapshot.error == nil {
                        clearEditorFocus()
                    }
                }
                .onChange(of: snapshot.editor != nil) { hadEditor, hasEditor in
                    if !hadEditor && hasEditor && snapshot.error == nil {
                        proxy.scrollTo("collection-editor", anchor: .center)
                    }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if snapshot.status != nil || snapshot.error != nil || !snapshot.footerCommands.isEmpty {
                        footer(snapshot)
                    }
                }
            }
        } else {
            Button(FeatureL10n.string("重试"), action: reload)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func itemRow(_ item: PluginSettingsCollectionItem, selected: Bool) -> some View {
        HStack {
            Button {
                send(.select(itemID: item.id))
            } label: {
                HStack {
                    if let image = item.systemImage { Image(systemName: image) }
                    Text(item.title)
                    Spacer()
                    if let status = item.status { Text(status).foregroundStyle(.secondary) }
                }
                .padding(.vertical, 4)
                .padding(.horizontal, 6)
                .contentShape(Rectangle())
                .background(selected ? Color.accentColor.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 5))
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            if !item.commands.isEmpty {
                Menu {
                    ForEach(item.commands) { command in
                        Button(command.title, role: command.role == .destructive ? .destructive : nil) {
                            send(.command(id: command.id, itemID: item.id))
                        }
                        .disabled(!command.isEnabled)
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .accessibilityLabel(item.title)
            }
        }
    }

    @ViewBuilder
    private func fieldRow(_ field: PluginSettingsCollectionField, itemID: String?,
                          error: PluginSettingsCollectionError?) -> some View {
        let validationMessage = error?.itemID == itemID && error?.fieldID == field.id ? error?.message : nil
        switch field {
        case let .row(row) where row.isVisible:
            PluginSettingsRowView(pluginID: pluginID, row: row, requestsFocus: focusedField == row.id,
                                  validationMessage: validationMessage) {
                send(.field(itemID: itemID, action: $0))
            }
        case let .multilineText(id, title, value, help):
            VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.rowTitleDescription) {
                Text(title).font(PluginSettingsTheme.Typography.rowTitle)
                TextEditor(text: Binding(
                    get: { value },
                    set: { send(.field(itemID: itemID, action: .setText(controlID: id, value: $0, phase: .changed))) }
                ))
                .font(PluginSettingsTheme.Typography.monospacedValue)
                .frame(minHeight: 88)
                .accessibilityLabel(title)
                if let validationMessage {
                    Text(validationMessage).foregroundStyle(.red)
                } else if let help {
                    Text(help).foregroundStyle(.secondary)
                }
            }
        default:
            EmptyView()
        }
    }

    private func commands(_ commands: [PluginSettingsCollectionCommand], itemID: String? = nil) -> some View {
        HStack {
            ForEach(commands) { command in
                PluginSettingsActionButton(title: command.title, role: command.role) {
                    send(.command(id: command.id, itemID: itemID))
                }
                .disabled(!command.isEnabled)
            }
        }
    }

    private func footer(_ snapshot: PluginSettingsCollectionSnapshot) -> some View {
        VStack(spacing: 0) {
            Divider()
            HStack {
                if let error = snapshot.error, error.fieldID == nil {
                    Text(error.message).foregroundStyle(.red)
                } else if let status = snapshot.status {
                    Text(status).foregroundStyle(.secondary)
                }
                Spacer()
                commands(snapshot.footerCommands)
            }
            .padding(PluginSettingsTheme.Spacing.rowHorizontal)
            .background(PluginSettingsTheme.Palette.fieldBackground)
        }
    }

    private func send(_ action: PluginSettingsCollectionAction) {
        if case .select = action {
            clearEditorFocus()
        }
        access?.send(action)
        revision &+= 1
    }

    private func clearEditorFocus() {
        focusedField = nil
        if NSApp.keyWindow?.firstResponder is NSTextView {
            NSApp.keyWindow?.makeFirstResponder(nil)
        }
    }
}
