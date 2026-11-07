import AppKit
import Carbon.HIToolbox
import SwiftUI

public enum PluginShortcutRecordingResult: Equatable {
    case accepted
    case rejected(String)

    public static func from(errorMessage: String?) -> PluginShortcutRecordingResult {
        if let errorMessage {
            return .rejected(errorMessage)
        }

        return .accepted
    }
}

enum PluginShortcutRecorderValidation {
    static func missingModifierMessage(for binding: ShortcutBinding) -> String? {
        guard !binding.hasRequiredModifiers else {
            return nil
        }

        return ShortcutValidationError.missingModifier.localizedDescription
    }
}

enum PluginShortcutRecorderAccessibility {
    static func value(
        displayText: String,
        placeholder: String,
        isRecording: Bool
    ) -> String {
        if isRecording {
            return PluginKitLocalization.shortcutRecorderPreviewPlaceholder
        }
        if displayText.isEmpty || displayText == "None" {
            return placeholder
        }
        return displayText
    }
}

/// The closure runs on the main actor from the recording popover.
struct PluginShortcutRecorderClearAction: @unchecked Sendable {
    var title: String
    var allowsRecording: Bool
    var perform: () -> Void
}

private struct PluginShortcutRecorderClearActionKey: EnvironmentKey {
    static let defaultValue: PluginShortcutRecorderClearAction? = nil
}

extension EnvironmentValues {
    var pluginShortcutRecorderClearAction: PluginShortcutRecorderClearAction? {
        get { self[PluginShortcutRecorderClearActionKey.self] }
        set { self[PluginShortcutRecorderClearActionKey.self] = newValue }
    }
}

@MainActor
private final class PluginShortcutRecorderDisplayState: ObservableObject {
    @Published var previewText = PluginKitLocalization.shortcutRecorderPreviewPlaceholder
    @Published private(set) var showEscHint = false
    @Published private(set) var conflictMessage: String?
    @Published private(set) var shakeOffset: CGFloat = 0
    @Published private(set) var isShaking = false

    func triggerShake(conflict: String? = nil) {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) {
            showEscHint = true
            if let conflict {
                conflictMessage = conflict
            }
        }

        isShaking = true
        let steps: [(CGFloat, Double)] = [
            (10, 0.00), (-8, 0.06), (7, 0.12), (-5, 0.18), (3, 0.24), (0, 0.30)
        ]

        for (offset, delay) in steps {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                withAnimation(.linear(duration: 0.05)) {
                    self?.shakeOffset = offset
                }
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.38) { [weak self] in
            self?.isShaking = false
        }
    }
}

public struct PluginShortcutRecorderField: View {
    public let displayText: String
    public let placeholder: String
    public let isRecording: Bool
    public let minWidth: CGFloat

    private var normalizedText: String {
        if displayText.isEmpty || displayText == "None" {
            return placeholder
        }

        return displayText
    }

    private var isPlaceholderVisible: Bool {
        normalizedText == placeholder
    }

    public init(
        displayText: String,
        placeholder: String = PluginKitLocalization.defaultShortcutPlaceholder,
        isRecording: Bool,
        minWidth: CGFloat = 90
    ) {
        self.displayText = displayText
        self.placeholder = placeholder
        self.isRecording = isRecording
        self.minWidth = minWidth
    }

    public var body: some View {
        PluginShortcutRecorderFieldContent(
            normalizedText: normalizedText,
            isPlaceholderVisible: isPlaceholderVisible,
            isRecording: isRecording,
            minWidth: minWidth
        )
    }
}

private struct PluginShortcutRecorderFieldContent: View {
    let normalizedText: String
    let isPlaceholderVisible: Bool
    let isRecording: Bool
    let minWidth: CGFloat

    @Environment(\.controlSize) private var controlSize

    private var isCompact: Bool {
        controlSize == .mini
    }

    private var height: CGFloat {
        isCompact ? 24 : PluginSettingsTheme.Size.controlHeight
    }

