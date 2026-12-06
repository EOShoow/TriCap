import AppKit
import SwiftUI
import TriCapKit

@MainActor
final class ReferenceDotShelfController: NSObject, NSWindowDelegate, NSMenuDelegate {
    private let clipboard: ReferenceClipboard
    private let store: SettingsStore
    private let presentation = ReferenceDotShelfPresentation()
    private let onCopy: (ReferenceClipboard.Selection) -> Bool
    private let onEdit: (ReferenceClipboard.Item.ID?) -> Void
    private let onNotice: (String, Bool) -> Void
    private let isEditorVisible: () -> Bool
    private var panel: ReferenceDotShelfPanel?
    private var preview: NSPanel?
    private var captureBanner: NSPanel?
    private var positioning = false
    private var savePosition: Task<Void, Never>?
    private var settleBump: Task<Void, Never>?
    private var settlePulse: Task<Void, Never>?
    private var bannerDismissTask: Task<Void, Never>?
    private var idleDismissTask: Task<Void, Never>?
    private var fadeGeneration: UInt64 = 0
    private var bannerGeneration: UInt64 = 0
    private var activeInteractionCount = 0

    private var hasActiveInteraction: Bool {
        activeInteractionCount > 0 || presentation.hoveredID != nil || savePosition != nil || isEditorVisible()
    }

    init(clipboard: ReferenceClipboard, store: SettingsStore, onCopy: @escaping (ReferenceClipboard.Selection) -> Bool,
         onEdit: @escaping (ReferenceClipboard.Item.ID?) -> Void,
         onNotice: @escaping (String, Bool) -> Void = { _, _ in },
         isEditorVisible: @escaping () -> Bool = { false }) {
        self.clipboard = clipboard
        self.store = store
        self.onCopy = onCopy
        self.onEdit = onEdit
        self.onNotice = onNotice
        self.isEditorVisible = isEditorVisible
        super.init()
        NotificationCenter.default.addObserver(
            self, selector: #selector(screenParametersChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
        observeItems()
    }

    func showCapture(_ id: ReferenceClipboard.Item.ID) {
        presentation.capture = .init(itemID: id)
        updateShelf(raise: true, forCapture: true)
        playCaptureFeedback(for: id)
        showCaptureBanner(for: id)
        refreshIdleDismiss()
    }

    func setInteractionActive(_ active: Bool) {
        if active {
            activeInteractionCount += 1
            idleDismissTask?.cancel()
            idleDismissTask = nil
            clipboard.noteInteraction()
        } else {
            activeInteractionCount = max(0, activeInteractionCount - 1)
            clipboard.noteInteraction()
            refreshIdleDismiss()
        }
    }

    func refreshIdleDismiss() {
        idleDismissTask?.cancel()
        idleDismissTask = nil
        guard !clipboard.items.isEmpty, !hasActiveInteraction else { return }
        let delay = max(0.5, clipboard.remainingIdleTime())
        idleDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            self.idleDismissTask = nil
            guard !self.clipboard.items.isEmpty else { return }
            if self.hasActiveInteraction {
                self.clipboard.noteInteraction()
                return
            }
            if !self.clipboard.expireIfIdle() {
                self.refreshIdleDismiss()
            }
        }
    }

    private func copyAndReturnFocus(_ selection: ReferenceClipboard.Selection) {
        guard onCopy(selection) else { return }
        if let panel, panel.isKeyWindow {
            // Ordering out releases the nonactivating panel's key focus to the user's app.
            hidePreview()
            panel.orderOut(nil)
            panel.orderFrontRegardless()
        }
        bump()
        refreshIdleDismiss()
    }

