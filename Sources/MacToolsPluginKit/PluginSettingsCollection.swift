/// Adds an editable collection to a named form section with an empty row list.
@MainActor
public protocol PluginSettingsCollectionProviding: AnyObject {
    var settingsCollectionSectionIDs: Set<String> { get }
    func makeSettingsCollectionSession(sectionID: String) -> (any PluginSettingsCollectionSession)?
}

/// One settings window owns the lifetime of the session. A nil snapshot invalidates the draft.
@MainActor
public protocol PluginSettingsCollectionSession: AnyObject {
    var snapshot: PluginSettingsCollectionSnapshot? { get }
    func handle(_ action: PluginSettingsCollectionAction)
}

public enum PluginSettingsCollectionAction {
    case select(itemID: String)
    case field(itemID: String?, action: PluginSettingsAction)
    case command(id: String, itemID: String?)
}

public struct PluginSettingsCollectionCommand: Identifiable {
    public let id: String
    public let title: String
    public let role: PluginSettingsActionRole
    public let isEnabled: Bool

    public init(id: String, title: String, role: PluginSettingsActionRole = .normal, isEnabled: Bool = true) {
        self.id = id
        self.title = title
        self.role = role
        self.isEnabled = isEnabled
    }
}

public struct PluginSettingsCollectionItem: Identifiable {
    public let id: String
    public let title: String
    public let systemImage: String?
    public let status: String?
    public let commands: [PluginSettingsCollectionCommand]

    public init(id: String, title: String, systemImage: String? = nil, status: String? = nil,
                commands: [PluginSettingsCollectionCommand] = []) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.status = status
        self.commands = commands
    }
}

public enum PluginSettingsCollectionField: Identifiable {
    case row(PluginSettingsRow)
    case multilineText(id: String, title: String, value: String, help: String?)

    public var id: String {
        switch self {
        case let .row(row): row.id
        case let .multilineText(id, _, _, _): id
        }
    }
}

public struct PluginSettingsCollectionEditor {
    public let title: String
    public let itemID: String?
    public let fields: [PluginSettingsCollectionField]
    public let commands: [PluginSettingsCollectionCommand]

    public init(title: String, itemID: String?, fields: [PluginSettingsCollectionField],
                commands: [PluginSettingsCollectionCommand] = []) {
        self.title = title
        self.itemID = itemID
        self.fields = fields
        self.commands = commands
    }
}

public struct PluginSettingsCollectionError: Equatable {
    public let message: String
    public let itemID: String?
    public let fieldID: String?

    public init(message: String, itemID: String? = nil, fieldID: String? = nil) {
        self.message = message
        self.itemID = itemID
        self.fieldID = fieldID
    }
}

public struct PluginSettingsCollectionSnapshot {
    public let items: [PluginSettingsCollectionItem]
    public let editor: PluginSettingsCollectionEditor?
    public let commands: [PluginSettingsCollectionCommand]
    public let footerCommands: [PluginSettingsCollectionCommand]
    public let status: String?
    public let error: PluginSettingsCollectionError?

    public init(items: [PluginSettingsCollectionItem], editor: PluginSettingsCollectionEditor? = nil,
                commands: [PluginSettingsCollectionCommand] = [], footerCommands: [PluginSettingsCollectionCommand] = [],
                status: String? = nil, error: PluginSettingsCollectionError? = nil) {
        self.items = items
        self.editor = editor
        self.commands = commands
        self.footerCommands = footerCommands
        self.status = status
        self.error = error
    }
}
