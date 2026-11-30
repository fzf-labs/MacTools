import AppKit
import MacToolsPluginKit
import ScreenCaptureKit

enum RecordingPickerKind: Sendable {
    case display
    case window
    case application
}

struct RecordingPickerChoice: Sendable {
    let title: String
    let subtitle: String
    let bundleID: String
    let symbol: String
    let target: RecordingTarget
}

private struct PickerDisplay: Equatable {
    let display: CaptureDisplay
    let name: String
}

/// Shared chooser for a display, a window, or an application. Region selection stays on the frozen desktop.
@MainActor
final class RecordingTargetPickerPanel: NSPanel {
    var onStart: ((RecordingTarget) -> Void)?
    var onCancel: (() -> Void)?
    var onBack: (() -> Void)?
    private(set) var committed = false

    private let environment: RecordingEnvironment
    private let kind: RecordingPickerKind
    private let preferredDisplayID: CGDirectDisplayID
    private var activeDisplayID: CGDirectDisplayID
    private var displays: [PickerDisplay] = []
    private var choices: [RecordingPickerChoice] = []
    private var selectedIndex: Int?
    private var shareable: SCShareableContent?
    private var previewGeneration: UInt64 = 0
    private var loadTask: Task<Void, Never>?
    private var previewTask: Task<Void, Never>?

    private let displaySwitch = NSSegmentedControl()
    private let clarityPopup = NSPopUpButton()
    private let framePopup = NSPopUpButton()
    private let backgroundPopup = NSPopUpButton()
    private let cursorToggle = NSButton()
    private let board = PickerBoard()
    private let status = NSTextField(wrappingLabelWithString: "")
    private let progress = NSProgressIndicator()
    private let startButton = NSButton()
    private var switchHeight: NSLayoutConstraint!

