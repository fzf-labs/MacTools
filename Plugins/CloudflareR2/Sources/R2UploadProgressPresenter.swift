import AppKit
import Combine
import MacToolsPluginKit

enum R2UploadNameGenerator {
    private static let compoundArchiveExtensions = [
        ".tar.bz2", ".tar.gz", ".tar.lz", ".tar.lzma", ".tar.xz", ".tar.zst",
    ]

    static func randomFileName(
        preservingExtensionOf originalFileName: String,
        uuid: UUID = UUID()
    ) -> String {
        let stem = uuid.uuidString.lowercased()
        let lowercasedName = originalFileName.lowercased()
        if let compoundExtension = compoundArchiveExtensions.first(where: {
            lowercasedName.hasSuffix($0)
        }) {
            let suffix = originalFileName.suffix(compoundExtension.count)
            return "\(stem)\(suffix)"
        }
        let pathExtension = (originalFileName as NSString).pathExtension
        return pathExtension.isEmpty ? stem : "\(stem).\(pathExtension)"
    }
}

enum R2UploadConflictResolution: Equatable {
    case rename
    case overwrite
    case cancelled
}

@MainActor
protocol R2UploadProgressPresenting: AnyObject {
    func requestObjectName(
        fileName: String, targetTitle: String, onCancel: @escaping @MainActor () -> Void
    ) async -> String?
    func requestConflictResolution(fileName: String) async -> R2UploadConflictResolution
    func beginProgress(fileName: String, onCancel: @escaping @MainActor () -> Void)
    func update(progress: Double)
    func dismiss()
}

@MainActor
final class R2UploadProgressPresenter: NSObject, NSWindowDelegate, R2UploadProgressPresenting {
    private let localization: PluginLocalization
    private var panel: NSPanel?
    private var nameField: NSTextField?
    private var validationLabel: NSTextField?
    private var progressIndicator: NSProgressIndicator?
    private var percentageLabel: NSTextField?
    private var cancelButton: NSButton?
    private var namingContinuation: CheckedContinuation<String?, Never>?
    private var conflictContinuation: CheckedContinuation<R2UploadConflictResolution, Never>?
    private var cancellationHandler: (@MainActor () -> Void)?
    private var originalFileName = ""
    private var currentProgress = 0.0
    private var localeSubscription: AnyCancellable?
    private var refreshContentLocalization: (@MainActor () -> Void)?

