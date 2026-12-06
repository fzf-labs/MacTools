import Foundation
import MacToolsPluginKit

@MainActor
protocol ActionShortcutAssignmentPersisting: AnyObject {
    func object(forKey defaultName: String) -> Any?
    func data(forKey defaultName: String) -> Data?
    func bool(forKey defaultName: String) -> Bool
    func set(_ value: Any?, forKey defaultName: String)
    func removeObject(forKey defaultName: String)
}

extension UserDefaults: ActionShortcutAssignmentPersisting {}

enum ActionShortcutStoreWriteResult: Equatable {
    case committed
    case rejected(rollbackSucceeded: Bool)
}

enum ActionShortcutLegacyMigrationResult: Equatable {
    case migrated
    case alreadyMigrated
    case rejected(rollbackSucceeded: Bool)
}

struct ActionShortcutAssignmentRecord: Codable, Equatable, Hashable, Sendable, Identifiable {
    let id: UUID
    let reference: ActionReference
    let binding: ShortcutBinding

    init(
        id: UUID = UUID(),
        reference: ActionReference,
        binding: ShortcutBinding
    ) {
        self.id = id
        self.reference = reference
        self.binding = binding
    }
}

@MainActor
final class ActionShortcutAssignmentStore {
    private struct Payload: Codable {
        let version: Int
        let assignments: [ActionShortcutAssignmentRecord]
    }

    private struct Assignments {
        let records: [ActionShortcutAssignmentRecord]
        let firstByReference: [ActionReference: ActionShortcutAssignmentRecord]

        init(_ records: [ActionShortcutAssignmentRecord]) {
            self.records = records
            self.firstByReference = Dictionary(
                records.map { ($0.reference, $0) }, uniquingKeysWith: { first, _ in first }
            )
        }
    }

    private enum DecodedPayload {
        case assignments(Assignments)
        case invalidFormat
        case unreadable
    }

    private enum DefaultsKey {
        static let payload = "action-shortcuts.assignments"
        static let legacyAppMigration = "action-shortcuts.migrated-app-shortcuts"
        static let legacyPluginMigrationPrefix = "action-shortcuts.migrated-plugin."
        static let initialDefaultPrefix = "action-shortcuts.adopted-default."
        static let screenshotRecording = "action-shortcuts.migrated-screenshot-record"
    }

    static let maximumAssignmentCount = 512
    private static let currentVersion = 1

    private let defaults: any ActionShortcutAssignmentPersisting
    var preferencesBackupChangeReporter: PreferencesBackupChangeReporter?
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private var cachedPayload: (data: Data, decoded: DecodedPayload)?

    private(set) var loadError: String?
    init(
        userDefaults: UserDefaults = .standard,
        preferencesBackupChangeReporter: PreferencesBackupChangeReporter? = nil
    ) {
        self.defaults = userDefaults
        self.preferencesBackupChangeReporter = preferencesBackupChangeReporter
    }

    init(
        defaults: any ActionShortcutAssignmentPersisting,
        preferencesBackupChangeReporter: PreferencesBackupChangeReporter? = nil
    ) {
        self.defaults = defaults
        self.preferencesBackupChangeReporter = preferencesBackupChangeReporter
    }

    func assignments() -> [ActionShortcutAssignmentRecord] {
        loadAssignments()?.records ?? []
    }

    private func loadAssignments() -> Assignments? {
        guard let storedValue = defaults.object(forKey: DefaultsKey.payload) else {
            cachedPayload = nil
            loadError = nil
            return nil
        }
        guard let data = storedValue as? Data else {
            cachedPayload = nil
            loadError = FeatureL10n.string("快捷键数据无法读取。")
            return nil
        }

        // A separate store or preferences restore can replace the durable value.
        // Reuse validation and the lookup index only while the bytes still match.
        let decoded: DecodedPayload
        if let cachedPayload, cachedPayload.data == data {
            decoded = cachedPayload.decoded
        } else {
            decoded = decode(data)
            cachedPayload = (data, decoded)
        }
        switch decoded {
        case let .assignments(assignments):
            loadError = nil
            return assignments
        case .invalidFormat:
            loadError = FeatureL10n.string("快捷键数据格式无效。")
        case .unreadable:
            loadError = FeatureL10n.string("快捷键数据无法读取。")
        }
        return nil
    }