    init(environment: RecordingEnvironment, kind: RecordingPickerKind, displayID: CGDirectDisplayID, screen: NSScreen?) {
        self.environment = environment
        self.kind = kind
        preferredDisplayID = displayID
        activeDisplayID = displayID
        super.init(contentRect: NSRect(x: 0, y: 0, width: 840, height: 600),
                   styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                   backing: .buffered, defer: false)
        minSize = frame.size
        switch kind {
        case .display:
            title = environment.string("record.display.choose", "选择要录制的显示器")
        case .window:
            title = environment.string("record.window.choose", "选择要录制的窗口")
        case .application:
            title = environment.string("record.application.choose", "选择要录制的应用")
        }
        titlebarAppearsTransparent = true
        titlebarSeparatorStyle = .none
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        // Above the launcher. A floating panel opens behind it and looks like the click did nothing.
        level = .statusBar

        let root = NSView()
        contentView = root
        let switchRow = NSView()
        displaySwitch.segmentStyle = .automatic
        displaySwitch.trackingMode = .selectOne
        displaySwitch.controlSize = .large
        displaySwitch.target = self
        displaySwitch.action = #selector(displaySwitchChanged)
        displaySwitch.setAccessibilityLabel(environment.string("record.display.title", "显示器"))
        switchRow.addSubview(displaySwitch)
        displaySwitch.translatesAutoresizingMaskIntoConstraints = false
        switchHeight = switchRow.heightAnchor.constraint(equalToConstant: kind == .display ? 0 : 36)
        NSLayoutConstraint.activate([
            switchHeight,
            displaySwitch.centerXAnchor.constraint(equalTo: switchRow.centerXAnchor),
            displaySwitch.centerYAnchor.constraint(equalTo: switchRow.centerYAnchor),
            displaySwitch.leadingAnchor.constraint(greaterThanOrEqualTo: switchRow.leadingAnchor),
            displaySwitch.trailingAnchor.constraint(lessThanOrEqualTo: switchRow.trailingAnchor),
        ])
        displaySwitch.isHidden = kind == .display
        switchRow.isHidden = kind == .display

        status.font = PluginTypography.detail.nsFont
        status.textColor = .secondaryLabelColor
        status.alignment = .center
        status.isHidden = true
        progress.style = .spinning
        progress.controlSize = .regular
        progress.startAnimation(nil)

        let scroll = NSScrollView()
        scroll.documentView = board
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        board.translatesAutoresizingMaskIntoConstraints = false
        board.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true
        board.onSelect = { [weak self] index in self?.select(index) }
        board.onOpen = { [weak self] index in
            self?.select(index)
            self?.startChosen()
        }

        let back = button(environment.string("record.window.back", "返回"), action: #selector(goBack))
        let cancel = button(environment.string("overlay.action.cancel", "取消"), action: #selector(cancelPicker))
        cancel.keyEquivalent = "\u{1b}"
        startButton.title = environment.string("overlay.record.start", "开始录制")
        startButton.bezelStyle = .rounded
        startButton.controlSize = .regular
        startButton.target = self
        startButton.action = #selector(startChosen)
        startButton.keyEquivalent = "\r"
        startButton.isEnabled = false
        let refresh = NSButton()
        refresh.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: nil)
        refresh.bezelStyle = .rounded
        refresh.controlSize = .regular
        refresh.target = self
        refresh.action = #selector(reload)
        refresh.toolTip = environment.string("record.window.refresh", "刷新")
        refresh.setAccessibilityLabel(refresh.toolTip)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let buttons = NSStackView(views: [back, refresh, spacer, cancel, startButton])
        buttons.orientation = .horizontal
        buttons.alignment = .centerY
        buttons.spacing = 8
        let options = makeOptionsRow()
        let separator = NSBox()
        separator.boxType = .separator

        let stack = NSStackView(views: [switchRow, scroll, status, separator, options, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.setCustomSpacing(8, after: separator)
        stack.detachesHiddenViews = true
        stack.edgeInsets = NSEdgeInsets(top: 4, left: 20, bottom: 16, right: 20)
        root.addSubview(stack)
        root.addSubview(progress)
        for view in [stack, scroll, buttons, options, separator, switchRow, status, progress] {
            view.translatesAutoresizingMaskIntoConstraints = false
        }
        scroll.setContentHuggingPriority(.defaultLow, for: .vertical)
        scroll.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            stack.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: stack.leadingAnchor, constant: 20),
            scroll.trailingAnchor.constraint(equalTo: stack.trailingAnchor, constant: -20),
            switchRow.leadingAnchor.constraint(equalTo: stack.leadingAnchor, constant: 20),
            switchRow.trailingAnchor.constraint(equalTo: stack.trailingAnchor, constant: -20),
            buttons.leadingAnchor.constraint(equalTo: stack.leadingAnchor, constant: 20),
            buttons.trailingAnchor.constraint(equalTo: stack.trailingAnchor, constant: -20),
            options.leadingAnchor.constraint(equalTo: stack.leadingAnchor, constant: 20),
            options.trailingAnchor.constraint(equalTo: stack.trailingAnchor, constant: -20),
            separator.leadingAnchor.constraint(equalTo: stack.leadingAnchor, constant: 20),
            separator.trailingAnchor.constraint(equalTo: stack.trailingAnchor, constant: -20),
            status.leadingAnchor.constraint(equalTo: stack.leadingAnchor, constant: 20),
            status.trailingAnchor.constraint(equalTo: stack.trailingAnchor, constant: -20),
            progress.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            progress.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
        ])
        if let screen {
            let visible = screen.visibleFrame
            let size = frame.size
            setFrameOrigin(NSPoint(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2))
        } else {
            center()
        }
        reload()
    }

    func showError(_ text: String) {
        status.stringValue = text
        status.isHidden = false
        orderFrontRegardless()
        makeKey()
    }

    func dismissQuietly() {
        committed = true
        stopLoading()
        orderOut(nil)
        close()
    }

    override func close() {
        let notify = !committed
        committed = true
        stopLoading()
        super.close()
        if notify { onCancel?() }
    }

