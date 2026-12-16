import AppKit
import SwiftUI

/// Only resolve the anchor at the moment of opening. On machines with
/// separate Spaces the system can subsequently move the status button.
struct PanelPlacement {
    let screen: NSRect
    let visible: NSRect

    func frame(for size: NSSize, button: NSRect, click: NSPoint) -> NSRect {
        let sameScreen = screen.contains(NSPoint(x: button.midX, y: button.midY))
        // An overflow menu can report the original slot instead of the
        // actual item. Prefer the click in that case.
        let aligned = sameScreen && (button.minX...button.maxX).contains(click.x)
        let center = aligned ? button.midX : click.x
        let barBottom = sameScreen ? button.minY : screen.maxY - button.height
        let top = min(visible.maxY, barBottom) - 5
        let x = min(max(visible.minX + 6, center - size.width / 2), visible.maxX - size.width - 6)
        let y = max(visible.minY + 3, top - size.height)
        return NSRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height)
    }

    static func resolve(button: NSRect, click: NSPoint?, size: NSSize) -> NSRect? {
        let center = NSPoint(x: button.midX, y: button.midY)
        let point = click ?? center
        let screens = NSScreen.screens
        guard let display = screens.first(where: { $0.frame.contains(point) })
                ?? screens.first(where: { $0.frame.contains(center) }) else { return nil }
        return Self(screen: display.frame, visible: display.visibleFrame)
            .frame(for: size, button: button, click: point)
    }
}

/// A menu bar click may be delivered to the system first, with its matching
/// release forwarded to our button. Only suppress that exact release.
struct PanelClick {
    private var dismissedBy: Int64?

    mutating func recordOutsideDown(_ number: Int64) {
        dismissedBy = number > 0 ? number : nil
    }

    mutating func consumesRelease(_ number: Int64) -> Bool {
        defer { dismissedBy = nil }
        return dismissedBy == number
    }
}

private final class PanelContent: NSHostingView<MenuPanel> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class StatusPanel: NSPanel {
    private var monitors: [Any] = []
    private weak var statusButton: NSStatusBarButton?
    private var onDismiss: ((Int64) -> Void)?
    private var closingClick: Int64 = 0
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(frame: NSRect, button: NSStatusBarButton, dark: Bool, content: MenuPanel, dismiss: @escaping (Int64) -> Void) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        statusButton = button
        onDismiss = dismiss
        isReleasedWhenClosed = false
        isRestorable = false
        hidesOnDeactivate = false
        isMovable = false
        animationBehavior = .none
        level = .statusBar
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle, .transient]
        appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        let host = PanelContent(rootView: content)
        host.sizingOptions = []
        host.wantsLayer = true
        host.layer?.cornerRadius = MenuPanel.cornerRadius
        host.layer?.cornerCurve = .continuous
        host.layer?.masksToBounds = true
        contentView = host
        setFrame(frame, display: false)
        setAccessibilityLabel("糯米监视器菜单")
    }

    func present() {
        makeKeyAndOrderFront(nil)
        invalidateShadow()
        guard isVisible else { close(); return }
        // Local events cover our other windows. Global mouse events cover
        // the desktop and other apps, including those already in front.
        let mouse: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let token = NSEvent.addLocalMonitorForEvents(matching: [mouse, .keyDown], handler: { [weak self] event in
            guard let self else { return event }
            if event.type == .keyDown {
                if event.keyCode == 53 { close(); return nil }
            } else if event.window !== self && event.window !== statusButton?.window {
                outsideMouseDown(event)
            }
            return event
        }) { monitors.append(token) }
        if let token = NSEvent.addGlobalMonitorForEvents(matching: mouse, handler: { [weak self] event in
            self?.outsideMouseDown(event)
        }) { monitors.append(token) }

        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(dismiss(_:)), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        workspace.addObserver(self, selector: #selector(activated(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(dismiss(_:)),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    private func outsideMouseDown(_ event: NSEvent) {
        if event.type == .leftMouseDown {
            closingClick = event.cgEvent?.getIntegerValueField(.mouseEventNumber) ?? 0
            // Some synthetic clicks carry no event ID. A click on the
            // visible button still has its own toggle action.
            if closingClick == 0, let button = statusButton?.window?.frame,
               button.contains(NSEvent.mouseLocation) { return }
        }
        close()
    }

    @objc private func activated(_ notification: Notification) {
        let front = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        if front?.processIdentifier != getpid() { close() }
    }

    @objc private func dismiss(_ note: Notification) { close() }
    override func cancelOperation(_ sender: Any?) { close() }

    override func close() {
        guard let callback = onDismiss else { return }
        onDismiss = nil
        for token in monitors { NSEvent.removeMonitor(token) }
        monitors.removeAll()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self, name: NSApplication.didChangeScreenParametersNotification, object: nil)
        super.close()
        contentView = nil
        callback(closingClick)
    }
}
