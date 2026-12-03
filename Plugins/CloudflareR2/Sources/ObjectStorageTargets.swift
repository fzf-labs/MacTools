import Foundation
import MacToolsPluginKit

struct ObjectStorageTarget: Codable, Equatable, Identifiable {
    static let legacyID = "legacy-cloudflare-r2"

    let id: String
    var name = ""
    var configuration: R2Configuration

    var title: String {
        if !name.isEmpty { return name }
        let provider = configuration.provider.title
        return configuration.bucket.isEmpty ? provider : "\(provider) · \(configuration.bucket)"
    }

    func normalized() -> Self {
        let whitespace = CharacterSet.whitespacesAndNewlines
        var target = self
        target.name = name.trimmingCharacters(in: whitespace)
        target.configuration.bucket = configuration.bucket.trimmingCharacters(in: whitespace)
        target.configuration.accountID = configuration.accountID.trimmingCharacters(in: whitespace)
        target.configuration.region = configuration.region.trimmingCharacters(in: whitespace)
        target.configuration.endpoint = configuration.endpoint.trimmingCharacters(in: whitespace)
        target.configuration.accessKeyID = configuration.accessKeyID.trimmingCharacters(in: whitespace)
        target.configuration.publicBaseURL = configuration.publicBaseURL.trimmingCharacters(in: whitespace)
        target.configuration.objectPrefix = configuration.objectPrefix.trimmingCharacters(in: whitespace)
        return target
    }
}

protocol ObjectStorageSecretStoring: R2SecretStoring {
    func removeSecret() throws
}

extension R2KeychainSecretStore: ObjectStorageSecretStoring {}

@MainActor
final class ObjectStorageTargets {
    private struct State: Codable {
        var targets: [ObjectStorageTarget] = []
        var selectedID: String? = ObjectStorageTarget.legacyID
    }

    private static let storageKey = "object-storage.targets"
    private let storage: any PluginStorage
    private let legacy: R2ConfigurationStore
    private let makeSecretStore: (String) -> any ObjectStorageSecretStoring
    private var state: State
    private var storedKeyIDs: Set<String>
    var onChange: (() -> Void)?

    init(
        storage: any PluginStorage, legacy: R2ConfigurationStore,
        makeSecretStore: @escaping (String) -> any ObjectStorageSecretStoring = {
            R2KeychainSecretStore(account: "target-\($0)")
        }
    ) {
        self.storage = storage
        self.legacy = legacy
        self.makeSecretStore = makeSecretStore
        state = storage.data(forKey: Self.storageKey)
            .flatMap { try? JSONDecoder().decode(State.self, from: $0) } ?? State()
        storedKeyIDs = Set(state.targets.compactMap { target in
            (try? makeSecretStore(target.id).containsSecret()) == true ? target.id : nil
        })
    }

    var selectedID: String? { state.selectedID }
    var selectedTarget: ObjectStorageTarget? { targets.first { $0.id == selectedID } }

    var targets: [ObjectStorageTarget] {
        let existing = legacy.savedConfiguration
        guard !existing.bucket.isEmpty || !existing.accountID.isEmpty || !existing.accessKeyID.isEmpty
            || !existing.publicBaseURL.isEmpty || !existing.objectPrefix.isEmpty else { return state.targets }
        return [.init(id: ObjectStorageTarget.legacyID, configuration: existing)] + state.targets
    }

    var readyTargets: [ObjectStorageTarget] {
        targets.filter { $0.configuration.isComplete && hasSecret($0) }
    }

    func hasSecret(_ target: ObjectStorageTarget) -> Bool {
        if target.id == ObjectStorageTarget.legacyID { return legacy.hasStoredSecret }
        return storedKeyIDs.contains(target.id)
    }

    func loadSecret(for target: ObjectStorageTarget) throws -> String {
        if target.id == ObjectStorageTarget.legacyID { return try legacy.loadSecret() }
        guard let secret = try makeSecretStore(target.id).loadSecret(), !secret.isEmpty else {
            throw R2UploadError.missingSecret
        }
        return secret
    }

    func select(_ target: ObjectStorageTarget) throws {
        guard targets.contains(target), target.configuration.isComplete, hasSecret(target) else {
            throw R2UploadError.incompleteConfiguration
        }
        guard target.id != selectedID else { return }
        var next = state
        next.selectedID = target.id
        persist(next, encoded: try JSONEncoder().encode(next))
    }

    func save(_ target: ObjectStorageTarget, secret: String) throws {
        let config = target.configuration
        guard config.isComplete else { throw R2UploadError.invalidConfiguration }

        let old = targets.first { $0.id == target.id }
        if secret.isEmpty {
            guard let old, hasSecret(old), canKeepSecret(from: old.configuration, for: config) else {
                throw R2UploadError.missingSecret
            }
        } else if config.provider == .azureBlobStorage {
            _ = try AzureBlobSAS.query(from: secret)
        }

        if target.id == ObjectStorageTarget.legacyID {
            try legacy.saveLegacyConfiguration(config, secret: secret)
            onChange?()
            return
        }

        var next = state
        if let index = next.targets.firstIndex(where: { $0.id == target.id }) {
            next.targets[index] = target
        } else {
            next.targets.append(target)
            // Keep the original R2 target selected for users upgrading from a working setup.
            if next.selectedID == nil
                || (next.selectedID == ObjectStorageTarget.legacyID && !readyTargets.contains(where: { $0.id == next.selectedID })) {
                next.selectedID = target.id
            }
        }
        let encoded = try JSONEncoder().encode(next)
        if !secret.isEmpty {
            try makeSecretStore(target.id).saveSecret(secret)
            storedKeyIDs.insert(target.id)
        }
        persist(next, encoded: encoded)
    }

    func remove(_ target: ObjectStorageTarget) throws {
        guard target.id != ObjectStorageTarget.legacyID else { return }
        var next = state
        next.targets.removeAll { $0.id == target.id }
        // Deleting the default requires an explicit selection before the next upload.
        if next.selectedID == target.id { next.selectedID = nil }
        let encoded = try JSONEncoder().encode(next)
        try makeSecretStore(target.id).removeSecret()
        storedKeyIDs.remove(target.id)
        persist(next, encoded: encoded)
    }

    private func canKeepSecret(from old: R2Configuration, for new: R2Configuration) -> Bool {
        old.provider == new.provider && old.accessKeyID == new.accessKeyID
            && old.accountID == new.accountID && old.endpoint == new.endpoint
            && (new.provider != .azureBlobStorage || old.bucket == new.bucket)
    }

    private func persist(_ next: State, encoded: Data) {
        storage.set(encoded, forKey: Self.storageKey)
        state = next
        onChange?()
    }
}