    @objc private func reload() { beginLoad() }

    @objc private func displaySwitchChanged() {
        let index = displaySwitch.selectedSegment
        guard displays.indices.contains(index) else { return }
        activeDisplayID = displays[index].display.id
        beginLoad()
    }

    private func beginLoad() {
        stopLoading()
        let generation = previewGeneration
        selectedIndex = nil
        startButton.isEnabled = false
        status.isHidden = true
        progress.startAnimation(nil)
        progress.isHidden = false
        board.show([], style: boardStyle, selected: nil)
        loadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let loaded = try await Self.load(kind: kind, displayID: activeDisplayID)
                try Task.checkCancellation()
                guard generation == previewGeneration else { return }
                apply(loaded, generation: generation)
            } catch {
                guard !Task.isCancelled, generation == previewGeneration else { return }
                choices = []
                shareable = nil
                board.show([], style: boardStyle, selected: nil)
                progress.stopAnimation(nil)
                progress.isHidden = true
                status.stringValue = environment.captureErrorDescription(error)
                status.isHidden = false
            }
        }
    }

    private func apply(_ loaded: PickerLoad, generation: UInt64) {
        let previousDisplay = activeDisplayID
        syncDisplays(loaded.displays)
        guard kind == .display || activeDisplayID == previousDisplay else {
            beginLoad()
            return
        }
        choices = loaded.choices
        shareable = loaded.content
        let items = choices.map { choice in
            boardItem(choice, preview: previewImage(for: choice))
        }
        let preferred = preferredIndex(in: choices)
        board.show(items, style: boardStyle, selected: preferred)
        selectedIndex = preferred
        startButton.isEnabled = preferred != nil
        progress.stopAnimation(nil)
        progress.isHidden = true
        if choices.isEmpty {
            status.stringValue = emptyMessage
            status.isHidden = false
        }
        let content = loaded.content
        previewTask = Task { [weak self] in
            await self?.loadPreviews(content: content, generation: generation)
        }
    }

    private func loadPreviews(content: SCShareableContent?, generation: UInt64) async {
        let pickerWindowID = CGWindowID(exactly: windowNumber) ?? 0
        for index in choices.indices {
            if Task.isCancelled || generation != previewGeneration { return }
            let choice = choices[index]
            let image: NSImage?
            switch choice.target {
            case .display(let display):
                image = try? await Self.displayThumbnail(display, content: content, excludingWindowID: pickerWindowID)
            case .window(let id, _, _):
                image = try? await Self.windowThumbnail(windowID: id, content: content)
            case .application, .region:
                image = nil
            }
            if Task.isCancelled || generation != previewGeneration { return }
            guard let image else { continue }
            board.setImage(image, at: index)
        }
        if generation == previewGeneration { shareable = nil }
    }

    private func boardItem(_ choice: RecordingPickerChoice, preview: NSImage?) -> PickerBoard.Item {
        let badge: NSImage?
        if case .window = choice.target, !choice.bundleID.isEmpty {
            badge = Self.icon(bundleID: choice.bundleID, symbol: choice.symbol, side: 28)
        } else {
            badge = nil
        }
        return PickerBoard.Item(title: choice.title, subtitle: choice.subtitle, preview: preview, badge: badge, symbol: choice.symbol)
    }

    private func previewImage(for choice: RecordingPickerChoice) -> NSImage? {
        guard case .application = choice.target else { return nil }
        return Self.icon(bundleID: choice.bundleID, symbol: choice.symbol, side: 64)
    }

    private func select(_ index: Int) {
        guard choices.indices.contains(index) else { return }
        selectedIndex = index
        startButton.isEnabled = true
        board.select(index)
    }

    @objc private func startChosen() {
        guard let selectedIndex, choices.indices.contains(selectedIndex), !committed else { return }
        onStart?(choices[selectedIndex].target)
    }

    private var emptyMessage: String {
        switch kind {
        case .display: environment.string("record.display.empty", "没有可录制的显示器")
        case .window: environment.string("record.window.empty", "没有可录制的窗口")
        case .application: environment.string("record.application.empty", "暂无可录制的应用")
        }
    }

    private var boardStyle: PickerBoard.Style {
        switch kind {
        case .display: .display
        case .window: .window
        case .application: .application
        }
    }

    /// The display under the mode bar is the starting selection. Window and app lists stay unselected.
    private func preferredIndex(in found: [RecordingPickerChoice]) -> Int? {
        guard kind == .display else { return nil }
        return found.firstIndex { choice in
            guard case .display(let display) = choice.target else { return false }
            return display.id == preferredDisplayID
        }
    }

    private func syncDisplays(_ found: [PickerDisplay]) {
        let sameIDs = displays.map(\.display.id) == found.map(\.display.id)
        displays = found
        guard kind != .display else { return }
        if sameIDs, displaySwitch.segmentCount == found.count { return }
        displaySwitch.segmentCount = found.count
        let segmentWidth = found.isEmpty ? 0 : min(180, max(96, floor(760 / CGFloat(found.count))))
        for (index, item) in found.enumerated() {
            displaySwitch.setLabel(item.name, forSegment: index)
            displaySwitch.setWidth(segmentWidth, forSegment: index)
        }
        let selected = found.firstIndex { $0.display.id == activeDisplayID } ?? 0
        if found.indices.contains(selected) {
            displaySwitch.selectedSegment = selected
            activeDisplayID = found[selected].display.id
        }
    }

    @objc private func cancelPicker() {
        guard !committed else { return }
        onCancel?()
    }

    @objc private func goBack() {
        guard !committed else { return }
        committed = true
        stopLoading()
        onBack?()
    }

    private func stopLoading() {
        previewGeneration &+= 1
        loadTask?.cancel()
        previewTask?.cancel()
        loadTask = nil
        previewTask = nil
    }

    private func makeOptionsRow() -> NSStackView {
        configure(clarityPopup)
        addChoice(clarityPopup, title: environment.string("record.options.clarity.standard", "标准"), value: RecordingClarity.standard.rawValue)
        addChoice(clarityPopup, title: environment.string("record.options.clarity.high", "高（自动）"), value: RecordingClarity.high.rawValue)
        addChoice(clarityPopup, title: environment.string("record.options.clarity.native", "原画"), value: RecordingClarity.native.rawValue)
        select(clarityPopup, value: environment.recordingClarity.rawValue)

        configure(framePopup)
        addTag(framePopup, title: "30 FPS", tag: 30)
        addTag(framePopup, title: "60 FPS", tag: 60)
        framePopup.selectItem(withTag: environment.recordingFrameRate)

        configure(backgroundPopup)
        addChoice(backgroundPopup, title: environment.string("record.options.background.white", "白色"), value: RecordingBackground.white.rawValue)
        addChoice(backgroundPopup, title: environment.string("record.options.background.black", "黑色"), value: RecordingBackground.black.rawValue)
        select(backgroundPopup, value: environment.recordingBackground.rawValue)
        let backgroundLabel = optionLabel(environment.string("record.options.background", "画面背景"))
        let backgroundEnabled = kind != .display
        backgroundPopup.isEnabled = backgroundEnabled
        if !backgroundEnabled {
            backgroundLabel.textColor = .disabledControlTextColor
            backgroundPopup.toolTip = environment.string("record.options.background.unavailable", "仅窗口和应用录制可用")
        }

        let cursorTitle = environment.string("record.options.cursor", "录制鼠标光标")
        cursorToggle.title = cursorTitle
        cursorToggle.setButtonType(.switch)
        cursorToggle.controlSize = .small
        cursorToggle.font = NSFont.systemFont(ofSize: NSFont.systemFontSize(for: .small))
        cursorToggle.target = self
        cursorToggle.state = environment.recordingShowsCursor ? .on : .off
        clarityPopup.action = #selector(optionsChanged)
        framePopup.action = #selector(optionsChanged)
        backgroundPopup.action = #selector(optionsChanged)
        cursorToggle.action = #selector(optionsChanged)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let row = NSStackView(views: [
            optionPair(optionLabel(environment.string("record.options.clarity", "清晰度")), clarityPopup),
            optionPair(optionLabel(environment.string("record.options.frameRate", "帧速率")), framePopup),
            optionPair(backgroundLabel, backgroundPopup),
            spacer,
            cursorToggle,
        ])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 16
        return row
    }

    /// Label and control share the small system size and sit on one line, as in a standard macOS panel.
    private func optionLabel(_ title: String) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.font = NSFont.systemFont(ofSize: NSFont.systemFontSize(for: .small))
        label.textColor = .labelColor
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        return label
    }

    private func optionPair(_ label: NSView, _ control: NSView) -> NSStackView {
        let pair = NSStackView(views: [label, control])
        pair.orientation = .horizontal
        pair.alignment = .centerY
        pair.spacing = 6
        return pair
    }

    private func configure(_ popup: NSPopUpButton) {
        popup.controlSize = .small
        popup.font = NSFont.systemFont(ofSize: NSFont.systemFontSize(for: .small))
        popup.target = self
        popup.setContentHuggingPriority(.required, for: .horizontal)
        popup.setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    private func addChoice(_ popup: NSPopUpButton, title: String, value: String) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.representedObject = value
        popup.menu?.addItem(item)
    }

    private func addTag(_ popup: NSPopUpButton, title: String, tag: Int) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.tag = tag
        popup.menu?.addItem(item)
    }

    private func select(_ popup: NSPopUpButton, value: String) {
        let index = (0..<popup.numberOfItems).first { popup.item(at: $0)?.representedObject as? String == value } ?? 0
        popup.selectItem(at: index)
    }

    @objc private func optionsChanged() {
        if let raw = clarityPopup.selectedItem?.representedObject as? String, let clarity = RecordingClarity(rawValue: raw) {
            environment.recordingClarity = clarity
        }
        let rate = framePopup.selectedTag()
        if rate == 30 || rate == 60 { environment.recordingFrameRate = rate }
        if let raw = backgroundPopup.selectedItem?.representedObject as? String, let background = RecordingBackground(rawValue: raw) {
            environment.recordingBackground = background
        }
        environment.recordingShowsCursor = cursorToggle.state == .on
    }

    private func button(_ title: String, action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.bezelStyle = .rounded
        button.controlSize = .regular
        return button
    }

    private struct PickerLoad {
        let displays: [PickerDisplay]
        let choices: [RecordingPickerChoice]
        let content: SCShareableContent?
    }

    private static func load(kind: RecordingPickerKind, displayID: CGDirectDisplayID) async throws -> PickerLoad {
        let displays = displayItems()
        switch kind {
        case .display:
            let content = try await CaptureSessionPreparation.content()
            let choices = displays.map { item in
                RecordingPickerChoice(title: item.name,
                                      subtitle: "\(Int(item.display.frame.width)) × \(Int(item.display.frame.height))",
                                      bundleID: "", symbol: "display", target: .display(item.display))
            }
            return PickerLoad(displays: displays, choices: choices, content: content)
        case .window:
            let content = try await CaptureSessionPreparation.content()
            try Task.checkCancellation()
            return PickerLoad(displays: displays, choices: windowChoices(content: content, displays: displays, displayID: displayID), content: content)
        case .application:
            let catalog = try await RecordingApplicationCatalog.current()
            let choices = catalog.applications.compactMap { application -> RecordingPickerChoice? in
                guard case .application(_, let bundleID, let display) = application.target, display.id == displayID else { return nil }
                return RecordingPickerChoice(title: application.name, subtitle: "", bundleID: bundleID, symbol: "app", target: application.target)
            }
            return PickerLoad(displays: displays, choices: choices, content: nil)
        }
    }

    private static func displayItems() -> [PickerDisplay] {
        CaptureDisplay.current().map { display in
            let name = NSScreen.screens.first {
                ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == display.id
            }?.localizedName ?? "\(display.id)"
            return PickerDisplay(display: display, name: name)
        }
    }

    private static func windowChoices(content: SCShareableContent, displays: [PickerDisplay], displayID: CGDirectDisplayID) -> [RecordingPickerChoice] {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        return content.windows.compactMap { window in
            guard window.isOnScreen, window.windowLayer == 0,
                  let app = window.owningApplication, app.processID != ownPID,
                  let title = window.title, !title.isEmpty, title != "Window", !title.contains("Item-0"),
                  window.frame.width > 40, window.frame.height > 40,
                  let display = displays.first(where: { $0.display.id == displayID && CGDisplayBounds($0.display.id).intersects(window.frame) })
            else { return nil }
            return RecordingPickerChoice(title: title, subtitle: "", bundleID: app.bundleIdentifier, symbol: "macwindow",
                                          target: .window(id: window.windowID, processID: app.processID, display: display.display))
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private static func icon(bundleID: String, symbol: String, side: CGFloat) -> NSImage {
        let image: NSImage
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            image = NSWorkspace.shared.icon(forFile: url.path)
        } else {
            image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage()
        }
        image.size = NSSize(width: side, height: side)
        return image
    }

    private static func displayThumbnail(_ display: CaptureDisplay, content: SCShareableContent?, excludingWindowID: CGWindowID) async throws -> NSImage {
        guard let content, let source = content.displays.first(where: { $0.displayID == display.id }) else {
            throw CaptureFailure.unavailable
        }
        let excluded = content.windows.filter { $0.windowID == excludingWindowID }
        let filter = SCContentFilter(display: source, excludingWindows: excluded)
        return try await thumbnail(filter: filter, maxPixel: 960, shadowed: true)
    }

    private static func windowThumbnail(windowID: CGWindowID, content: SCShareableContent?) async throws -> NSImage {
        guard let window = content?.windows.first(where: { $0.windowID == windowID }) else { throw CaptureFailure.unavailable }
        return try await thumbnail(filter: SCContentFilter(desktopIndependentWindow: window), maxPixel: 480, shadowed: false)
    }

    private static func thumbnail(filter: SCContentFilter, maxPixel: CGFloat, shadowed: Bool) async throws -> NSImage {
        let size = filter.contentRect.size
        let scale = CGFloat(filter.pointPixelScale)
        let pixelWidth = size.width * scale
        let pixelHeight = size.height * scale
        guard pixelWidth.isFinite, pixelHeight.isFinite, pixelWidth > 1, pixelHeight > 1 else { throw CaptureFailure.unavailable }
        let (width, height) = outputSize(pixelWidth: pixelWidth, pixelHeight: pixelHeight, maxPixel: maxPixel)
        let image: CGImage
        if #available(macOS 26, *) {
            let configuration = SCScreenshotConfiguration()
            configuration.width = width
            configuration.height = height
            configuration.showsCursor = false
            configuration.ignoreShadows = !shadowed
            configuration.includeChildWindows = shadowed
            configuration.displayIntent = .local
            configuration.dynamicRange = .sdr
            image = try await CaptureCompletion<CGImage>.receive { completion in
                SCScreenshotManager.captureScreenshot(contentFilter: filter, configuration: configuration) { output, error in
                    if let image = output?.sdrImage { completion(.success(image)) }
                    else { completion(.failure(error ?? CaptureFailure.unavailable)) }
                }
            }
        } else {
            let configuration = CapturePipeline.streamConfiguration(pixelWidth: width, pixelHeight: height)
            configuration.scalesToFit = true
            configuration.preservesAspectRatio = true
            configuration.showsCursor = false
            configuration.ignoreShadowsSingleWindow = !shadowed
            image = try await CaptureCompletion<CGImage>.receive { completion in
                SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration) { image, error in
                    if let image { completion(.success(image)) }
                    else { completion(.failure(error ?? CaptureFailure.unavailable)) }
                }
            }
        }
        return NSImage(cgImage: image, size: NSSize(width: width, height: height))
    }

    private static func outputSize(pixelWidth: CGFloat, pixelHeight: CGFloat, maxPixel: CGFloat) -> (Int, Int) {
        let longest = max(pixelWidth, pixelHeight, 1)
        let scale = min(1, maxPixel / longest)
        func even(_ value: CGFloat) -> Int { max(2, Int((value * scale).rounded(.down)) / 2 * 2) }
        return (even(pixelWidth), even(pixelHeight))
    }
}

