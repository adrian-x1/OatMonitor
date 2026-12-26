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
        let height = min(size.height, max(0, top - visible.minY - 3))
        let y = top - height
        return NSRect(x: x.rounded(), y: y.rounded(), width: size.width, height: height)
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

struct OutsideDismissRecord: Equatable {
    let eventNumber: Int
    let location: NSPoint
    let timestamp: TimeInterval
}

/// Prevent a menu bar click that was already observed by the outside-click
/// monitor (e.g. on a secondary display mirror or non-activating panel) from
/// immediately reopening the panel on the forwarded status button action.
struct PanelToggleGuard {
    private var lastOutsideDismiss: OutsideDismissRecord?
    let window: TimeInterval
    let radius: CGFloat

    init(window: TimeInterval = 0.20, radius: CGFloat = 6) {
        self.window = window
        self.radius = radius
    }

    mutating func recordOutsideDismiss(eventNumber: Int, location: NSPoint, at timestamp: TimeInterval) {
        lastOutsideDismiss = OutsideDismissRecord(eventNumber: eventNumber, location: location, timestamp: timestamp)
    }

    mutating func shouldSuppressToggle(eventNumber: Int, location: NSPoint?, at timestamp: TimeInterval) -> Bool {
        defer { lastOutsideDismiss = nil }
        guard let record = lastOutsideDismiss else { return false }
        if eventNumber > 0 && record.eventNumber == eventNumber {
            return true
        }
        guard let location else { return false }
        let elapsed = timestamp - record.timestamp
        let distance = hypot(location.x - record.location.x, location.y - record.location.y)
        return elapsed >= 0 && elapsed <= window && distance <= radius
    }
}

struct PanelAutoDismissPolicy {
    static func shouldDismissOnAppActivation(
        frontProcessID: pid_t?,
        currentProcessID: pid_t,
        isSuppressed: Bool
    ) -> Bool {
        if isSuppressed { return false }
        return frontProcessID != currentProcessID
    }

    static func shouldDismissOnOutsideMouseDown(isSuppressed: Bool) -> Bool {
        !isSuppressed
    }
}

enum PanelShortcut: Equatable {
    case escape
    case memory
    case cpu
    case gpu
    case fans
    case power
    case keyboardClean
    case keepAwake
    case toggleChart
    case toggleTheme
    case closeWindow
    case quitApp

    static func match(keyCode: UInt16, charactersIgnoringModifiers: String?, modifiers: NSEvent.ModifierFlags) -> PanelShortcut? {
        let clean = modifiers.intersection([.command, .option, .control, .shift])
        if keyCode == 53 && clean.isEmpty { return .escape }
        let key = charactersIgnoringModifiers?.lowercased()
        if clean == .command {
            switch key {
            case "w": return .closeWindow
            case "q": return .quitApp
            default: return nil
            }
        }
        guard clean.isEmpty else { return nil }
        switch key {
        case "1": return .memory
        case "2": return .cpu
        case "3": return .gpu
        case "f": return .fans
        case "b": return .power
        case "k": return .keyboardClean
        case "a": return .keepAwake
        case "v": return .toggleChart
        case "t": return .toggleTheme
        default: return nil
        }
    }
}

@MainActor
final class PanelKeyCoordinator {
    var onHeight: ((CGFloat) -> Void)?
    var onShortcut: ((PanelShortcut) -> Bool)?
}

private final class PanelContent: NSHostingView<MenuPanel> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class StatusPanel: NSPanel {
    private static let beginMenuTracking = Notification.Name("com.apple.HIToolbox.beginMenuTrackingNotification")
    nonisolated private static let endMenuTracking = Notification.Name("com.apple.HIToolbox.endMenuTrackingNotification")

    nonisolated(unsafe) private var monitors: [Any] = []
    private weak var statusButton: NSStatusBarButton?
    private var onDismiss: ((StatusPanel, OutsideDismissRecord?) -> Void)?
    private let keyCoordinator: PanelKeyCoordinator
    private let shouldSuppressAutoDismiss: () -> Bool
    private let targetFrame: NSRect
    private var outsideDismissRecord: OutsideDismissRecord?
    private var isClosing = false
    private var isTrackingMenu = false
    nonisolated(unsafe) private var didBeginMenuTracking = false
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(frame: NSRect, button: NSStatusBarButton, dark: Bool, content: MenuPanel,
         keyCoordinator: PanelKeyCoordinator? = nil,
         shouldSuppressAutoDismiss: @escaping () -> Bool = { false },
         dismiss: @escaping (StatusPanel, OutsideDismissRecord?) -> Void) {
        self.keyCoordinator = keyCoordinator ?? PanelKeyCoordinator()
        self.shouldSuppressAutoDismiss = shouldSuppressAutoDismiss
        self.targetFrame = frame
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
        self.keyCoordinator.onHeight = { [weak self] height in
            DispatchQueue.main.async { self?.resizeKeepingTop(height) }
        }
        setAccessibilityLabel("糯米监视器菜单")
    }

    deinit {
        for token in monitors { NSEvent.removeMonitor(token) }
        if didBeginMenuTracking {
            DistributedNotificationCenter.default().post(name: Self.endMenuTracking, object: nil)
        }
    }

    private func resizeKeepingTop(_ height: CGFloat) {
        guard !isClosing, let screen else { return }
        var next = targetFrame
        next.size.height = min(ceil(height), targetFrame.maxY - screen.visibleFrame.minY - 3)
        next.origin.y = targetFrame.maxY - next.height
        guard frame != next else { return }
        setFrame(next, display: true)
        invalidateShadow()
    }

