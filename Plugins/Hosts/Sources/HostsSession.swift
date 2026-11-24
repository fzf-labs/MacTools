import Combine
import Foundation
import MacToolsPluginKit

enum HostsFailure: Equatable {
    case brokenMarkers
    case invalidLines(count: Int, example: Int)
    case tooLarge
    case backupFailed
    case notRegularFile
    case writeFailed
    case verificationFailed
    case unreadable
    case markerInScheme
    case cancelled
    case saveFailed
    case clipboardEmpty
    case noManagedContent
    case tooManySchemes
    case emptyResult
}

enum HostsDialog: Equatable {
    case delete(UUID)
}

enum HostsEditorMode: String, Equatable {
    case entries
    case source
}

@MainActor
final class HostsSession: ObservableObject {
    @Published private(set) var schemes: [HostScheme] = []
    @Published private(set) var selection: HostsSelection = .system
    @Published private(set) var region: HostsRegion?
    @Published private(set) var isReading = true
    @Published private(set) var isApplying = false
    @Published private(set) var failure: HostsFailure?
    @Published private(set) var draft: [HostsLine] = []
    @Published private(set) var isLoadingDraft = false
    @Published private(set) var editorMode: HostsEditorMode = .entries
    @Published var dialog: HostsDialog?
    @Published var isChoosingBackup = false
    @Published private(set) var backups: [HostsBackup] = []
    @Published var selectedBackupName: String?

    let localization: PluginLocalization
    private var revertEnabled: (id: UUID, wasEnabled: Bool, generation: Int)?
    private var writeTask: Task<Void, Never>?
    private var writeGeneration = 0
    private var writeAgain = false
    let hostsPath: String

    private let directory: URL
    private let coordinator: HostsApplyCoordinator
    private var allowsSave = true
    private var draftIsStale = false
    private var draftGeneration = 0
    private var draftIndex: [UUID: Int] = [:]
    private var parsedDrafts: [UUID: ParsedDraft] = [:]
    private var parsedOrder: [UUID] = []
    private var entryCounts: [UUID: Int] = [:]
    private var conflictGeneration = 0
    private var renderedConflictGeneration = -1
    private var renderedConflicts: [HostsNameIssue] = []
    private var currentFile: String?

    private struct ParsedDraft {
        var content: String
        var lines: [HostsLine]
        var index: [UUID: Int]
    }

    init(
        directory: URL,
        hostsPath: String,
        fileIO: any HostsFileIO,
        localization: PluginLocalization
    ) {
        self.directory = directory
        self.hostsPath = hostsPath
        self.localization = localization
        coordinator = HostsApplyCoordinator(
            hostsPath: hostsPath,
            backupDirectory: directory.appendingPathComponent("backups", isDirectory: true),
            fileIO: fileIO
        )
        do {
            let snapshot = try HostsLibraryStore.load(from: directory)
            schemes = snapshot.library.schemes
            if snapshot.status != .existing {
                try HostsLibraryStore.save(HostsLibrary(version: 1, schemes: schemes), to: directory)
            }
        } catch {
            schemes = []
            allowsSave = false
            failure = .saveFailed
        }
        selection = schemes.first.map { .scheme($0.id) } ?? .system
        for scheme in schemes {
            entryCounts[scheme.id] = HostsDocument.contentLineCount(scheme.content)
        }
        loadDraft()
    }

    var selectedScheme: HostScheme? {
        guard case .scheme(let id) = selection else { return nil }
        return schemes.first { $0.id == id }
    }

    func entryCount(for id: UUID) -> Int {
        entryCounts[id] ?? 0
    }

    /// Cached until the library or the system file changes. Switching groups only reads this.
    var configuredConflicts: [HostsNameIssue] {
        if renderedConflictGeneration != conflictGeneration {
            renderedConflictGeneration = conflictGeneration
            renderedConflicts = region.map {
                HostsDocument.nameIssues(region: $0, schemes: schemes, includeDisabledSchemes: true)
                    .filter(\.addressesDiffer)
            } ?? []
        }
        return renderedConflicts
    }

    func record(for id: UUID) -> HostsRecord {
        if let index = draftIndex[id], draft.indices.contains(index), case .record(let record) = draft[index].kind {
            return record
        }
        return HostsRecord(isEnabled: true, address: "", names: "", comment: "")
    }