@MainActor
private final class PickerBoard: NSView {
    struct Item {
        let title: String
        let subtitle: String
        let preview: NSImage?
        let badge: NSImage?
        let symbol: String
    }

    enum Style {
        case display, window, application

        var cardSize: NSSize {
            switch self {
            case .display: NSSize(width: 320, height: 228)
            case .window: NSSize(width: 184, height: 168)
            case .application: NSSize(width: 108, height: 124)
            }
        }

        var imageSize: NSSize {
            switch self {
            case .display: NSSize(width: 304, height: 171)
            case .window: NSSize(width: 168, height: 104)
            case .application: NSSize(width: 64, height: 64)
            }
        }
    }

    var onSelect: ((Int) -> Void)?
    var onOpen: ((Int) -> Void)?
    private var style: Style = .window
    private var items: [Item] = []
    private var cards: [PickerCardView] = []
    private var selectedIndex: Int?

    override var isFlipped: Bool { true }

    func show(_ items: [Item], style: Style, selected: Int?) {
        self.style = style
        self.items = items
        self.selectedIndex = selected
        cards.forEach { $0.removeFromSuperview() }
        cards = items.enumerated().map { index, item in
            let card = PickerCardView(style: style)
            card.apply(item)
            card.isChosen = index == selected
            card.onSelect = { [weak self] in self?.onSelect?(index) }
            card.onOpen = { [weak self] in self?.onOpen?(index) }
            addSubview(card)
            return card
        }
        needsLayout = true
    }

