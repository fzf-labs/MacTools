import AppKit
import MacToolsPluginKit

/// Inline recording preparation controls for every capture target.
@MainActor
final class RecordingControlsView: NSView, NSMenuDelegate {
    enum TargetKind: Int { case region, display, window, application }
    var onStart: (() -> Void)?
    var onCancel: (() -> Void)?
    var onTargetChange: ((TargetKind) -> Void)?
    var onChooseFolder: (() -> Void)?
    var onLayoutChange: (() -> Void)?
    let applications: RecordingApplicationPicker
    private let environment: RecordingEnvironment
    let targetPicker = NSPopUpButton()
    let startButton = NSButton()
    private let more = NSPopUpButton(frame: .zero, pullsDown: true)
    private let cancelButton = NSButton()
    private let sourceRow = NSStackView()
    private let actionRow = NSStackView()
    private let buttonRows = NSStackView()
    private var body: NSView!
    private let message = NSTextField(wrappingLabelWithString: "")
    private var canStart = false
    var targetKind: TargetKind { TargetKind(rawValue: targetPicker.indexOfSelectedItem) ?? .region }

    init(environment: RecordingEnvironment,
         discoverApplications: @escaping @MainActor () async throws -> RecordingApplicationCatalog = { try await .current() }) {
        self.environment = environment
        applications = RecordingApplicationPicker(environment: environment, discover: discoverApplications)
        super.init(frame: .zero)
        targetPicker.addItems(withTitles: [environment.string("record.target.region", "区域"),
                                          environment.string("record.target.display", "显示器"),
                                          environment.string("record.target.window", "窗口"),
                                          environment.string("record.target.application", "应用")])
        targetPicker.target = self
        targetPicker.action = #selector(changeTarget)
        targetPicker.setAccessibilityLabel(environment.string("record.target.title", "录制目标"))
        targetPicker.setAccessibilityIdentifier("screen-recording.record.target")
        more.menu?.delegate = self
        startButton.title = environment.string("overlay.record.start", "开始录制")
        startButton.image = NSImage(systemSymbolName: "record.circle", accessibilityDescription: nil)
        startButton.imagePosition = .imageLeading
        startButton.contentTintColor = .systemRed
        startButton.keyEquivalent = "\r"
        startButton.target = self
        startButton.action = #selector(start)
        startButton.setAccessibilityLabel(startButton.title)
        startButton.setAccessibilityIdentifier("screen-recording.record.start")
        cancelButton.title = environment.string("overlay.action.cancel", "取消")
        cancelButton.target = self
        cancelButton.action = #selector(cancel)
        cancelButton.keyEquivalent = "\u{1b}"
        for button in [targetPicker, more, startButton, cancelButton] {
            CaptureActionBar.configure(button, isPrimary: button === startButton)
        }
        sourceRow.addArrangedSubview(targetPicker)
        for view in [startButton, more, cancelButton] { actionRow.addArrangedSubview(view) }
        for view in [sourceRow, actionRow] { buttonRows.addArrangedSubview(view) }
        for row in [sourceRow, actionRow, buttonRows] {
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 8
        }
        body = CaptureActionBar.content([buttonRows])
        message.font = PluginTypography.detail.nsFont
        message.textColor = .secondaryLabelColor
        message.isHidden = true
        message.widthAnchor.constraint(lessThanOrEqualToConstant: 620).isActive = true
        applications.isHidden = true
        applications.onChange = { [weak self] in
            guard let self else { return }
            refresh()
            onLayoutChange?()
        }
        let stack = NSStackView(views: [applications, body, message])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 4
        addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo: leadingAnchor),
                                     stack.trailingAnchor.constraint(equalTo: trailingAnchor),
                                     stack.topAnchor.constraint(equalTo: topAnchor),
                                     stack.bottomAnchor.constraint(equalTo: bottomAnchor)])
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func selectTarget(_ kind: TargetKind, canStart: Bool) {
        targetPicker.selectItem(at: kind.rawValue)
        applications.isHidden = kind != .application
        if kind != .application { applications.stop() }
        self.canStart = canStart
        refresh()
    }

    /// Wrap groups before allowing any ordinary control to leave the display.
    func constrain(to available: NSSize) {
        let width = max(260, available.width)
        for row in [sourceRow, actionRow, buttonRows] { row.orientation = .horizontal; row.alignment = .centerY }
        if body.fittingSize.width > width {
            buttonRows.orientation = .vertical
            buttonRows.alignment = .centerX
            if actionRow.fittingSize.width > width - 20 {
                actionRow.orientation = .vertical
                actionRow.alignment = .centerX
            }
            if sourceRow.fittingSize.width > width - 20 {
                sourceRow.orientation = .vertical
                sourceRow.alignment = .centerX
            }
        }
        message.preferredMaxLayoutWidth = min(620, width - 20)
        applications.constrain(to: NSSize(width: min(width, max(600, body.fittingSize.width)), height: max(100, available.height - body.fittingSize.height - 40)))
    }

    func moveKeyboardFocus(backwards: Bool) {
        guard let window else { return }
        if let view = window.firstResponder as? NSView, view.isDescendant(of: self) {
            if backwards { window.selectPreviousKeyView(nil) } else { window.selectNextKeyView(nil) }
        } else {
            window.makeFirstResponder(backwards ? cancelButton : (targetKind == .application ? applications.displayPicker : targetPicker))
        }
    }

    private func configureKeyLoop() {
        var views: [NSView] = [targetPicker, startButton, more, cancelButton]
        if targetKind == .application {
            views = [applications.displayPicker, applications.refreshButton, applications.collectionView] + views
        }
        for index in views.indices { views[index].nextKeyView = views[(index + 1) % views.count] }
    }

    func setError(_ text: String?) {
        guard message.stringValue != (text ?? "") || message.isHidden != (text == nil) else { return }
        message.stringValue = text ?? ""
        message.isHidden = text == nil
        onLayoutChange?()
    }

    func activate() {}

    func deactivate() {
        applications.stop()
    }

    func showApplications(displayID: CGDirectDisplayID) {
        selectTarget(.application, canStart: false)
        applications.activate(displayID: displayID)
    }

    func refresh() {
        startButton.isEnabled = targetKind == .application ? applications.selectedTarget != nil : canStart
        if startButton.isEnabled { startButton.toolTip = nil }
        else if targetKind == .application {
            startButton.toolTip = applications.isLoading ? environment.string("capture.preparing", "正在准备…")
                : environment.string("record.application.choose", "选择要录制的应用")
        } else {
            startButton.toolTip = environment.string("record.target.choose", "先选择录制区域或窗口")
        }
        rebuildMoreMenu()
        configureKeyLoop()
    }

    func menuWillOpen(_ menu: NSMenu) {
        rebuildMoreMenu()
    }

    private func rebuildMoreMenu() {
        more.removeAllItems()
        more.addItem(withTitle: environment.string("record.more", "更多"))
        more.menu?.autoenablesItems = false
        let zoom = NSMenuItem(title: environment.string("overlay.record.autoZoom", "自动缩放"), action: #selector(toggleZoom), keyEquivalent: "")
        zoom.target = self
        let supportsZoom = targetKind == .region || targetKind == .display
        zoom.state = supportsZoom && environment.recordingAutoZoom ? .on : .off
        zoom.isEnabled = supportsZoom
        zoom.toolTip = environment.string("settings.autoZoom.description", "仅区域和显示器录制可用。点击或滚动时放大该位置，随后恢复全景。")
        if !supportsZoom { zoom.toolTip = environment.string("record.autoZoom.unsupported", "仅区域和显示器录制支持自动缩放") }
        more.menu?.addItem(zoom)
        let folder = NSMenuItem(title: environment.string("settings.folder.choose", "选择文件夹…"), action: #selector(chooseFolder), keyEquivalent: "")
        folder.target = self
        folder.toolTip = environment.saveFolder.path
        more.menu?.addItem(folder)
    }

    @objc private func changeTarget() { onTargetChange?(targetKind) }
    @objc private func toggleZoom() { environment.recordingAutoZoom.toggle() }
    @objc private func chooseFolder() { onChooseFolder?() }
    @objc private func start() { guard startButton.isEnabled else { return }; setError(nil); onStart?() }
    @objc private func cancel() { onCancel?() }
}