    func reloadSystem() async {
        isReading = true
        defer { isReading = false }
        do {
            let text = try await readSystemFile()
            guard text.utf8.count <= HostsDocument.maxFileBytes else {
                currentFile = nil
                replaceRegion(nil)
                failure = .tooLarge
                return
            }
            let normalized = HostsDocument.normalize(text)
            currentFile = normalized
            replaceRegion(try HostsDocument.split(normalized))
            if failure == .unreadable || failure == .brokenMarkers || failure == .tooLarge {
                failure = nil
            }
        } catch let error as HostsFileError {
            currentFile = nil
            replaceRegion(nil)
            present(error)
        } catch {
            currentFile = nil
            replaceRegion(nil)
            failure = .unreadable
        }
    }

    func select(_ next: HostsSelection) {
        guard next != selection else { return }
        selection = next
        showDraft(allowingAsync: true)
    }

    func setEditorMode(_ mode: HostsEditorMode) {
        editorMode = mode
        if mode == .entries {
            if draftIsStale {
                showDraft(allowingAsync: true)
            }
            return
        }
        guard isLoadingDraft else { return }
        draftGeneration += 1
        isLoadingDraft = false
        draftIsStale = true
    }

    func addScheme() {
        guard allowsSave, schemes.count < HostsLibrary.maxSchemes else {
            failure = .tooManySchemes
            return
        }
        let scheme = HostScheme(id: UUID(), name: "Hosts", content: "", isEnabled: false)
        schemes.append(scheme)
        selection = .scheme(scheme.id)
        editorMode = .entries
        loadDraft()
        failure = nil
        persist()
    }

    func duplicate(_ id: UUID) {
        guard allowsSave, schemes.count < HostsLibrary.maxSchemes, let scheme = schemes.first(where: { $0.id == id }) else {
            failure = .tooManySchemes
            return
        }
        let suffix = localization.string("window.duplicate.suffix", defaultValue: "副本")
        let copy = HostScheme(
            id: UUID(),
            name: uniqueName("\(HostsLibraryStore.sanitizedName(scheme.name)) \(suffix)"),
            content: scheme.content,
            isEnabled: false
        )
        schemes.append(copy)
        selection = .scheme(copy.id)
        loadDraft()
        failure = nil
        persist()
    }

    func setEnabled(_ id: UUID, _ isEnabled: Bool) {
        guard let previous = schemes.first(where: { $0.id == id })?.isEnabled, previous != isEnabled else { return }
        update(id) { $0.isEnabled = isEnabled }
        let generation = nextWriteGeneration()
        revertEnabled = (id, previous, generation)
        scheduleWrite(generation: generation, immediate: true)
    }

    func rename(_ id: UUID, to name: String) {
        update(id) { $0.name = limitedName(name) }
        scheduleEnabledWrite(for: id)
    }

    func updateSource(_ content: String) {
        guard case .scheme(let id) = selection else { return }
        guard content != schemes.first(where: { $0.id == id })?.content else { return }
        guard content.utf8.count <= HostsDocument.maxSchemeBytes else {
            failure = .tooLarge
            return
        }
        update(id, resetFailure: false) { $0.content = content }
        draftIsStale = true
        if content.contains(HostsDocument.beginMarker) || content.contains(HostsDocument.endMarker) {
            failure = .markerInScheme
            return
        }
        scheduleEnabledWrite(for: id)
    }

    func updateRecord(id: UUID, record: HostsRecord) {
        guard let index = draftIndex[id], draft.indices.contains(index) else { return }
        draft[index].kind = .record(record)
        commitDraft()
        scheduleSelectedWrite()
    }

    func addEntry() {
        let line = HostsLine(id: UUID(), kind: .record(HostsRecord(isEnabled: true, address: "", names: "", comment: "")))
        draft.append(line)
        draftIndex[line.id] = draft.count - 1
        commitDraft()
        scheduleSelectedWrite()
    }

    func deleteEntry(id: UUID) {
        guard draftIndex[id] != nil else { return }
        draft.removeAll { $0.id == id }
        reindexDraft()
        commitDraft()
        scheduleSelectedWrite()
    }

    func moveUp(_ id: UUID) {
        guard let index = schemes.firstIndex(where: { $0.id == id }), index > 0 else { return }
        schemes.swapAt(index, index - 1)
        failure = nil
        persist()
        scheduleWriteWhenEnabled()
    }