    func present() {
        guard !isClosing, !didBeginMenuTracking else { return }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !reduceMotion {
            alphaValue = 0
        }
        makeKeyAndOrderFront(nil)
        invalidateShadow()
        guard isVisible else { dismiss(animated: false); return }

        didBeginMenuTracking = true
        DistributedNotificationCenter.default().post(name: Self.beginMenuTracking, object: nil)

        if !reduceMotion {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.16
                context.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
                animator().alphaValue = 1
            }
        }

        let mouse: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let token = NSEvent.addLocalMonitorForEvents(matching: [mouse, .leftMouseUp, .keyDown], handler: { [weak self] event in
            guard let self else { return event }
            if event.type == .keyDown {
                guard !self.isTrackingMenu, event.window === self,
                      let shortcut = PanelShortcut.match(
                        keyCode: event.keyCode,
                        charactersIgnoringModifiers: event.charactersIgnoringModifiers,
                        modifiers: event.modifierFlags
                      ) else { return event }
                switch shortcut {
                case .closeWindow:
                    self.dismiss(animated: true)
                    return nil
                case .quitApp:
                    NSApp.terminate(nil)
                    return nil
                case .escape:
                    if self.keyCoordinator.onShortcut?(.escape) != true { self.dismiss(animated: true) }
                    return nil
                default:
                    return self.keyCoordinator.onShortcut?(shortcut) == true ? nil : event
                }
            } else if event.type == .leftMouseUp {
                if event.window === self.statusButton?.window {
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.isVisible, !self.isClosing else { return }
                        self.statusButton?.highlight(true)
                    }
                }
            } else if event.window !== self && event.window?.parent !== self && event.window !== self.statusButton?.window {
                self.outsideMouseDown(event)
            }
            return event
        }) { monitors.append(token) }

        if let token = NSEvent.addGlobalMonitorForEvents(matching: mouse, handler: { [weak self] event in
            guard let self else { return }
            if self.isInsideStatusButton(NSEvent.mouseLocation) { return }
            self.outsideMouseDown(event)
        }) { monitors.append(token) }

        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(dismissImmediately(_:)), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        workspace.addObserver(self, selector: #selector(activated(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(dismissImmediately(_:)),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    private func isInsideStatusButton(_ point: NSPoint) -> Bool {
        guard let button = statusButton, let window = button.window else { return false }
        let rect = window.convertToScreen(button.convert(button.bounds, to: nil))
        return rect.contains(point)
    }

    private func outsideMouseDown(_ event: NSEvent) {
        guard !isTrackingMenu,
              PanelAutoDismissPolicy.shouldDismissOnOutsideMouseDown(isSuppressed: shouldSuppressAutoDismiss()) else { return }
        if event.type == .leftMouseDown {
            outsideDismissRecord = OutsideDismissRecord(
                eventNumber: event.eventNumber,
                location: NSEvent.mouseLocation,
                timestamp: ProcessInfo.processInfo.systemUptime
            )
        }
        dismiss(animated: true)
    }

    func presentContextMenu(_ menu: NSMenu, below anchor: NSView?) {
        guard !isClosing else { return }
        isTrackingMenu = true
        defer { isTrackingMenu = false }
        if let anchor, anchor.window === self {
            let origin = NSPoint(x: 0, y: anchor.isFlipped ? anchor.bounds.maxY + 4 : -4)
            menu.popUp(positioning: nil, at: origin, in: anchor)
        } else if let view = contentView {
            let local = view.convert(convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
            menu.popUp(positioning: nil, at: local, in: view)
        }
    }

    @objc private func activated(_ notification: Notification) {
        let front = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        if PanelAutoDismissPolicy.shouldDismissOnAppActivation(
            frontProcessID: front?.processIdentifier,
            currentProcessID: getpid(),
            isSuppressed: shouldSuppressAutoDismiss()
        ) {
            dismiss(animated: true)
        }
    }

    @objc private func dismissImmediately(_ note: Notification) { dismiss(animated: false) }

    override func cancelOperation(_ sender: Any?) {
        if keyCoordinator.onShortcut?(.escape) != true { dismiss(animated: true) }
    }

    func dismiss(animated: Bool = true) {
        guard !isClosing else { return }
        isClosing = true
        let callback = onDismiss
        onDismiss = nil
        keyCoordinator.onShortcut = nil
        keyCoordinator.onHeight = nil
        for token in monitors { NSEvent.removeMonitor(token) }
        monitors.removeAll()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
        if didBeginMenuTracking {
            didBeginMenuTracking = false
            DistributedNotificationCenter.default().post(name: Self.endMenuTracking, object: nil)
        }
        let record = outsideDismissRecord
        outsideDismissRecord = nil
        callback?(self, record)

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        guard animated && !reduceMotion && isVisible else {
            super.close()
            contentView = nil
            return
        }
        var end = frame
        end.origin.y += 4
        ignoresMouseEvents = true
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.12
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0, 1, 1)
            animator().alphaValue = 0
            animator().setFrame(end, display: true)
        }, completionHandler: { [self] in
            Task { @MainActor [self] in
                self.finishClose()
            }
        })
    }

    private func finishClose() {
        super.close()
        contentView = nil
    }

    override func close() {
        dismiss(animated: false)
    }
}
