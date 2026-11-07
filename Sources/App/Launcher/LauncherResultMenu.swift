import AppKit
import SwiftUI
import MacToolsPluginKit

/// One row-anchored menu supports context-click, its more button and keyboard navigation.
struct LauncherResultMenu: NSViewRepresentable {
    let model: LauncherModel
    let result: LauncherResult
    let requested: Bool

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }
    func makeNSView(context: Context) -> MenuAnchor {
        let view = MenuAnchor()
        view.onContextClick = { [weak coordinator = context.coordinator, weak view] _ in
            guard let view else { return }
            coordinator?.show(in: view)
        }
        return view
    }
    func updateNSView(_ view: MenuAnchor, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        if !requested { coordinator.popover?.performClose(nil); return }
        guard coordinator.popover == nil, !coordinator.isQueued else { return }
        coordinator.isQueued = true
        DispatchQueue.main.async { [weak coordinator, weak view] in
            guard let coordinator else { return }
            coordinator.isQueued = false
            guard let view, coordinator.parent.model.actionsVisible,
                  coordinator.parent.model.selectedID == coordinator.parent.result.id else { return }
            coordinator.show(in: view)
        }
    }
    static func dismantleNSView(_ view: MenuAnchor, coordinator: Coordinator) {
        coordinator.popover?.performClose(nil)
        view.onContextClick = nil
    }

    final class MenuAnchor: NSView {
        var onContextClick: ((NSEvent) -> Void)?
        override func hitTest(_ point: NSPoint) -> NSView? {
            NSApp.currentEvent?.type == .rightMouseDown ? super.hitTest(point) : nil
        }
        override func rightMouseDown(with event: NSEvent) { onContextClick?(event) }
    }

    @MainActor
    final class Coordinator: NSObject, NSPopoverDelegate {
        var parent: LauncherResultMenu
        var popover: NSPopover?
        var isQueued = false
        private var chosenAction: String?
        private var restoringFocus = false
        private var generation: UInt = 0
        init(parent: LauncherResultMenu) { self.parent = parent }

        func show(in view: NSView) {
            let model = parent.model
            let result = parent.result
            guard popover == nil, view.window?.isVisible == true,
                  model.openActions(for: result.id) else { return }
            generation = model.actionsGeneration
            chosenAction = nil
            restoringFocus = false
            model.isSuspended = true
            let favorite = model.preferences.personalization.favorites.contains(result.id)
            let state = LauncherActionsState(items: result.actions + [
                .init(id: "favorite", title: favorite ? LauncherText.removeFavorite : LauncherText.favorite,
                      systemImage: favorite ? "star.slash" : "star"),
                .init(id: "edit-alias", title: LauncherText.editAlias, systemImage: "text.cursor"),
                .init(id: "hide-result", title: LauncherText.hide, systemImage: "eye.slash")
            ])
            let root = LauncherActionsContent(state: state) { [weak self] id in self?.choose(id) }
            let hosting = LauncherActionsHostingView(rootView: root)
            hosting.handleKey = { [weak self] event in
                guard let self else { return false }
                let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
                if modifiers == .command {
                    if event.charactersIgnoringModifiers == "k" { close(restoringFocus: true); return true }
                    if event.charactersIgnoringModifiers == "," { choose("settings"); return true }
                }
                guard modifiers.isEmpty else { return false }
                switch event.keyCode {
                case 123, 53: close(restoringFocus: true)
                case 125: state.move(1)
                case 126: state.move(-1)
                case 36, 76: choose(state.items[state.selection].id)
                case 124: break
                default: return false
                }
                return true
            }
            let size = NSSize(width: 240, height: CGFloat(state.items.count * 36 + 25))
            hosting.frame = NSRect(origin: .zero, size: size)
            let controller = NSViewController()
            controller.view = hosting
            let popover = NSPopover()
            popover.contentViewController = controller
            popover.contentSize = size
            popover.behavior = .transient
            popover.animates = false
            popover.delegate = self
            self.popover = popover
            popover.show(relativeTo: NSRect(x: view.bounds.maxX - 24, y: view.bounds.midY - 12, width: 24, height: 24),
                         of: view, preferredEdge: .maxX)
            hosting.window?.makeKey()
            hosting.window?.makeFirstResponder(hosting)
        }
        private func choose(_ id: String) { chosenAction = id; close(restoringFocus: true) }
        private func close(restoringFocus: Bool) {
            self.restoringFocus = restoringFocus
            popover?.performClose(nil)
        }
        func popoverDidClose(_ notification: Notification) {
            guard let closed = notification.object as? NSPopover, closed === popover else { return }
            popover = nil
            let model = parent.model, id = parent.result.id, action = chosenAction
            let generation = generation, restoringFocus = restoringFocus
            DispatchQueue.main.async {
                model.finishActions(generation: generation, targetID: id, action: action, restoringFocus: restoringFocus)
            }
        }
    }
}

@MainActor
private final class LauncherActionsState: ObservableObject {
    let items: [LauncherItemAction]
    @Published var selection = 0
    init(items: [LauncherItemAction]) { self.items = items }
    func move(_ offset: Int) { selection = min(max(0, selection + offset), items.count - 1) }
}

private struct LauncherActionsContent: View {
    @ObservedObject var state: LauncherActionsState
    let choose: (String) -> Void
    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(state.items.enumerated()), id: \.element.id) { index, item in
                if item.id == "favorite" { Divider().padding(.vertical, 4) }
                Button { choose(item.id) } label: {
                    Label(item.title, systemImage: item.systemImage)
                        .font(PluginTypography.body.font)
                        .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                        .padding(.horizontal, 8)
                        .background {
                            if state.selection == index {
                                RoundedRectangle(cornerRadius: PluginPaletteMetrics.rowCornerRadius, style: .continuous)
                                    .fill(.selection)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { if $0 { state.selection = index } }
                .accessibilityAddTraits(state.selection == index ? .isSelected : [])
            }
        }
        .padding(8)
        .environment(\.locale, PluginRuntimeLocalization.locale)
        .environment(\.layoutDirection, StandaloneCommandPaletteRootView.layoutDirection(for: PluginRuntimeLocalization.locale))
    }
}

private final class LauncherActionsHostingView: NSHostingView<LauncherActionsContent> {
    var handleKey: ((NSEvent) -> Bool)?
    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with event: NSEvent) { if handleKey?(event) != true { super.keyDown(with: event) } }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        handleKey?(event) == true || super.performKeyEquivalent(with: event)
    }
}