    func moveDown(_ id: UUID) {
        guard let index = schemes.firstIndex(where: { $0.id == id }), index < schemes.count - 1 else { return }
        schemes.swapAt(index, index + 1)
        failure = nil
        persist()
        scheduleWriteWhenEnabled()
    }

    func move(from source: IndexSet, to destination: Int) {
        schemes.move(fromOffsets: source, toOffset: destination)
        failure = nil
        persist()
        scheduleWriteWhenEnabled()
    }

    func canMoveUp(_ id: UUID) -> Bool {
        schemes.firstIndex(where: { $0.id == id }).map { $0 > 0 } ?? false
    }

    func canMoveDown(_ id: UUID) -> Bool {
        schemes.firstIndex(where: { $0.id == id }).map { $0 < schemes.count - 1 } ?? false
    }

    func askDelete(_ id: UUID) {
        dialog = .delete(id)
    }

    func delete(_ id: UUID) {
        guard let index = schemes.firstIndex(where: { $0.id == id }) else { return }
        let removedWasEnabled = schemes[index].isEnabled
        schemes.remove(at: index)
        entryCounts[id] = nil
        forgetParsedDraft(id)
        if case .scheme(let selected) = selection, selected == id {
            if schemes.indices.contains(index) {
                selection = .scheme(schemes[index].id)
            } else if let last = schemes.last {
                selection = .scheme(last.id)
            } else {
                selection = .system
            }
            loadDraft()
        }
        dialog = nil
        failure = nil
        persist()
        if removedWasEnabled {
            scheduleWrite(generation: nextWriteGeneration(), immediate: true)
        }
    }

    private func scheduleSelectedWrite() {
        guard case .scheme(let id) = selection else { return }
        scheduleEnabledWrite(for: id)
    }

    private func scheduleEnabledWrite(for id: UUID) {
        guard schemes.first(where: { $0.id == id })?.isEnabled == true else { return }
        scheduleWrite(generation: nextWriteGeneration(), immediate: false)
    }

    private func scheduleWriteWhenEnabled() {
        guard schemes.contains(where: \.isEnabled) else { return }
        scheduleWrite(generation: nextWriteGeneration(), immediate: true)
    }

    private func nextWriteGeneration() -> Int {
        writeGeneration += 1
        return writeGeneration
    }

    func finishPendingWrite() async {
        await writeTask?.value
    }

    private func scheduleWrite(generation: Int, immediate: Bool) {
        writeTask?.cancel()
        writeTask = Task { [weak self] in
            if !immediate {
                try? await Task.sleep(nanoseconds: 600_000_000)
                guard !Task.isCancelled else { return }
            }
            await self?.performWrite(generation: generation)
        }
    }