    func setImage(_ image: NSImage, at index: Int) {
        guard cards.indices.contains(index) else { return }
        cards[index].setPreview(image)
    }

    func select(_ index: Int?) {
        selectedIndex = index
        for (cardIndex, card) in cards.enumerated() {
            card.isChosen = cardIndex == index
        }
    }

    override func layout() {
        super.layout()
        guard bounds.width > 1, !cards.isEmpty else { return }
        let size = style.cardSize
        let spacing: CGFloat = style == .application ? 8 : 16
        let inset: CGFloat = 4
        let columns = max(1, Int((bounds.width - inset * 2 + spacing) / (size.width + spacing)))
        let rowCount = Int(ceil(Double(cards.count) / Double(columns)))
        let contentWidth = CGFloat(columns) * size.width + CGFloat(max(0, columns - 1)) * spacing
        let originX = max(inset, (bounds.width - contentWidth) / 2)
        for (index, card) in cards.enumerated() {
            let column = index % columns
            let row = index / columns
            card.frame = NSRect(
                x: originX + CGFloat(column) * (size.width + spacing),
                y: inset + CGFloat(row) * (size.height + spacing),
                width: size.width,
                height: size.height
            )
        }
        let height = inset * 2 + CGFloat(rowCount) * size.height + CGFloat(max(0, rowCount - 1)) * spacing
        if abs(frame.height - height) > 0.5 {
            setFrameSize(NSSize(width: bounds.width, height: height))
        }
    }
}