    private func bump() {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        settleBump?.cancel()
        if reduceMotion {
            presentation.borderGlow = 0.65
            settleBump = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(320))
                guard !Task.isCancelled, let self else { return }
                self.presentation.borderGlow = 0
            }
            return
        }
        withAnimation(.spring(response: 0.16, dampingFraction: 0.58)) {
            presentation.scale = 1.035
            presentation.borderGlow = 0.65
        }
        settleBump = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(130))
            guard !Task.isCancelled, let self else { return }
            withAnimation(.spring(response: 0.24, dampingFraction: 0.72)) {
                self.presentation.scale = 1
            }
            withAnimation(.easeOut(duration: 0.28)) {
                self.presentation.borderGlow = 0
            }
        }
    }

    private func playCaptureFeedback(for id: ReferenceClipboard.Item.ID) {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        settleBump?.cancel()
        settlePulse?.cancel()

        presentation.pulsingID = id
        presentation.rippleProgress = 0

        if reduceMotion {
            presentation.dotPopScale = 1
            presentation.scale = 1
            presentation.borderGlow = 1
            presentation.badgeFlash = 1
            settlePulse = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(650))
                guard !Task.isCancelled, let self else { return }
                self.presentation.borderGlow = 0
                self.presentation.badgeFlash = 0
                self.presentation.pulsingID = nil
            }
            return
        }

        presentation.dotPopScale = 0.4
        withAnimation(.spring(response: 0.18, dampingFraction: 0.52)) {
            presentation.scale = 1.055
            presentation.dotPopScale = 1.38
            presentation.badgeFlash = 1
        }
        withAnimation(.easeOut(duration: 0.12)) {
            presentation.borderGlow = 1
        }
        withAnimation(.easeOut(duration: 0.55)) {
            presentation.rippleProgress = 1
        }

        settleBump = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(165))
            guard !Task.isCancelled, let self else { return }
            withAnimation(.spring(response: 0.30, dampingFraction: 0.66)) {
                self.presentation.scale = 1
                self.presentation.dotPopScale = 1
            }
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.45)) {
                self.presentation.borderGlow = 0
                self.presentation.badgeFlash = 0
            }
        }

        settlePulse = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(760))
            guard !Task.isCancelled, let self else { return }
            withAnimation(.easeOut(duration: 0.24)) {
                if self.presentation.pulsingID == id {
                    self.presentation.pulsingID = nil
                }
            }
        }
    }

    private func resetPresentation() {
        settleBump?.cancel()
        settleBump = nil
        settlePulse?.cancel()
        settlePulse = nil
        presentation.scale = 1
        presentation.dotPopScale = 1
        presentation.rippleProgress = 0
        presentation.borderGlow = 0
        presentation.badgeFlash = 0
        presentation.pulsingID = nil
    }

    private func observeItems() {
        withObservationTracking {
            _ = clipboard.items.count
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.observeItems()
                self?.updateShelf()
            }
        }
    }

    private func updateShelf(raise: Bool = false, forCapture: Bool = false) {
        guard !clipboard.items.isEmpty else {
            idleDismissTask?.cancel()
            idleDismissTask = nil
            hidePreview()
            hideCaptureBanner(animated: false)
            fadeOutShelf()
            return
        }
        fadeGeneration &+= 1
        let size = ReferenceDotShelfLayout(count: clipboard.items.count).windowSize
        let panel = panel ?? makePanel(size: size)
        let wasVisible = panel.isVisible
        if !wasVisible || (panel.frame.size != size && savePosition == nil) {
            movePanel(panel, to: shelfFrame(size: size))
        }
        if let id = presentation.hoveredID, !clipboard.items.contains(where: { $0.id == id }) {
            hidePreview()
        }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !wasVisible {
            if reduceMotion {
                panel.alphaValue = 1
                panel.orderFrontRegardless()
            } else {
                panel.alphaValue = 0
                if !forCapture { presentation.scale = 0.94 }
                panel.orderFrontRegardless()
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.18
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    panel.animator().alphaValue = 1
                }
                if !forCapture {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.74)) {
                        presentation.scale = 1
                    }
                }
            }
        } else {
            if panel.alphaValue < 1 {
                if reduceMotion {
                    panel.alphaValue = 1
                } else {
                    NSAnimationContext.runAnimationGroup { ctx in
                        ctx.duration = 0.12
                        panel.animator().alphaValue = 1
                    }
                }
            }
            if raise { panel.orderFrontRegardless() }
        }
        refreshIdleDismiss()
    }

    private func fadeOutShelf() {
        fadeGeneration &+= 1
        let gen = fadeGeneration
        guard let panel, panel.isVisible else {
            panel?.orderOut(nil)
            panel?.alphaValue = 1
            resetPresentation()
            return
        }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panel.orderOut(nil)
            panel.alphaValue = 1
            resetPresentation()
            return
        }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.26
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.fadeGeneration == gen, self.clipboard.items.isEmpty else { return }
                panel.orderOut(nil)
                panel.alphaValue = 1
                self.resetPresentation()
            }
        })
    }

    private func makePanel(size: CGSize) -> ReferenceDotShelfPanel {
        let panel = ReferenceDotShelfPanel(frame: shelfFrame(size: size))
        let hosting = FirstMouseHostingView(rootView: ReferenceDotShelfView(
            clipboard: clipboard, presentation: presentation,
            onCopy: { [weak self] selection in self?.copyAndReturnFocus(selection) }, onEdit: onEdit,
            onHover: { [weak self] id, source, inside in self?.hover(id, source: source, inside: inside) },
            onNotice: onNotice,
            onMove: { [weak self] in self?.beginMoving() },
            onInteractionChange: { [weak self] active in self?.setInteractionActive(active) },
            positionMenu: { [weak self] in self?.makePositionMenu() }
        ))
        hosting.positionMenu = { [weak self] in self?.makePositionMenu() }
        hosting.sizingOptions = []
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting
        panel.delegate = self
        panel.onEscape = { [weak self] in self?.clipboard.clearSelection() }
        panel.onDelete = { [weak self] in self?.clipboard.removeSelectionOrLast() }
        panel.onCopy = { [weak self] in
            guard let self, let selection = self.clipboard.selection else { return }
            self.copyAndReturnFocus(selection)
        }
        self.panel = panel
        return panel
    }

    private func shelfFrame(size: CGSize) -> CGRect {
        let screens = NSScreen.screens
        let cursorScreen = screens.first { $0.frame.contains(NSEvent.mouseLocation) }
        let currentScreen = panel?.isVisible == true ? panel?.screen : nil
        return store.settings.referenceShelfPlacement.frame(
            size: size, screens: screens.map(geometry), preferred: (currentScreen ?? cursorScreen ?? NSScreen.main).map(geometry)
        )
    }

    private func geometry(_ screen: NSScreen) -> ReferenceShelfPlacement.Screen {
        .init(frame: screen.frame, visibleFrame: screen.visibleFrame)
    }

    private func movePanel(_ panel: NSPanel, to frame: CGRect, animated: Bool = false) {
        guard panel.frame != frame else { return }
        hidePreview()
        hideCaptureBanner(animated: false)
        positioning = true
        panel.setFrame(frame, display: true, animate: animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        panel.invalidateShadow()
        positioning = false
    }

    @objc private func screenParametersChanged() {
        guard let panel, panel.isVisible else { return }
        movePanel(panel, to: shelfFrame(size: panel.frame.size))
    }

    func placementChanged() {
        let wasMoving = savePosition != nil
        savePosition?.cancel()
        savePosition = nil
        if wasMoving {
            clipboard.noteInteraction()
        }
        guard let panel, panel.isVisible else {
            if wasMoving { refreshIdleDismiss() }
            return
        }
        let size = ReferenceDotShelfLayout(count: clipboard.items.count).windowSize
        movePanel(panel, to: shelfFrame(size: size), animated: store.settings.referenceShelfPlacement.anchor == nil)
        if wasMoving { refreshIdleDismiss() }
    }

    func windowWillMove(_ notification: Notification) { beginMoving() }

    private func beginMoving() {
        guard !positioning, savePosition == nil, let panel else { return }
        trackWindowMove(from: panel.frame.origin)
    }

    func windowDidMove(_ notification: Notification) {
        guard !positioning, savePosition == nil, NSEvent.pressedMouseButtons & 1 != 0 else { return }
        trackWindowMove(from: nil)
    }

    private func trackWindowMove(from origin: CGPoint?) {
        hidePreview()
        hideCaptureBanner(animated: false)
        idleDismissTask?.cancel()
        idleDismissTask = nil
        clipboard.noteInteraction()
        savePosition = Task { [weak self] in
            // The window server owns the drag and may not deliver a mouse-up to the shelf.
            repeat {
                try? await Task.sleep(for: .milliseconds(80))
                guard !Task.isCancelled else { return }
            } while NSEvent.pressedMouseButtons & 1 != 0
            guard let self else { return }
            self.savePosition = nil
            if let panel = self.panel, panel.isVisible, panel.frame.origin != origin,
               let screen = panel.screen {
                let placement = self.store.settings.referenceShelfPlacement.afterDrag(frame: panel.frame, on: self.geometry(screen))
                self.store.settings.referenceShelfPlacement = placement
            }
            self.clipboard.noteInteraction()
            self.updateShelf()
        }
    }

    private func makePositionMenu() -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self
        let placement = store.settings.referenceShelfPlacement
        for (corner, title) in [(ReferenceShelfCorner.topRight, "停靠到右上角"), (.topLeft, "停靠到左上角"),
                                (.bottomRight, "停靠到右下角"), (.bottomLeft, "停靠到左下角")] {
            let item = menu.addItem(withTitle: title, action: #selector(dockFromMenu), keyEquivalent: "")
            item.target = self
            item.representedObject = corner.rawValue
            item.state = placement.anchor == nil && placement.corner == corner ? .on : .off
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "恢复默认位置", action: #selector(resetPosition), keyEquivalent: "").target = self
        return menu
    }

    @objc private func dockFromMenu(_ item: NSMenuItem) {
        guard let raw = item.representedObject as? String, let corner = ReferenceShelfCorner(rawValue: raw) else { return }
        dock(to: corner)
    }

    @objc private func resetPosition() { dock(to: .topRight) }

    private func dock(to corner: ReferenceShelfCorner) {
        let position = ReferenceShelfPlacement(corner: corner)
        if position == store.settings.referenceShelfPlacement { placementChanged() }
        else { store.settings.referenceShelfPlacement = position }
    }

    private func hover(_ id: ReferenceClipboard.Item.ID, source: NSView, inside: Bool) {
        if !inside {
            if presentation.hoveredID == id { hidePreview() }
            return
        }
        guard let panel, panel.isVisible, source.window === panel,
              let screen = panel.screen, let item = clipboard.items.first(where: { $0.id == id }) else { return }
        hideCaptureBanner(animated: false)
        presentation.hoveredID = id
        idleDismissTask?.cancel()
        idleDismissTask = nil
        clipboard.noteInteraction()
        let size = ReferenceDotPreview.size
        let dot = panel.convertToScreen(source.convert(source.bounds, to: nil))
        let visible = screen.visibleFrame
        let below = panel.frame.minY - size.height - 2
        let y = below >= visible.minY ? below : panel.frame.maxY + 2
        let frame = ReferenceShelfPlacement.clamped(CGRect(x: dot.midX - size.width / 2, y: y,
                                                            width: size.width, height: size.height), to: visible)
        let preview = preview ?? makePreview()
        let root = ReferenceDotPreview(item: item)
        if let hosting = preview.contentView as? NSHostingView<ReferenceDotPreview> {
            hosting.rootView = root
        } else {
            preview.contentView = NSHostingView(rootView: root)
        }
        preview.setFrame(frame, display: true)
        if preview.parent == nil { panel.addChildWindow(preview, ordered: .above) }
        preview.orderFrontRegardless()
    }

    private func makePreview() -> NSPanel {
        let preview = NSPanel(contentRect: CGRect(origin: .zero, size: ReferenceDotPreview.size),
                              styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        preview.isFloatingPanel = true
        preview.level = .floating
        preview.isOpaque = false
        preview.backgroundColor = .clear
        preview.hasShadow = true
        preview.hidesOnDeactivate = false
        preview.ignoresMouseEvents = true
        preview.animationBehavior = .none
        preview.isReleasedWhenClosed = false
        self.preview = preview
        return preview
    }

    func menuWillOpen(_ menu: NSMenu) { setInteractionActive(true) }

    func menuDidClose(_ menu: NSMenu) { setInteractionActive(false) }

    private func hidePreview() {
        let wasHovering = presentation.hoveredID != nil
        presentation.hoveredID = nil
        if wasHovering {
            clipboard.noteInteraction()
            refreshIdleDismiss()
        }
        guard let preview else { return }
        preview.parent?.removeChildWindow(preview)
        preview.orderOut(nil)
    }

    private func showCaptureBanner(for id: ReferenceClipboard.Item.ID) {
        guard presentation.hoveredID == nil,
              let panel, panel.isVisible,
              let screen = panel.screen,
              let item = clipboard.items.first(where: { $0.id == id }) else { return }

        bannerDismissTask?.cancel()
        bannerDismissTask = nil
        bannerGeneration &+= 1
        let gen = bannerGeneration

        let size = ReferenceCaptureBannerView.size
        let visible = screen.visibleFrame
        let below = panel.frame.minY - size.height - 2
        let y = below >= visible.minY ? below : panel.frame.maxY + 2
        let frame = ReferenceShelfPlacement.clamped(
            CGRect(x: panel.frame.midX - size.width / 2, y: y, width: size.width, height: size.height),
            to: visible
        )

        let banner = captureBanner ?? makeCaptureBanner()
        let root = ReferenceCaptureBannerView(title: item.title, count: clipboard.items.count)
        if let hosting = banner.contentView as? NSHostingView<ReferenceCaptureBannerView> {
            hosting.rootView = root
        } else {
            banner.contentView = NSHostingView(rootView: root)
        }
        let wasVisible = banner.isVisible
        banner.setFrame(frame, display: true)
        if banner.parent == nil { panel.addChildWindow(banner, ordered: .above) }

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !wasVisible && !reduceMotion {
            banner.alphaValue = 0
            banner.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.14
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                banner.animator().alphaValue = 1
            }
        } else {
            banner.alphaValue = 1
            banner.orderFrontRegardless()
        }

        bannerDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1250))
            guard !Task.isCancelled, let self, self.bannerGeneration == gen else { return }
            self.hideCaptureBanner(animated: true)
        }
    }

    private func makeCaptureBanner() -> NSPanel {
        let banner = NSPanel(contentRect: CGRect(origin: .zero, size: ReferenceCaptureBannerView.size),
                             styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        banner.isFloatingPanel = true
        banner.level = .floating
        banner.isOpaque = false
        banner.backgroundColor = .clear
        banner.hasShadow = true
        banner.hidesOnDeactivate = false
        banner.ignoresMouseEvents = true
        banner.animationBehavior = .none
        banner.isReleasedWhenClosed = false
        self.captureBanner = banner
        return banner
    }

    private func hideCaptureBanner(animated: Bool) {
        bannerDismissTask?.cancel()
        bannerDismissTask = nil
        bannerGeneration &+= 1
        let gen = bannerGeneration
        guard let banner = captureBanner else { return }
        if !animated || !banner.isVisible || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            banner.parent?.removeChildWindow(banner)
            banner.orderOut(nil)
            banner.alphaValue = 1
            return
        }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.24
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            banner.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.bannerGeneration == gen else { return }
                banner.parent?.removeChildWindow(banner)
                banner.orderOut(nil)
                banner.alphaValue = 1
            }
        })
    }

}

@MainActor
private final class ReferenceDotShelfPanel: NSPanel {
    var onEscape: () -> Void = {}
    var onDelete: () -> Void = {}
    var onCopy: () -> Void = {}

    init(frame: CGRect) {
        super.init(contentRect: frame, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .floating
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if isKeyWindow, modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "c" {
            onCopy()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) { onEscape() }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: onEscape()
        case 51, 117: onDelete()
        default: super.keyDown(with: event)
        }
    }
}

private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    var positionMenu: () -> NSMenu? = { nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func menu(for event: NSEvent) -> NSMenu? { positionMenu() ?? super.menu(for: event) }
}
