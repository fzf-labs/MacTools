import AppKit
import MacToolsPluginKit

/// Owns preferences and auxiliary windows for one enabled plugin instance.
@MainActor
public final class RecordingEnvironment: NSObject {
    let storage: any PluginStorage
    private let localization: PluginLocalization
    private var toast: NSPanel?
    private var toastTask: Task<Void, Never>?
    private var toastFile: URL?
    public var savePanel: NSSavePanel?
    public var onPreferencesChange: (() -> Void)?
    private(set) var presentationGeneration: UInt64 = 0

    public convenience init(context: PluginRuntimeContext) {
        self.init(storage: context.storage, localization: PluginLocalization(bundle: context.resourceBundle))
    }

    init(storage: any PluginStorage, localization: PluginLocalization) {
        self.storage = storage
        self.localization = localization
        super.init()
        _ = portableStore.recover()
    }

    public var saveFolder: URL {
        get {
            if let path = storage.string(forKey: "saveFolder"), path.hasPrefix("/") {
                return URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
            }
            let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser
                    .appendingPathComponent("Desktop", isDirectory: true)
            return desktop.appendingPathComponent("recordings", isDirectory: true)
        }
        set {
            guard newValue.isFileURL else { return }
            storage.set(newValue.standardizedFileURL.path, forKey: "saveFolder")
            onPreferencesChange?()
        }
    }

    var recordingOptions: RecordingCaptureOptions {
        RecordingCaptureOptions(clarity: recordingClarity, frameRate: recordingFrameRate,
                                showsCursor: recordingShowsCursor, background: recordingBackground)
    }

    var recordingClarity: RecordingClarity {
        get { RecordingClarity(rawValue: storage.string(forKey: "recordingClarity") ?? "") ?? .high }
        set { store("recordingClarity", newValue.rawValue) }
    }

    var recordingFrameRate: Int {
        get {
            guard let value = storage.object(forKey: "recordingFrameRate") as? Int, value == 30 || value == 60 else { return 60 }
            return value
        }
        set { store("recordingFrameRate", newValue == 30 ? 30 : 60) }
    }

    var recordingShowsCursor: Bool {
        get { storage.object(forKey: "recordingShowsCursor") as? Bool ?? true }
        set { store("recordingShowsCursor", newValue) }
    }

    var recordingBackground: RecordingBackground {
        get { RecordingBackground(rawValue: storage.string(forKey: "recordingBackground") ?? "") ?? .white }
        set { store("recordingBackground", newValue.rawValue) }
    }

    /// Recording auto zoom is on by default; the record bar and settings share this preference.
    var recordingAutoZoom: Bool {
        get { storage.object(forKey: "recordingAutoZoom") as? Bool ?? true }
        set {
            guard newValue != recordingAutoZoom,
                  portableStore.commit(["recordingAutoZoom": .boolean(newValue)]) else { return }
            onPreferencesChange?()
            onPersistentPreferencesChange?()
        }
    }

    func recordingErrorDescription(_ error: Error) -> String {
        switch error {
        case RecordingRequestError.targetUnavailable:
            return string("record.target.unavailable", "录制目标已关闭或不可用，请重新选择")
        default: return captureErrorDescription(error)
        }
    }

    private func store(_ key: String, _ value: Any) {
        let unchanged: Bool
        if let bool = value as? Bool {
            unchanged = (storage.object(forKey: key) as? Bool) == bool
        } else if let int = value as? Int {
            unchanged = (storage.object(forKey: key) as? Int) == int
        } else if let string = value as? String {
            unchanged = storage.string(forKey: key) == string
        } else {
            unchanged = false
        }
        guard !unchanged else { return }
        storage.set(value, forKey: key)
        onPreferencesChange?()
    }

