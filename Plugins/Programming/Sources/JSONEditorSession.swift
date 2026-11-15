import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class JSONEditorSession: ObservableObject {
    enum Validation {
        case empty, pending, valid(JSONDocument), invalid(JSONParseError)
    }

    @Published private(set) var validation: Validation = .empty
    @Published private(set) var structure = JSONEditorStructure.empty
    @Published private(set) var hasText = false
    @Published private(set) var isFormatting = false
    @Published var output: Output?

    struct Output: Identifiable {
        let id = UUID()
        let text: String
        let canReplaceSource: Bool
    }
    @Published var notice: Notice?

    enum Notice: Identifiable {
        case openFailed, inputTooLarge, conversionFailed, ambiguousPath, replaceDraft(String)
        var id: Int {
            switch self {
            case .openFailed: 0
            case .inputTooLarge: 1
            case .conversionFailed: 2
            case .ambiguousPath: 3
            case .replaceDraft: 4
            }
        }
    }

    private(set) var text = ""
    var replaceEditorText: ((String) -> Void)?
    var focusEditor: (() -> Void)?
    var setAllFolds: ((Bool) -> Void)?
    var selectInEditor: ((NSRange) -> Void)?
    var document: JSONDocument? {
        guard case let .valid(document) = validation else { return nil }
        return document
    }

    var sourceError: JSONParseError? {
        guard case let .invalid(error) = validation, error.reason != .inputTooLarge else { return nil }
        return error
    }

    private var revision = 0
    private var parsing: Task<Void, Never>?
    private var formatting: Task<Void, Never>?
    private var importing: Task<Void, Never>?
    private var pastedConversion: Task<Void, Never>?
    private var resolvingPath: Task<Void, Never>?

    func refreshLocale() {
        objectWillChange.send()
    }

    func edit(_ source: String) {
        revision += 1
        parsing?.cancel()
        formatting?.cancel()
        pastedConversion?.cancel()
        resolvingPath?.cancel()
        isFormatting = false
        text = source
        hasText = !source.isEmpty
        guard hasText else {
            structure = .empty
            validation = .empty
            return
        }

        validation = .pending
        let revision = revision
        parsing = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(180))
                let (result, structure) = try await Self.perform { () -> (Validation, JSONEditorStructure) in
                    do {
                        let document = try JSONParser.parse(source)
                        return (.valid(document), try .make(source: source, document: document))
                    } catch let error as JSONParseError {
                        let structure = error.reason == .inputTooLarge
                            ? JSONEditorStructure.empty : try .make(source: source, document: nil)
                        return (.invalid(error), structure)
                    }
                }
                guard !Task.isCancelled, let self, self.revision == revision else { return }
                self.structure = structure
                self.validation = result
            } catch is CancellationError {
                return
            } catch {
                assertionFailure("Unexpected JSON parser error")
            }
        }
    }

    func format(pretty: Bool) {
        runOperation(failure: .inputTooLarge) { try $0.rendered(pretty: pretty) } apply: {
            if !pretty { $0.copy($1) }
            $0.replaceEditorText?($1)
        }
    }

    func convert(to outputFormat: JSONConversions.Output) {
        runOperation(failure: .conversionFailed) { try outputFormat.render($0) } apply: { session, result in
            session.copy(result)
            let canReplaceSource = outputFormat == .escaped || outputFormat == .unescaped
            session.output = Output(text: result, canReplaceSource: canReplaceSource)
        }
    }

    private func runOperation(
        failure: Notice,
        work: @escaping @Sendable (JSONDocument) throws -> String,
        apply: @escaping (JSONEditorSession, String) -> Void
    ) {
        guard let document, !isFormatting else { return }
        isFormatting = true
        formatting = Task { [weak self] in
            defer {
                if !Task.isCancelled { self?.isFormatting = false }
            }
            do {
                let result = try await Self.perform { try work(document) }
                guard !Task.isCancelled, let self else { return }
                apply(self, result)
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled { self?.notice = failure }
            }
        }
    }

    func convertPastedSource(_ source: String) {
        pastedConversion?.cancel()
        let revision = revision
        pastedConversion = Task { [weak self] in
            do {
                let converted = try await Self.perform { try JSONConversions.importPasted(source) }
                guard !Task.isCancelled, let self, self.revision == revision, let converted else { return }
                self.replaceEditorText?(converted)
            } catch {
                // Leave pasted content editable when it cannot be converted.
            }
        }
    }

    func copy(_ value: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
    }

    func copyNode(_ node: JSONNode, in document: JSONDocument) {
        guard self.document?.root === document.root else { return }
        copy((document.source as NSString).substring(with: node.range))
    }

    func copyPath(_ node: JSONNode, in document: JSONDocument) {
        guard self.document?.root === document.root else { return }
        resolvingPath?.cancel()
        resolvingPath = Task { [weak self] in
            let path = try? await Self.perform { try document.path(to: node) }
            guard !Task.isCancelled, let self else { return }
            if let path {
                self.copy(path)
            } else {
                self.notice = .ambiguousPath
            }
        }
    }

    func openFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window) { [weak self] result in
                guard result == .OK, let url = panel.url else { return }
                self?.loadFile(url)
            }
        }
    }

    func loadFile(_ url: URL) {
        guard url.isFileURL, url.pathExtension.lowercased() == "json" else {
            notice = .openFailed
            return
        }
        importing?.cancel()
        importing = Task { [weak self] in
            do {
                let contents = try await Self.perform { try Self.readFile(url) }
                guard !Task.isCancelled, let self else { return }
                if self.hasText {
                    self.notice = .replaceDraft(contents)
                } else {
                    self.replaceEditorText?(contents)
                }
            } catch is JSONParseError {
                if !Task.isCancelled { self?.notice = .inputTooLarge }
            } catch {
                if !Task.isCancelled { self?.notice = .openFailed }
            }
        }
    }

    func closeWindow() {
        importing?.cancel()
        formatting?.cancel()
        pastedConversion?.cancel()
        resolvingPath?.cancel()
        isFormatting = false
        notice = nil
        output = nil
        setAllFolds = nil
        replaceEditorText = nil
        focusEditor = nil
        selectInEditor = nil
    }

    func reset() {
        closeWindow()
        edit("")
    }

    private nonisolated static func readFile(_ url: URL) throws -> String {
        let hasAccess = url.startAccessingSecurityScopedResource()
        defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
        guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw CocoaError(.fileReadUnknown)
        }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var data = Data()
        while let chunk = try file.read(upToCount: 64 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            guard data.count + chunk.count <= JSONParser.maximumBytes else {
                throw JSONParseError(reason: .inputTooLarge, offset: 0, line: 1, column: 1)
            }
            data.append(chunk)
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw CocoaError(.fileReadInapplicableStringEncoding)
        }
        return text
    }

    private nonisolated static func perform<Value: Sendable>(
        _ work: @escaping @Sendable () throws -> Value
    ) async throws -> Value {
        let task = Task.detached(priority: .userInitiated, operation: work)
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }
}