    private func decode(_ data: Data) -> DecodedPayload {
        guard let payload = try? decoder.decode(Payload.self, from: data) else { return .unreadable }
        guard payload.version == Self.currentVersion,
              payload.assignments.count <= Self.maximumAssignmentCount,
              Set(payload.assignments.map(\.id)).count == payload.assignments.count else {
            return .invalidFormat
        }
        return .assignments(Assignments(payload.assignments))
    }

    @discardableResult
    func replaceAll(
        _ assignments: [ActionShortcutAssignmentRecord],
        reportsCommittedChange: Bool = true
    ) -> ActionShortcutStoreWriteResult {
        replaceAll(
            assignments,
            allowsRecovery: false,
            reportsCommittedChange: reportsCommittedChange
        )
    }

    @discardableResult
    func replaceAllForRecovery(
        _ assignments: [ActionShortcutAssignmentRecord]
    ) -> ActionShortcutStoreWriteResult {
        replaceAll(assignments, allowsRecovery: true, reportsCommittedChange: true)
    }

    func reportCommittedAssignmentsChange() {
        preferencesBackupChangeReporter?.didPersist(.actionShortcutAssignments)
    }

    private func replaceAll(
        _ assignments: [ActionShortcutAssignmentRecord],
        allowsRecovery: Bool,
        reportsCommittedChange: Bool
    ) -> ActionShortcutStoreWriteResult {
        let previousAssignments = self.assignments()
        let previousPayloadWasValid = loadError == nil
        guard allowsRecovery || previousPayloadWasValid else {
            return .rejected(rollbackSucceeded: true)
        }
        guard assignments.count <= Self.maximumAssignmentCount,
              Set(assignments.map(\.id)).count == assignments.count,
              let data = encodedPayload(assignments) else {
            return .rejected(rollbackSucceeded: true)
        }
        if previousPayloadWasValid, previousAssignments == assignments {
            return .committed
        }
        let previousValue = defaults.object(forKey: DefaultsKey.payload)
        defaults.set(data, forKey: DefaultsKey.payload)
        guard defaults.data(forKey: DefaultsKey.payload) == data else {
            return .rejected(
                rollbackSucceeded: restore(previousValue, forKey: DefaultsKey.payload)
            )
        }
        cachedPayload = (data, .assignments(Assignments(assignments)))
        loadError = nil
        if reportsCommittedChange {
            reportCommittedAssignmentsChange()
        }
        return .committed
    }

    func assignment(for reference: ActionReference) -> ActionShortcutAssignmentRecord? {
        loadAssignments()?.firstByReference[reference]
    }

    @discardableResult
    func migrateLegacyAppAssignments(
        _ candidates: [(reference: ActionReference, binding: ShortcutBinding)],
        didPersist: () -> Void
    ) -> ActionShortcutLegacyMigrationResult {
        guard !hasMigratedLegacyAppAssignments else {
            return .alreadyMigrated
        }

        var records = assignments()
        guard loadError == nil else { return .rejected(rollbackSucceeded: true) }
        var references = Set(records.map(\.reference))
        for candidate in candidates where references.insert(candidate.reference).inserted {
            records.append(
                ActionShortcutAssignmentRecord(
                    reference: candidate.reference,
                    binding: candidate.binding
                )
            )
        }
        return migrate(
            records: records,
            markerKey: DefaultsKey.legacyAppMigration,
            didPersist: didPersist
        )
    }

    @discardableResult
    func migrateLegacyPluginAssignments(
        pluginID: String,
        assignments: [LegacyActionShortcutAssignment],
        didPersist: () -> Void
    ) -> ActionShortcutLegacyMigrationResult {
        let migrationKey = DefaultsKey.legacyPluginMigrationPrefix + pluginID
        guard !hasMigratedLegacyPluginAssignments(pluginID: pluginID) else {
            return .alreadyMigrated
        }

        var records = self.assignments()
        guard loadError == nil else { return .rejected(rollbackSucceeded: true) }
        var references = Set(records.map(\.reference))
        for assignment in assignments where references.insert(assignment.reference).inserted {
            records.append(
                ActionShortcutAssignmentRecord(
                    reference: assignment.reference,
                    binding: assignment.binding
                )
            )
        }
        return migrate(records: records, markerKey: migrationKey, didPersist: didPersist)
    }

    var hasMigratedLegacyAppAssignments: Bool {
        defaults.bool(forKey: DefaultsKey.legacyAppMigration)
    }