    public var onPersistentPreferencesChange: (() -> Void)?
    private var portableStore: PortablePreferencesStore {
        PortablePreferencesStore(storage: storage, fields: ["recordingAutoZoom": .boolean(true)])
    }
    public func portableBackup() -> Data? { portableStore.backup() }
    public func restorePortableBackup(_ data: Data) -> Bool {
        let before = recordingAutoZoom
        guard portableStore.restore(data) else { return false }
        if recordingAutoZoom != before { onPersistentPreferencesChange?() }
        return true
    }

    var saveFolderDisplayName: String { FileManager.default.displayName(atPath: saveFolder.path) }

    public func string(_ key: String, _ defaultValue: String) -> String {
        localization.string(key, defaultValue: defaultValue)
    }

    func format(_ key: String, _ defaultValue: String, _ arguments: CVarArg...) -> String {
        String(format: string(key, defaultValue), locale: PluginRuntimeLocalization.locale, arguments: arguments)
    }

    public func captureErrorDescription(_ error: Error) -> String {
        switch error {
        case CaptureFailure.unavailable:
            return string("capture.unavailable", "无法获取屏幕图像，请检查录屏权限后重试")
        case CaptureFailure.timedOut:
            return string("capture.timedOut", "获取屏幕图像超时，请重试")
        case CaptureFailure.displayChanged:
            return string("capture.displayChanged", "显示器配置已变化，请重新开始录屏")
        case CaptureFailure.invalidRegion:
            return string("capture.invalidRegion", "录制区域无效，请重新选择")
        case is CaptureControlError:
            return string("capture.controlsNotReady", "录屏控制尚未就绪，请重试")
        default: return error.localizedDescription
        }
    }

    func stamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss.SSS"
        return formatter.string(from: Date())
    }

    func fileURL(prefix: String, ext: String) -> URL {
        saveFolder.appendingPathComponent("\(prefix) \(stamp()).\(ext)")
    }

    func showRecordingSaved(_ url: URL, message: String) {
        showToast(message, file: url)
    }

    public func showToast(_ message: String, file: URL? = nil) {
        toastFile = file
        toastTask?.cancel()
        toast?.orderOut(nil)
        guard let screen = PluginWindowPlacement.screenUnderPointer() else { return }
        let box = NSStackView()
        box.orientation = .horizontal
        box.spacing = 8
        box.edgeInsets = NSEdgeInsets(top: 10, left: 16, bottom: 10, right: 18)
        if let image = NSImage(systemSymbolName: "record.circle", accessibilityDescription: nil) {
            let icon = NSImageView(image: image)
            icon.contentTintColor = .labelColor
            icon.symbolConfiguration = .init(pointSize: 15, weight: .medium)
            box.addArrangedSubview(icon)
        }
        let label = NSTextField(labelWithString: message)
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .labelColor
        box.addArrangedSubview(label)
        if file != nil {
            let button = NSButton(title: string("record.showFile", "显示文件"), target: self, action: #selector(showToastFile))
            CaptureActionBar.configure(button)
            box.addArrangedSubview(button)
        }
        let size = box.fittingSize
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = file == nil
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = Glass.wrap(box, radius: size.height / 2, blending: .behindWindow)
        panel.setFrame(
            PluginWindowPlacement.frame(size: size, anchor: .bottomCenter(80), on: screen),
            display: false
        )
        toast = panel
        PluginPresentationSafety.prepareForWindowOrdering(panel)
        panel.orderFrontRegardless()
        toastTask = Task { [weak self, weak panel] in
            do { try await Task.sleep(for: .seconds(file == nil ? 1.8 : 10)) }
            catch { return }
            panel?.orderOut(nil)
            if self?.toast === panel { self?.toast = nil }
        }
    }

    @objc private func showToastFile() {
        guard let toastFile else { return }
        NSWorkspace.shared.activateFileViewerSelecting([toastFile])
        toast?.orderOut(nil)
        toastTask?.cancel()
        toast = nil
        self.toastFile = nil
    }

    func closeAll() {
        toastFile = nil
        presentationGeneration &+= 1
        toastTask?.cancel()
        toastTask = nil
        toast?.orderOut(nil)
        toast = nil
        savePanel?.cancel(nil)
        savePanel = nil
    }
}