    private var horizontalPadding: CGFloat {
        isCompact ? 6 : PluginSettingsTheme.Spacing.sectionHeaderContent
    }

    private var textFont: Font {
        isCompact
            ? .system(size: 11, design: .monospaced)
            : PluginSettingsTheme.Typography.monospacedValue
    }

    var body: some View {
        Text(normalizedText)
            .font(textFont)
            .foregroundStyle(isPlaceholderVisible ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, horizontalPadding)
            .frame(
                minWidth: minWidth,
                minHeight: height,
                maxHeight: height,
                alignment: .center
            )
            .background(
                RoundedRectangle(cornerRadius: PluginSettingsTheme.Radius.field, style: .continuous)
                    .fill(PluginSettingsTheme.Palette.fieldBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: PluginSettingsTheme.Radius.field, style: .continuous)
                    .strokeBorder(
                        isRecording ? Color.accentColor : PluginSettingsTheme.Palette.cardBorder,
                        lineWidth: isRecording ? 1.5 : PluginSettingsTheme.Stroke.standard
                    )
            )
    }
}

public struct PluginShortcutRecorder: View {
    public let title: String
    public let displayText: String
    public let placeholder: String
    public let minWidth: CGFloat
    public let onRecord: (ShortcutBinding) -> PluginShortcutRecordingResult
    public let onBeginRecording: (() -> Void)?
    public let onEndRecording: (() -> Void)?

    @State private var isPresented = false
    // PluginKit v5 ABI compatibility: this stored property must remain on the public
    // wrapper, in this order, because released plugins construct this view directly.
    @State private var isHovered = false

    public init(
        title: String,
        displayText: String,
        placeholder: String = PluginKitLocalization.defaultShortcutPlaceholder,
        minWidth: CGFloat = 90,
        onRecord: @escaping (ShortcutBinding) -> PluginShortcutRecordingResult,
        onBeginRecording: (() -> Void)? = nil,
        onEndRecording: (() -> Void)? = nil
    ) {
        self.title = title
        self.displayText = displayText
        self.placeholder = placeholder
        self.minWidth = minWidth
        self.onRecord = onRecord
        self.onBeginRecording = onBeginRecording
        self.onEndRecording = onEndRecording
    }

    /// Moves shortcut removal into the recording popover opened by this control.
    public func clearingShortcut(
        _ title: String,
        enabled: Bool = true,
        allowsRecording: Bool = true,
        perform: @escaping () -> Void
    ) -> some View {
        environment(
            \.pluginShortcutRecorderClearAction,
            enabled
                ? PluginShortcutRecorderClearAction(
                    title: title,
                    allowsRecording: allowsRecording,
                    perform: perform
                )
                : nil
        )
    }

    public var body: some View {
        PluginShortcutRecorderButton(
            title: title,
            displayText: displayText,
            placeholder: placeholder,
            minWidth: minWidth,
            isPresented: $isPresented,
            isHovered: $isHovered,
            onRecord: onRecord,
            onBeginRecording: onBeginRecording,
            onEndRecording: onEndRecording
        )
    }
}

/// Presents the standard shortcut recording popover from a caller-owned interactive control.
/// This keeps normal clicks available for the control's primary action while allowing an
/// Option-click or context-menu command to set `isPresented` and edit the displayed shortcut.
public struct PluginShortcutRecordingAnchor: View {
    @Binding private var isPresented: Bool
    private let onRecord: (ShortcutBinding) -> PluginShortcutRecordingResult
    private let onBeginRecording: (() -> Void)?
    private let onEndRecording: (() -> Void)?

    public init(
        isPresented: Binding<Bool>,
        onRecord: @escaping (ShortcutBinding) -> PluginShortcutRecordingResult,
        onBeginRecording: (() -> Void)? = nil,
        onEndRecording: (() -> Void)? = nil
    ) {
        _isPresented = isPresented
        self.onRecord = onRecord
        self.onBeginRecording = onBeginRecording
        self.onEndRecording = onEndRecording
    }