@MainActor
private final class PickerCardView: NSView {
    var onSelect: (() -> Void)?
    var onOpen: (() -> Void)?
    var isChosen = false {
        didSet { needsDisplay = true }
    }

    private let style: PickerBoard.Style
    private let preview = NSImageView()
    private let badge = NSImageView()
    private let titleField = NSTextField(wrappingLabelWithString: "")
    private let subtitleField = NSTextField(labelWithString: "")

    init(style: PickerBoard.Style) {
        self.style = style
        super.init(frame: NSRect(origin: .zero, size: style.cardSize))
        preview.imageScaling = .scaleProportionallyUpOrDown
        preview.imageAlignment = .alignCenter
        preview.wantsLayer = true
        preview.layer?.cornerRadius = style == .application ? 14 : 8
        preview.layer?.masksToBounds = true
        badge.imageScaling = .scaleProportionallyUpOrDown
        badge.isHidden = true
        titleField.font = PluginTypography.detail.nsFont
        titleField.alignment = .center
        titleField.maximumNumberOfLines = 2
        titleField.lineBreakMode = .byTruncatingTail
        subtitleField.font = PluginTypography.caption.nsFont
        subtitleField.textColor = .secondaryLabelColor
        subtitleField.alignment = .center
        subtitleField.lineBreakMode = .byTruncatingTail
        subtitleField.isHidden = style != .display
        for view in [preview, badge, titleField, subtitleField] {
            addSubview(view)
            view.translatesAutoresizingMaskIntoConstraints = false
        }
        let image = style.imageSize
        NSLayoutConstraint.activate([
            preview.topAnchor.constraint(equalTo: topAnchor, constant: style == .application ? 8 : 4),
            preview.centerXAnchor.constraint(equalTo: centerXAnchor),
            preview.widthAnchor.constraint(equalToConstant: image.width),
            preview.heightAnchor.constraint(equalToConstant: image.height),
            badge.widthAnchor.constraint(equalToConstant: 28),
            badge.heightAnchor.constraint(equalToConstant: 28),
            badge.centerXAnchor.constraint(equalTo: preview.centerXAnchor),
            badge.bottomAnchor.constraint(equalTo: preview.bottomAnchor, constant: 10),
            titleField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            titleField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            titleField.topAnchor.constraint(equalTo: preview.bottomAnchor, constant: style == .window ? 14 : 8),
            subtitleField.leadingAnchor.constraint(equalTo: titleField.leadingAnchor),
            subtitleField.trailingAnchor.constraint(equalTo: titleField.trailingAnchor),
            subtitleField.topAnchor.constraint(equalTo: titleField.bottomAnchor, constant: 2),
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        applyWell()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        needsDisplay = true
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        bounds.contains(convert(point, from: superview)) ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
        onSelect?()
        if event.clickCount == 2 { onOpen?() }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyWell()
        needsDisplay = true
    }

    func apply(_ item: PickerBoard.Item) {
        titleField.stringValue = item.title
        subtitleField.stringValue = item.subtitle
        setAccessibilityLabel(item.subtitle.isEmpty ? item.title : "\(item.title), \(item.subtitle)")
        toolTip = item.title
        if let previewImage = item.preview {
            preview.image = previewImage
            preview.contentTintColor = nil
        } else {
            preview.image = NSImage(systemSymbolName: item.symbol, accessibilityDescription: nil)
            preview.contentTintColor = .secondaryLabelColor
            preview.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 28, weight: .regular)
        }
        badge.image = item.badge
        badge.isHidden = item.badge == nil
    }

    func setPreview(_ image: NSImage) {
        preview.contentTintColor = nil
        preview.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 28, weight: .regular)
        preview.image = image
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = preview.frame.insetBy(dx: -3, dy: -3)
        let radius: CGFloat = style == .application ? 16 : 10
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        if isChosen {
            NSColor.controlAccentColor.setStroke()
            path.lineWidth = 2.5
        } else if style != .application {
            NSColor.separatorColor.setStroke()
            path.lineWidth = 1
        } else {
            return
        }
        path.stroke()
    }

    private func applyWell() {
        let fill: NSColor = style == .application ? .clear : .quaternarySystemFill
        preview.layer?.backgroundColor = fill.cgColor
    }
}