    private func performWrite(generation: Int) async {
        guard generation == writeGeneration else { return }
        if isApplying {
            writeAgain = true
            return
        }
        guard !isReading, let region, let currentFile else { return }
        let shouldRevert = revertEnabled?.generation == generation
        if !formatSchemesForWrite() {
            if shouldRevert { restoreToggle() }
            return
        }
        let snapshot = schemes
        do {
            let next = try HostsDocument.compose(region: region, schemes: snapshot)
            guard next != currentFile else {
                failure = nil
                if revertEnabled?.generation == generation { revertEnabled = nil }
                return
            }
            guard !next.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                failure = .emptyResult
                if shouldRevert { restoreToggle() }
                return
            }
            isApplying = true
            let text = try await coordinator.apply(schemes: snapshot)
            isApplying = false
            if generation != writeGeneration || writeAgain {
                writeAgain = false
                await performWrite(generation: writeGeneration)
                return
            }
            self.currentFile = text
            replaceRegion(try? HostsDocument.split(text))
            failure = nil
            revertEnabled = nil
        } catch {
            isApplying = false
            if generation != writeGeneration || writeAgain {
                writeAgain = false
                await performWrite(generation: writeGeneration)
                return
            }
            present(error)
            if shouldRevert { restoreToggle() }
        }
    }

    private func restoreToggle() {
        guard let revertEnabled else { return }
        let reason = failure
        self.revertEnabled = nil
        update(revertEnabled.id) { $0.isEnabled = revertEnabled.wasEnabled }
        failure = reason
    }

    private func formatSchemesForWrite() -> Bool {
        var replacements: [(UUID, String)] = []
        for scheme in schemes {
            let lines = HostsDocument.tidyLines(scheme.content)
            guard lines != HostsDocument.logicalLines(scheme.content) else { continue }
            let content = lines.joined(separator: "\n")
            guard content.utf8.count <= HostsDocument.maxSchemeBytes else {
                failure = .tooLarge
                return false
            }
            replacements.append((scheme.id, content))
        }
        for (id, content) in replacements {
            update(id, resetFailure: false) { $0.content = content }
        }
        if !replacements.isEmpty, editorMode == .entries, case .scheme = selection {
            loadDraft()
        }
        return true
    }

    func showBackups() {
        backups = HostsBackupCatalog.entries(in: coordinator.backupDirectory)
        if selectedBackupName == nil || !backups.contains(where: { $0.name == selectedBackupName }) {
            selectedBackupName = backups.first?.name
        }
        failure = nil
        isChoosingBackup = true
    }

    func previewBackup(_ name: String) -> String {
        guard HostsBackupCatalog.isSafeName(name) else { return "" }
        let url = coordinator.backupDirectory.appendingPathComponent(name, isDirectory: false)
        guard url.deletingLastPathComponent().standardizedFileURL == coordinator.backupDirectory.standardizedFileURL else {
            return ""
        }
        guard (try? HostsPathCheck.requireRegularFile(url.path)) != nil else { return "" }
        guard let data = try? Data(contentsOf: url),
              data.count <= HostsDocument.maxFileBytes,
              let text = String(data: data, encoding: .utf8),
              !text.contains("\0") else { return "" }
        if text.count > 12_000 {
            return String(text.prefix(12_000))
        }
        return text
    }

    func restoreSelectedBackup() async {
        guard !isApplying, let name = selectedBackupName else { return }
        isApplying = true
        defer { isApplying = false }
        do {
            let text = try await coordinator.restore(fileName: name)
            currentFile = text
            replaceRegion(try? HostsDocument.split(text))
            failure = nil
            isChoosingBackup = false
            backups = HostsBackupCatalog.entries(in: coordinator.backupDirectory)
        } catch {
            present(error)
        }
    }

    private func limitedName(_ name: String) -> String {
        var name = name
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
        if name.count > HostsDocument.maxNameLength {
            name = String(name.prefix(HostsDocument.maxNameLength))
        }
        return name
    }

    private func uniqueName(_ base: String) -> String {
        var name = HostsLibraryStore.sanitizedName(base)
        if name.isEmpty { name = "Hosts" }
        var candidate = name
        var number = 2
        while schemes.contains(where: { $0.name == candidate }) {
            candidate = HostsLibraryStore.sanitizedName("\(name) \(number)")
            number += 1
            if number > HostsLibrary.maxSchemes { break }
        }
        return candidate
    }

    private func update(_ id: UUID, resetFailure: Bool = true, _ body: (inout HostScheme) -> Void) {
        guard allowsSave, let index = schemes.firstIndex(where: { $0.id == id }) else { return }
        if resetFailure {
            failure = nil
        }
        let previousContent = schemes[index].content
        body(&schemes[index])
        if schemes[index].content != previousContent {
            entryCounts[id] = HostsDocument.contentLineCount(schemes[index].content)
            forgetParsedDraft(id)
        }
        persist()
    }

    private func commitDraft() {
        guard case .scheme(let id) = selection else { return }
        let content = HostsDocument.render(draft)
        guard content.utf8.count <= HostsDocument.maxSchemeBytes else {
            failure = .tooLarge
            return
        }
        update(id) { $0.content = content }
        draftIsStale = false
        entryCounts[id] = entryCount(in: draft)
        rememberParsedDraft(id: id, content: content, lines: draft, index: draftIndex)
    }

    private func loadDraft() {
        showDraft(allowingAsync: false)
    }

    private func showDraft(allowingAsync: Bool) {
        draftGeneration += 1
        let generation = draftGeneration
        guard editorMode == .entries else {
            draftIsStale = true
            isLoadingDraft = false
            return
        }
        guard let scheme = selectedScheme else {
            publishDraft([])
            isLoadingDraft = false
            return
        }
        if let cached = parsedDrafts[scheme.id], cached.content == scheme.content {
            draft = cached.lines
            draftIndex = cached.index
            draftIsStale = false
            isLoadingDraft = false
            touchParsedDraft(scheme.id)
            return
        }
        let content = scheme.content
        let id = scheme.id
        if !allowingAsync || content.utf8.count < 16_384 {
            installDraft(id: id, content: content, lines: HostsDocument.lines(from: content), generation: generation)
            return
        }
        publishDraft([])
        draftIsStale = true
        isLoadingDraft = true
        Task { @MainActor in
            let lines = await Task.detached(priority: .userInitiated) {
                HostsDocument.lines(from: content)
            }.value
            self.installDraft(id: id, content: content, lines: lines, generation: generation)
        }
    }

    private func installDraft(id: UUID, content: String, lines: [HostsLine], generation: Int) {
        guard generation == draftGeneration else { return }
        guard selectedScheme?.id == id, selectedScheme?.content == content else {
            isLoadingDraft = false
            return
        }
        let indexed = index(of: lines)
        publishDraft(lines, index: indexed)
        rememberParsedDraft(id: id, content: content, lines: lines, index: indexed)
        entryCounts[id] = entryCount(in: lines)
        isLoadingDraft = false
    }

    private func publishDraft(_ lines: [HostsLine], index: [UUID: Int]? = nil) {
        draft = lines
        draftIndex = index ?? self.index(of: lines)
        draftIsStale = false
    }

    private func reindexDraft() {
        draftIndex = index(of: draft)
    }

    private func index(of lines: [HostsLine]) -> [UUID: Int] {
        Dictionary(uniqueKeysWithValues: lines.enumerated().map { ($1.id, $0) })
    }

    private func entryCount(in lines: [HostsLine]) -> Int {
        lines.reduce(into: 0) { count, line in
            if case .blank = line.kind { return }
            count += 1
        }
    }

    private func rememberParsedDraft(id: UUID, content: String, lines: [HostsLine], index: [UUID: Int]) {
        parsedDrafts[id] = ParsedDraft(content: content, lines: lines, index: index)
        touchParsedDraft(id)
        while parsedOrder.count > 12 {
            let removed = parsedOrder.removeFirst()
            if removed != id {
                parsedDrafts.removeValue(forKey: removed)
            }
        }
    }

    private func touchParsedDraft(_ id: UUID) {
        parsedOrder.removeAll { $0 == id }
        parsedOrder.append(id)
    }

    private func forgetParsedDraft(_ id: UUID) {
        parsedDrafts.removeValue(forKey: id)
        parsedOrder.removeAll { $0 == id }
    }

    private func replaceRegion(_ region: HostsRegion?) {
        self.region = region
        invalidateConflicts()
    }

    private func invalidateConflicts() {
        conflictGeneration &+= 1
    }

    private func persist() {
        invalidateConflicts()
        guard allowsSave else { return }
        do {
            try HostsLibraryStore.save(HostsLibrary(version: 1, schemes: schemes), to: directory)
        } catch {
            failure = .saveFailed
        }
    }

    private func readSystemFile() async throws -> String {
        let path = hostsPath
        let fileIO = coordinator.fileIO
        return try await Task.detached {
            try fileIO.read(path: path)
        }.value
    }

    private func present(_ error: any Error) {
        guard let error = error as? HostsFileError else {
            failure = .writeFailed
            return
        }
        switch error {
        case .brokenMarkers:
            failure = .brokenMarkers
        case .invalidLines(let schemeID, let lines):
            failure = .invalidLines(count: lines.count, example: lines.first ?? 1)
            selection = .scheme(schemeID)
            editorMode = .source
            loadDraft()
        case .tooLarge:
            failure = .tooLarge
        case .backupFailed:
            failure = .backupFailed
        case .notRegularFile:
            failure = .notRegularFile
        case .writeFailed:
            failure = .writeFailed
        case .verificationFailed:
            failure = .verificationFailed
        case .unreadable:
            failure = .unreadable
        case .markerInScheme:
            failure = .markerInScheme
        case .cancelled:
            failure = .cancelled
        case .unsupportedDestination:
            failure = .writeFailed
        case .emptyResult:
            failure = .emptyResult
        }
    }
}

enum HostsSelection: Hashable {
    case system
    case scheme(UUID)
}