    public var body: some View {
        anchor()
    }

    /// Adds a clear button without changing the existing recorder's view layout.
    public func withClearAction(
        title: String,
        allowsRecording: Bool = true,
        perform: @escaping () -> Void
    ) -> some View {
        anchor(allowsRecording: allowsRecording, clearAction: (title, perform))
    }

    private func anchor(
        allowsRecording: Bool = true,
        clearAction: (title: String, perform: () -> Void)? = nil
    ) -> some View {
        GeometryReader { proxy in
            PluginShortcutRecorderPopoverAnchor(
                isPresented: $isPresented,
                onRecord: onRecord,
                onBeginRecording: onBeginRecording,
                onEndRecording: onEndRecording,
                allowsRecording: allowsRecording,
                clearAction: clearAction
            )
            .frame(width: max(proxy.size.width, 1), height: max(proxy.size.height, 1))
            .allowsHitTesting(false)
        }
    }
}

/// Records a shortcut from its field. Clearing an assigned shortcut happens in the
/// recording popover. Reset remains available from the context menu when a caller supports it.
public struct PluginSettingsShortcutRecorderControl: View {
    public let title: String
    public let displayText: String
    public let canAssign: Bool
    public let canClear: Bool
    public let resetTitle: String?
    public let clearTitle: String
    public let onRecord: (ShortcutBinding) -> PluginShortcutRecordingResult
    public let onBeginRecording: (() -> Void)?
    public let onReset: (() -> Void)?
    public let onClear: () -> Void

    public init(
        title: String,
        displayText: String,
        canAssign: Bool = true,
        canClear: Bool,
        resetTitle: String? = nil,
        clearTitle: String,
        onRecord: @escaping (ShortcutBinding) -> PluginShortcutRecordingResult,
        onBeginRecording: (() -> Void)? = nil,
        onReset: (() -> Void)? = nil,
        onClear: @escaping () -> Void
    ) {
        self.title = title
        self.displayText = displayText
        self.canAssign = canAssign
        self.canClear = canClear
        self.resetTitle = resetTitle
        self.clearTitle = clearTitle
        self.onRecord = onRecord
        self.onBeginRecording = onBeginRecording
        self.onReset = onReset
        self.onClear = onClear
    }

    public var body: some View {
        recorder
    }

    @ViewBuilder
    private var recorder: some View {
        let recorder = PluginShortcutRecorder(
            title: title,
            displayText: displayText,
            minWidth: PluginSettingsTheme.Size.shortcutRecorderWidth,
            onRecord: onRecord,
            onBeginRecording: onBeginRecording
        )
        .clearingShortcut(
            clearTitle,
            enabled: canClear,
            allowsRecording: canAssign,
            perform: onClear
        )
        .frame(width: PluginSettingsTheme.Size.shortcutRecorderWidth)
        .disabled(!canAssign && !canClear)

        if let resetTitle, let onReset {
            recorder.contextMenu {
                Button(resetTitle, systemImage: "arrow.counterclockwise", action: onReset)
            }
        } else {
            recorder
        }
    }
}

private struct PluginShortcutRecorderButton: View {
    let title: String
    let displayText: String
    let placeholder: String
    let minWidth: CGFloat
    @Binding var isPresented: Bool
    @Binding var isHovered: Bool
    let onRecord: (ShortcutBinding) -> PluginShortcutRecordingResult
    let onBeginRecording: (() -> Void)?
    let onEndRecording: (() -> Void)?
    @Environment(\.pluginShortcutRecorderClearAction) private var clearAction

    private var accessibilityValue: String {
        PluginShortcutRecorderAccessibility.value(
            displayText: displayText,
            placeholder: placeholder,
            isRecording: isPresented
        )
    }