    func hasMigratedLegacyPluginAssignments(pluginID: String) -> Bool {
        defaults.bool(forKey: DefaultsKey.legacyPluginMigrationPrefix + pluginID)
    }

    /// Moves the Screenshot recording shortcut onto the Screen Recording plugin once.
    @discardableResult
    func migrateScreenshotRecordingShortcut(
        legacyBinding: ShortcutBinding?
    ) -> ActionShortcutLegacyMigrationResult {
        let marker = DefaultsKey.screenshotRecording
        guard !defaults.bool(forKey: marker) else { return .alreadyMigrated }
        var records = assignments()
        guard loadError == nil else { return .rejected(rollbackSucceeded: true) }
        let source = ActionKey(providerID: "screenshot", actionID: "record")
        let destination = ActionKey(providerID: "screen-recording", actionID: "record")
        var changed = false
        if let index = records.firstIndex(where: { $0.reference.key == source }) {
            let existing = records[index]
            if records.contains(where: { $0.reference.key == destination }) {
                records.remove(at: index)
            } else {
                records[index] = ActionShortcutAssignmentRecord(
                    id: existing.id,
                    reference: ActionReference(
                        key: destination,
                        schemaVersion: existing.reference.schemaVersion,
                        parameters: existing.reference.parameters
                    ),
                    binding: existing.binding
                )
            }
            changed = true
        } else if let legacyBinding, !records.contains(where: { $0.reference.key == destination }) {
            records.append(ActionShortcutAssignmentRecord(
                reference: ActionReference(key: destination),
                binding: legacyBinding
            ))
            changed = true
        }
        guard changed else {
            defaults.set(true, forKey: marker)
            return .alreadyMigrated
        }
        return migrate(records: records, markerKey: marker, didPersist: {})
    }

    func hasAdoptedInitialDefault(for key: ActionKey) -> Bool {
        defaults.bool(forKey: DefaultsKey.initialDefaultPrefix + key.id)
    }

    func markInitialDefaultAdopted(for key: ActionKey) {
        defaults.set(true, forKey: DefaultsKey.initialDefaultPrefix + key.id)
    }

    private func migrate(
        records: [ActionShortcutAssignmentRecord],
        markerKey: String,
        didPersist: () -> Void
    ) -> ActionShortcutLegacyMigrationResult {
        let previousAssignments = assignments()
        guard records.count <= Self.maximumAssignmentCount,
              Set(records.map(\.id)).count == records.count,
              let candidateData = encodedPayload(records) else {
            return .rejected(rollbackSucceeded: true)
        }
        let previousValue = defaults.object(forKey: DefaultsKey.payload)
        let previousMarker = defaults.object(forKey: markerKey)

        defaults.set(candidateData, forKey: DefaultsKey.payload)
        guard defaults.data(forKey: DefaultsKey.payload) == candidateData else {
            let payloadRestored = restore(previousValue, forKey: DefaultsKey.payload)
            let markerRestored = restore(previousMarker, forKey: markerKey)
            return .rejected(rollbackSucceeded: payloadRestored && markerRestored)
        }

        defaults.set(true, forKey: markerKey)
        guard defaults.bool(forKey: markerKey),
              defaults.data(forKey: DefaultsKey.payload) == candidateData else {
            let payloadRestored = restore(previousValue, forKey: DefaultsKey.payload)
            let markerRestored = restore(previousMarker, forKey: markerKey)
            return .rejected(rollbackSucceeded: payloadRestored && markerRestored)
        }

        cachedPayload = (candidateData, .assignments(Assignments(records)))
        loadError = nil
        didPersist()
        if previousAssignments != records {
            preferencesBackupChangeReporter?.didPersist(.actionShortcutAssignments)
        }
        return .migrated
    }

    private func encodedPayload(
        _ assignments: [ActionShortcutAssignmentRecord]
    ) -> Data? {
        try? encoder.encode(
            Payload(version: Self.currentVersion, assignments: assignments)
        )
    }

    private func restore(_ value: Any?, forKey key: String) -> Bool {
        if let value {
            defaults.set(value, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
        return valuesMatch(defaults.object(forKey: key), value)
    }

    private func valuesMatch(_ lhs: Any?, _ rhs: Any?) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil):
            true
        case let (lhs as NSObject, rhs as NSObject):
            lhs.isEqual(rhs)
        default:
            false
        }
    }
}