    init(localization: PluginLocalization = PluginLocalization(bundle: .main)) {
        self.localization = localization
        super.init()
        localeSubscription = PluginRuntimeLocalization.source.$revision.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { [weak self] in self?.refreshPanelLocalization() }
        }
    }

    func requestObjectName(
        fileName: String, targetTitle: String, onCancel: @escaping @MainActor () -> Void
    ) async -> String? {
        cancellationHandler = onCancel
        resolvePendingNaming(returning: nil)
        resolvePendingConflict(returning: .cancelled)
        originalFileName = fileName
        let panel = panel ?? makePanel()
        panel.subtitle = targetTitle
        panel.setContentSize(NSSize(width: 460, height: 150))
        let (content, defaultButton) = makeNamingContentView(fileName: fileName)
        install(content, in: panel, defaultButton: defaultButton)
        self.panel = panel
        show(panel)
        panel.makeFirstResponder(nameField)
        selectFileNameStem()

        return await withCheckedContinuation { continuation in
            namingContinuation = continuation
        }
    }

    func requestConflictResolution(fileName: String) async -> R2UploadConflictResolution {
        resolvePendingNaming(returning: nil)
        resolvePendingConflict(returning: .cancelled)
        let panel = panel ?? makePanel()
        panel.setContentSize(NSSize(width: 460, height: 124))
        let (content, defaultButton) = makeConflictContentView(fileName: fileName)
        install(content, in: panel, defaultButton: defaultButton)
        self.panel = panel
        if !panel.isVisible {
            show(panel)
        }
        return await withCheckedContinuation { continuation in
            conflictContinuation = continuation
        }
    }

    func beginProgress(
        fileName: String,
        onCancel: @escaping @MainActor () -> Void
    ) {
        cancellationHandler = onCancel
        let panel = panel ?? makePanel()
        showProgress(in: panel, fileName: fileName, checking: false)
        self.panel = panel
        if !panel.isVisible {
            show(panel)
        }
    }

    private func showProgress(in panel: NSPanel, fileName: String, checking: Bool) {
        panel.setContentSize(NSSize(width: 460, height: checking ? 96 : 130))
        install(makeProgressContentView(fileName: fileName, checking: checking), in: panel)
        if checking { progressIndicator?.startAnimation(nil) }
        if let cancelButton { panel.makeFirstResponder(cancelButton) }
    }

    private func install(_ content: NSView, in panel: NSPanel, defaultButton: NSButton? = nil) {
        panel.defaultButtonCell = nil
        panel.contentView = content
        panel.recalculateKeyViewLoop()
        panel.defaultButtonCell = defaultButton?.cell as? NSButtonCell
    }

    func update(progress: Double) {
        let clamped = min(1, max(0, progress))
        currentProgress = clamped
        progressIndicator?.doubleValue = clamped * 100
        refreshPercentage()
    }

    func dismiss() {
        resolvePendingNaming(returning: nil)
        resolvePendingConflict(returning: .cancelled)
        panel?.orderOut(nil)
        panel?.close()
        panel = nil
        nameField = nil
        validationLabel = nil
        progressIndicator = nil
        percentageLabel = nil
        cancelButton = nil
        cancellationHandler = nil
        originalFileName = ""
        currentProgress = 0
        refreshContentLocalization = nil
    }

    private func refreshPanelLocalization() {
        panel?.title = localization.string("metadata.title", defaultValue: "对象存储上传")
        refreshContentLocalization?()
    }

    private func refreshPercentage() {
        percentageLabel?.stringValue = (floor(currentProgress * 100) / 100).formatted(
            .percent.precision(.fractionLength(0)).locale(PluginRuntimeLocalization.locale)
        )
    }

    private func resolvePendingNaming(returning value: String?) {
        guard let namingContinuation else { return }
        self.namingContinuation = nil
        namingContinuation.resume(returning: value)
    }

    private func resolvePendingConflict(returning value: R2UploadConflictResolution) {
        guard let conflictContinuation else { return }
        self.conflictContinuation = nil
        conflictContinuation.resume(returning: value)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 150),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        panel.title = localization.string(
            "metadata.title",
            defaultValue: "对象存储上传"
        )
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.autorecalculatesKeyViewLoop = true
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        return panel
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if namingContinuation != nil {
            cancelNaming()
        } else if conflictContinuation != nil {
            cancelConflict()
        } else {
            cancelUpload()
        }
        return false
    }

    private func place(_ panel: NSPanel) {
        guard let screen = PluginWindowPlacement.screenUnderPointer() else {
            panel.center()
            return
        }
        panel.setFrame(
            PluginWindowPlacement.frame(size: panel.frame.size, anchor: .center, on: screen),
            display: false
        )
    }

    private func show(_ panel: NSPanel) {
        if !panel.isVisible {
            place(panel)
        }
        PluginPresentationSafety.prepareForWindowOrdering()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    private func makeNamingContentView(fileName: String) -> (NSView, NSButton) {
        let contentView = NSView()

        let promptLabel = NSTextField(labelWithString: localization.string(
            "upload.naming.fileName",
            defaultValue: "文件名"
        ))
        promptLabel.translatesAutoresizingMaskIntoConstraints = false
        promptLabel.font = PluginTypography.control.nsFont
        promptLabel.textColor = .secondaryLabelColor

        let nameField = NSTextField(string: fileName)
        nameField.setAccessibilityLabel(promptLabel.stringValue)
        nameField.translatesAutoresizingMaskIntoConstraints = false
        nameField.font = PluginTypography.body.nsFont
        nameField.lineBreakMode = .byTruncatingMiddle
        nameField.placeholderString = localization.string(
            "upload.naming.placeholder",
            defaultValue: "输入上传后的文件名"
        )
        nameField.target = self
        nameField.action = #selector(confirmUpload)

        let randomButton = NSButton(
            image: NSImage(
                systemSymbolName: "dice",
                accessibilityDescription: localization.string(
                    "upload.naming.random.accessibility",
                    defaultValue: "生成随机文件名"
                )
            ) ?? NSImage(),
            target: self,
            action: #selector(generateRandomName)
        )
        randomButton.translatesAutoresizingMaskIntoConstraints = false
        randomButton.bezelStyle = .rounded
        randomButton.imagePosition = .imageOnly
        randomButton.setAccessibilityLabel(localization.string(
            "upload.naming.random.accessibility", defaultValue: "生成随机文件名"
        ))
        randomButton.toolTip = localization.string(
            "upload.naming.random.help",
            defaultValue: "生成随机 UUID 文件名（保留扩展名）"
        )

        let validationLabel = NSTextField(labelWithString: "")
        validationLabel.translatesAutoresizingMaskIntoConstraints = false
        validationLabel.font = PluginTypography.detail.nsFont
        validationLabel.textColor = .systemRed

        let cancelButton = NSButton(
            title: localization.string("common.cancel", defaultValue: "取消"),
            target: self,
            action: #selector(cancelNaming)
        )
        cancelButton.translatesAutoresizingMaskIntoConstraints = false
        cancelButton.bezelStyle = .rounded
        cancelButton.keyEquivalent = "\u{1b}"

        let uploadButton = NSButton(
            title: localization.string(
                "upload.naming.start",
                defaultValue: "开始上传"
            ),
            target: self,
            action: #selector(confirmUpload)
        )
        uploadButton.translatesAutoresizingMaskIntoConstraints = false
        uploadButton.bezelStyle = .rounded
        uploadButton.keyEquivalent = "\r"

        [promptLabel, nameField, randomButton, validationLabel, cancelButton, uploadButton]
            .forEach(contentView.addSubview)
        NSLayoutConstraint.activate([
            promptLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 18),
            promptLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),

            nameField.topAnchor.constraint(equalTo: promptLabel.bottomAnchor, constant: 7),
            nameField.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            nameField.trailingAnchor.constraint(equalTo: randomButton.leadingAnchor, constant: -8),
            nameField.heightAnchor.constraint(equalToConstant: 26),

            randomButton.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            randomButton.centerYAnchor.constraint(equalTo: nameField.centerYAnchor),
            randomButton.widthAnchor.constraint(equalToConstant: 32),

            validationLabel.topAnchor.constraint(equalTo: nameField.bottomAnchor, constant: 4),
            validationLabel.leadingAnchor.constraint(equalTo: nameField.leadingAnchor),
            validationLabel.trailingAnchor.constraint(equalTo: randomButton.trailingAnchor),
            validationLabel.bottomAnchor.constraint(lessThanOrEqualTo: uploadButton.topAnchor, constant: -6),

            uploadButton.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            uploadButton.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -14),
            cancelButton.trailingAnchor.constraint(equalTo: uploadButton.leadingAnchor, constant: -8),
            cancelButton.centerYAnchor.constraint(equalTo: uploadButton.centerYAnchor),
        ])

        self.nameField = nameField
        self.validationLabel = validationLabel
        refreshContentLocalization = { [weak self] in
            guard let self else { return }
            promptLabel.stringValue = localization.string("upload.naming.fileName", defaultValue: "文件名")
            nameField.setAccessibilityLabel(promptLabel.stringValue)
            nameField.placeholderString = localization.string("upload.naming.placeholder", defaultValue: "输入上传后的文件名")
            let randomLabel = localization.string("upload.naming.random.accessibility", defaultValue: "生成随机文件名")
            randomButton.image = NSImage(systemSymbolName: "dice", accessibilityDescription: randomLabel)
            randomButton.setAccessibilityLabel(randomLabel)
            randomButton.toolTip = localization.string("upload.naming.random.help", defaultValue: "生成随机 UUID 文件名（保留扩展名）")
            cancelButton.title = localization.string("common.cancel", defaultValue: "取消")
            uploadButton.title = localization.string("upload.naming.start", defaultValue: "开始上传")
            if !validationLabel.stringValue.isEmpty {
                validationLabel.stringValue = localization.string("upload.naming.validation", defaultValue: "请输入不包含 / 的有效文件名。")
            }
        }
        return (contentView, uploadButton)
    }

    private func makeProgressContentView(fileName: String, checking: Bool) -> NSView {
        let contentView = NSView()

        let fileLabel = NSTextField(labelWithString: checking ? checkingMessage(fileName: fileName) : fileName)
        fileLabel.toolTip = fileName
        fileLabel.translatesAutoresizingMaskIntoConstraints = false
        fileLabel.font = PluginTypography.body.nsFont
        fileLabel.lineBreakMode = .byTruncatingMiddle
        fileLabel.maximumNumberOfLines = 1

        let progressIndicator = NSProgressIndicator()
        progressIndicator.translatesAutoresizingMaskIntoConstraints = false
        progressIndicator.style = checking ? .spinning : .bar
        progressIndicator.isIndeterminate = checking
        progressIndicator.controlSize = .small
        progressIndicator.minValue = 0
        progressIndicator.maxValue = 100

        let percentageLabel = NSTextField(labelWithString: "0%")
        percentageLabel.translatesAutoresizingMaskIntoConstraints = false
        percentageLabel.font = PluginTypography.value.nsFont
        percentageLabel.alignment = .right

        let cancelButton = NSButton(
            title: localization.string(
                "common.cancelUpload",
                defaultValue: "取消上传"
            ),
            target: self,
            action: #selector(cancelUpload)
        )
        cancelButton.translatesAutoresizingMaskIntoConstraints = false
        cancelButton.bezelStyle = .rounded
        cancelButton.keyEquivalent = "\u{1b}"

        [fileLabel, progressIndicator, cancelButton].forEach(contentView.addSubview)
        NSLayoutConstraint.activate([
            fileLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: checking ? 44 : 20),
            fileLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            fileLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 18),
            cancelButton.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -14),
            cancelButton.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
        ])
        if checking {
            NSLayoutConstraint.activate([
                progressIndicator.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
                progressIndicator.centerYAnchor.constraint(equalTo: fileLabel.centerYAnchor),
            ])
        } else {
            contentView.addSubview(percentageLabel)
            NSLayoutConstraint.activate([
                progressIndicator.leadingAnchor.constraint(equalTo: fileLabel.leadingAnchor),
                progressIndicator.trailingAnchor.constraint(equalTo: percentageLabel.leadingAnchor, constant: -10),
                progressIndicator.centerYAnchor.constraint(equalTo: percentageLabel.centerYAnchor),
                percentageLabel.trailingAnchor.constraint(equalTo: fileLabel.trailingAnchor),
                percentageLabel.topAnchor.constraint(equalTo: fileLabel.bottomAnchor, constant: 12),
                percentageLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 42),
            ])
        }

        self.progressIndicator = progressIndicator
        self.percentageLabel = checking ? nil : percentageLabel
        self.cancelButton = cancelButton
        currentProgress = 0
        refreshPercentage()
        refreshContentLocalization = { [weak self] in
            guard let self else { return }
            cancelButton.title = localization.string("common.cancelUpload", defaultValue: "取消上传")
            if checking { fileLabel.stringValue = checkingMessage(fileName: fileName) }
            refreshPercentage()
        }
        return contentView
    }

    private func checkingMessage(fileName: String) -> String {
        localization.format("status.preparing", defaultValue: "准备上传 %@…", fileName)
    }

    private func makeConflictContentView(fileName: String) -> (NSView, NSButton) {
        let contentView = NSView()

        let titleLabel = NSTextField(labelWithString: localization.format(
            "upload.conflict.title",
            defaultValue: "“%@” 已存在",
            fileName
        ))
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = PluginTypography.sectionTitle.nsFont
        titleLabel.lineBreakMode = .byTruncatingMiddle
        titleLabel.maximumNumberOfLines = 1
        titleLabel.toolTip = fileName

        let detailLabel = NSTextField(labelWithString: localization.string(
            "upload.conflict.detail",
            defaultValue: "覆盖上传会替换现有对象。"
        ))
        detailLabel.translatesAutoresizingMaskIntoConstraints = false
        detailLabel.font = PluginTypography.detail.nsFont
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.maximumNumberOfLines = 2
        detailLabel.lineBreakMode = .byWordWrapping

        let renameButton = NSButton(
            title: localization.string(
                "upload.conflict.rename",
                defaultValue: "重新命名"
            ),
            target: self,
            action: #selector(resolveConflictByRenaming)
        )
        renameButton.translatesAutoresizingMaskIntoConstraints = false
        renameButton.bezelStyle = .rounded
        renameButton.keyEquivalent = "\r"

        let cancelButton = NSButton(
            title: localization.string("common.cancel", defaultValue: "取消"),
            target: self,
            action: #selector(cancelConflict)
        )
        cancelButton.translatesAutoresizingMaskIntoConstraints = false
        cancelButton.bezelStyle = .rounded
        cancelButton.keyEquivalent = "\u{1b}"

        let overwriteButton = NSButton(
            title: localization.string(
                "upload.conflict.overwrite",
                defaultValue: "覆盖上传"
            ),
            target: self,
            action: #selector(resolveConflictByOverwriting)
        )
        overwriteButton.translatesAutoresizingMaskIntoConstraints = false
        overwriteButton.bezelStyle = .rounded

        [titleLabel, detailLabel, cancelButton, renameButton, overwriteButton]
            .forEach(contentView.addSubview)
        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            titleLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 16),
            titleLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),

            detailLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            detailLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 3),
            detailLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),
            detailLabel.bottomAnchor.constraint(lessThanOrEqualTo: renameButton.topAnchor, constant: -6),

            overwriteButton.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            overwriteButton.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12),
            renameButton.trailingAnchor.constraint(equalTo: overwriteButton.leadingAnchor, constant: -8),
            renameButton.centerYAnchor.constraint(equalTo: overwriteButton.centerYAnchor),
            cancelButton.trailingAnchor.constraint(equalTo: renameButton.leadingAnchor, constant: -8),
            cancelButton.centerYAnchor.constraint(equalTo: overwriteButton.centerYAnchor),
        ])
        refreshContentLocalization = { [weak self] in
            guard let self else { return }
            titleLabel.stringValue = localization.format("upload.conflict.title", defaultValue: "“%@” 已存在", fileName)
            detailLabel.stringValue = localization.string("upload.conflict.detail", defaultValue: "覆盖上传会替换现有对象。")
            renameButton.title = localization.string("upload.conflict.rename", defaultValue: "重新命名")
            cancelButton.title = localization.string("common.cancel", defaultValue: "取消")
            overwriteButton.title = localization.string("upload.conflict.overwrite", defaultValue: "覆盖上传")
        }
        return (contentView, renameButton)
    }

    @objc private func generateRandomName() {
        nameField?.stringValue = R2UploadNameGenerator.randomFileName(
            preservingExtensionOf: originalFileName
        )
        validationLabel?.stringValue = ""
        panel?.makeFirstResponder(nameField)
        selectFileNameStem()
    }

    private func selectFileNameStem() {
        guard let nameField,
              let editor = nameField.currentEditor()
        else { return }
        let fileName = nameField.stringValue as NSString
        let extensionLength = fileName.pathExtension.isEmpty
            ? 0
            : fileName.pathExtension.utf16.count + 1
        editor.selectedRange = NSRange(
            location: 0,
            length: max(0, fileName.length - extensionLength)
        )
    }

    @objc private func confirmUpload() {
        let value = nameField?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard R2ObjectNameValidator.isValid(value) else {
            validationLabel?.stringValue = localization.string(
                "upload.naming.validation",
                defaultValue: "请输入不包含 / 的有效文件名。"
            )
            NSSound.beep()
            return
        }
        guard let namingContinuation else { return }
        self.namingContinuation = nil
        if let panel { showProgress(in: panel, fileName: value, checking: true) }
        namingContinuation.resume(returning: value)
    }

    @objc private func cancelNaming() {
        guard let namingContinuation else { return }
        self.namingContinuation = nil
        namingContinuation.resume(returning: nil)
        dismiss()
    }

    @objc private func cancelUpload() {
        cancelButton?.isEnabled = false
        cancellationHandler?()
    }

    @objc private func resolveConflictByRenaming() {
        resolvePendingConflict(returning: .rename)
    }

    @objc private func cancelConflict() {
        resolvePendingConflict(returning: .cancelled)
    }

    @objc private func resolveConflictByOverwriting() {
        resolvePendingConflict(returning: .overwrite)
    }
}