    var body: some View {
        Button {
            isPresented = true
        } label: {
            PluginShortcutRecorderField(
                displayText: displayText,
                placeholder: placeholder,
                isRecording: isPresented,
                minWidth: minWidth
            )
        }
        .buttonStyle(.plain)
        .contentShape(RoundedRectangle(
            cornerRadius: PluginSettingsTheme.Radius.field,
            style: .continuous
        ))
        .overlay {
            RoundedRectangle(cornerRadius: PluginSettingsTheme.Radius.field, style: .continuous)
                .strokeBorder(
                    Color.accentColor.opacity(isHovered && !isPresented ? 0.45 : 0),
                    lineWidth: PluginSettingsTheme.Stroke.standard
                )
                .allowsHitTesting(false)
        }
        .help(PluginKitLocalization.shortcutRecorderHelp(title: title))
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(accessibilityValue))
        .accessibilityHint(Text(PluginKitLocalization.shortcutRecorderHelp(title: title)))
        .onHover { hovering in
            isHovered = hovering
            (hovering ? NSCursor.pointingHand : NSCursor.arrow).set()
        }
        .onDisappear {
            guard isHovered else { return }
            isHovered = false
            NSCursor.arrow.set()
        }
        .background {
            GeometryReader { proxy in
                PluginShortcutRecorderPopoverAnchor(
                    isPresented: $isPresented,
                    onRecord: onRecord,
                    onBeginRecording: onBeginRecording,
                    onEndRecording: onEndRecording,
                    allowsRecording: clearAction?.allowsRecording ?? true,
                    clearAction: clearAction.map { action in
                        (title: action.title, perform: action.perform)
                    }
                )
                .frame(width: max(proxy.size.width, 1), height: max(proxy.size.height, 1))
                .allowsHitTesting(false)
            }
        }
    }
}

private struct PluginShortcutRecorderPopoverView: View {
    @ObservedObject var displayState: PluginShortcutRecorderDisplayState
    let allowsRecording: Bool
    let clearAction: (title: String, perform: () -> Void)?

    var body: some View {
        VStack(spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
            if allowsRecording {
                recordingContent
            }
            if let clearAction {
                if allowsRecording {
                    Divider()
                        .padding(.vertical, 2)
                }
                Button(action: clearAction.perform) {
                    Text(clearAction.title)
                        .font(PluginSettingsTheme.Typography.rowTitle)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
            }
        }
        .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
        .padding(.vertical, PluginSettingsTheme.Spacing.rowVertical)
        .frame(minWidth: 200)
    }

    private var recordingContent: some View {
        Group {
            Text(displayState.previewText)
                .font(PluginSettingsTheme.Typography.secondaryLabel)
                .foregroundStyle(Color.accentColor)
                .lineLimit(1)
                .padding(.horizontal, PluginSettingsTheme.Spacing.rowContentControl)
                .padding(.vertical, PluginSettingsTheme.Spacing.controlCluster)
                .frame(maxWidth: .infinity, alignment: .center)
                .background(
                    RoundedRectangle(cornerRadius: PluginSettingsTheme.Radius.field, style: .continuous)
                        .fill(
                            displayState.isShaking
                                ? Color.red.opacity(0.18)
                                : PluginSettingsTheme.Palette.recordingBackground
                        )
                )
                .offset(x: displayState.shakeOffset)

            if displayState.conflictMessage != nil || displayState.showEscHint {
                Group {
                    if let message = displayState.conflictMessage {
                        Text(message)
                            .foregroundStyle(.red)
                    } else {
                        Text(PluginKitLocalization.shortcutRecorderEscHint)
                            .foregroundStyle(.secondary)
                    }
                }
                .font(PluginSettingsTheme.Typography.statusBadge)
                .padding(.top, PluginSettingsTheme.Spacing.controlCluster)
                .transition(.asymmetric(
                    insertion: .opacity.combined(with: .offset(y: -6)),
                    removal: .opacity
                ))
            }
        }
    }
}

private struct PluginShortcutRecorderPopoverAnchor: NSViewRepresentable {
    @Binding var isPresented: Bool
    let onRecord: (ShortcutBinding) -> PluginShortcutRecordingResult
    var onBeginRecording: (() -> Void)?
    var onEndRecording: (() -> Void)?
    var allowsRecording = true
    var clearAction: (title: String, perform: () -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        NSView(frame: .zero)
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.update(
            isPresented: isPresented,
            sourceView: nsView,
            onRecord: onRecord,
            onDismiss: { isPresented = false },
            onBeginRecording: onBeginRecording,
            onEndRecording: onEndRecording,
            allowsRecording: allowsRecording,
            clearAction: clearAction
        )
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.close()
    }

    @MainActor
    final class Coordinator: NSObject, NSPopoverDelegate {
        private var popover: NSPopover?
        private var displayState: PluginShortcutRecorderDisplayState?
        private var keyMonitor: Any?
        private var committed = false
        private var wantsPresentation = false
        private var presentationRetryScheduled = false
        private var onRecord: ((ShortcutBinding) -> PluginShortcutRecordingResult)?
        private var onDismiss: (() -> Void)?
        private var onBeginRecording: (() -> Void)?
        private var onEndRecording: (() -> Void)?
        private var allowsRecording = true
        private var clearAction: (title: String, perform: () -> Void)?

        func update(
            isPresented: Bool,
            sourceView: NSView,
            onRecord: @escaping (ShortcutBinding) -> PluginShortcutRecordingResult,
            onDismiss: @escaping () -> Void,
            onBeginRecording: (() -> Void)?,
            onEndRecording: (() -> Void)?,
            allowsRecording: Bool,
            clearAction: (title: String, perform: () -> Void)?
        ) {
            wantsPresentation = isPresented
            self.onRecord = onRecord
            self.onDismiss = onDismiss
            self.onBeginRecording = onBeginRecording
            self.onEndRecording = onEndRecording
            self.allowsRecording = allowsRecording
            self.clearAction = clearAction

            if isPresented {
                requestPresentation(from: sourceView)
            } else if popover != nil {
                close()
            }
        }

        func close() {
            wantsPresentation = false

            guard let popover else {
                cleanup()
                return
            }

            popover.delegate = nil
            self.popover = nil
            popover.close()
            finishClosing()
        }

        func popoverShouldClose(_ popover: NSPopover) -> Bool {
            guard allowsRecording, !committed else { return true }
            displayState?.triggerShake()
            return false
        }

        func popoverDidClose(_ notification: Notification) {
            guard let closedPopover = notification.object as? NSPopover, closedPopover === popover else { return }
            popover = nil
            wantsPresentation = false
            finishClosing()
        }

        private func finishClosing() {
            let dismiss = onDismiss
            let endRecording = onEndRecording
            let wasRecording = displayState != nil
            cleanup()
            dismiss?()
            if wasRecording {
                endRecording?()
            }
        }

        private func requestPresentation(from sourceView: NSView) {
            guard wantsPresentation, popover == nil else {
                return
            }

            guard sourceView.window != nil, sourceView.bounds.width > 0, sourceView.bounds.height > 0 else {
                schedulePresentationRetry(from: sourceView)
                return
            }

            present(from: sourceView)
        }

        private func schedulePresentationRetry(from sourceView: NSView) {
            guard !presentationRetryScheduled else {
                return
            }

            presentationRetryScheduled = true
            DispatchQueue.main.async { [weak self, weak sourceView] in
                guard let self else { return }
                self.presentationRetryScheduled = false
                guard let sourceView else { return }
                self.requestPresentation(from: sourceView)
            }
        }

        private func present(from sourceView: NSView) {
            committed = false
            let state = PluginShortcutRecorderDisplayState()
            if allowsRecording {
                displayState = state
                onBeginRecording?()
            }

            let content = PluginShortcutRecorderPopoverView(
                displayState: state,
                allowsRecording: allowsRecording,
                clearAction: clearAction.map { clear in
                    (clear.title, { [weak self] in self?.clearBinding() })
                }
            )
            let controller = NSHostingController(rootView: content)
            controller.view.layoutSubtreeIfNeeded()

            let popover = NSPopover()
            popover.contentViewController = controller
            popover.contentSize = controller.view.fittingSize
            popover.behavior = .transient
            popover.animates = true
            popover.delegate = self
            self.popover = popover

            if allowsRecording {
                installEventMonitor()
            }

            let anchorBounds = sourceView.bounds
            PluginPresentationSafety.prepareForWindowOrdering()
            popover.show(relativeTo: anchorBounds, of: sourceView, preferredEdge: .maxY)
            if clearAction != nil {
                controller.view.window?.makeKey()
            }
        }

        private func installEventMonitor() {
            keyMonitor = NSEvent.addLocalMonitorForEvents(
                matching: NSEvent.EventTypeMask.keyDown
                    .union(.flagsChanged)
                    .union(.leftMouseDown)
                    .union(.rightMouseDown)
                    .union(.otherMouseDown)
                    .union(.leftMouseUp)
                    .union(.rightMouseUp)
                    .union(.otherMouseUp)
                    .union(.scrollWheel)
                    .union(.mouseEntered)
                    .union(.mouseExited)
                    .union(.mouseMoved)
            ) { [weak self] event in
                guard let self else { return event }
                return self.handleEvent(event)
            }
        }

        private func clearBinding() {
            guard let perform = clearAction?.perform else { return }
            close()
            perform()
        }

        private func handleEvent(_ event: NSEvent) -> NSEvent? {
            let isInPopover = clearAction != nil
                && event.window != nil
                && event.window === popover?.contentViewController?.view.window
            switch event.type {
            case .flagsChanged:
                handleFlagsChanged(event)
                return event
            case .keyDown:
                if isInPopover, ShortcutModifiers.from(event.modifierFlags).isEmpty,
                   [UInt16(kVK_Tab), UInt16(kVK_Space), UInt16(kVK_Return)].contains(event.keyCode) {
                    return event
                }
                return handleKey(event)
            case .leftMouseDown, .rightMouseDown, .otherMouseDown,
                 .leftMouseUp, .rightMouseUp, .otherMouseUp,
                 .scrollWheel, .mouseEntered, .mouseExited, .mouseMoved:
                return isInPopover ? event : nil
            default:
                return event
            }
        }

        private func handleFlagsChanged(_ event: NSEvent) {
            guard popover?.isShown == true else { return }
            let modifiers = ShortcutModifiers.from(event.modifierFlags)

            displayState?.previewText = modifiers.isEmpty
                ? PluginKitLocalization.shortcutRecorderPreviewPlaceholder
                : modifiers.symbolString.map { String($0) }.joined(separator: " + ")
        }

        private func handleKey(_ event: NSEvent) -> NSEvent? {
            guard popover?.isShown == true else { return event }

            let modifiers = ShortcutModifiers.from(event.modifierFlags)

            if event.keyCode == ShortcutKeyCode.escape, modifiers.isEmpty {
                close()
                return nil
            }

            let binding = ShortcutBinding(keyCode: event.keyCode, modifiers: modifiers)
            if let message = PluginShortcutRecorderValidation.missingModifierMessage(for: binding) {
                displayState?.triggerShake(conflict: message)
                return nil
            }

            guard binding.isValid else { return nil }

            switch onRecord?(binding) ?? .accepted {
            case .accepted:
                committed = true
                close()
            case let .rejected(message):
                displayState?.triggerShake(conflict: message)
            }

            return nil
        }

        private func cleanup() {
            if let monitor = keyMonitor {
                NSEvent.removeMonitor(monitor)
            }

            keyMonitor = nil
            displayState = nil
            committed = false
            presentationRetryScheduled = false
            onRecord = nil
            onDismiss = nil
            onBeginRecording = nil
            onEndRecording = nil
            clearAction = nil
        }
    }
}
