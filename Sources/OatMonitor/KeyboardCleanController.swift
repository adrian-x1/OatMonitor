import AppKit
import ApplicationServices
import CoreGraphics
import SwiftUI

enum KeyboardCleanWatchdogAction: Equatable {
    case ok
    case reArm
    case surrender
}

/// Pure watchdog state machine (modeled after antonyshakirov/hop's TapWatchdog):
/// if macOS disables the event tap, try re-enabling once; if it stays disabled
/// on the next tick, surrender and unlock so the overlay never masks a live keyboard.
struct KeyboardCleanWatchdog {
    private(set) var reArmedLastTick = false

    mutating func evaluate(tapEnabled: Bool) -> KeyboardCleanWatchdogAction {
        if tapEnabled {
            reArmedLastTick = false
            return .ok
        }
        if !reArmedLastTick {
            reArmedLastTick = true
            return .reArm
        }
        return .surrender
    }

    mutating func reset() {
        reArmedLastTick = false
    }
}

/// Tracks the emergency unlock chord (Esc + Shift held together) so resting a cloth
/// on a single key never unlocks cleaning mode accidentally.
struct UnlockChordTracker {
    let holdDuration: TimeInterval
    private(set) var escapeDown = false
    private(set) var shiftDown = false
    private(set) var startedAt: Date?

    enum Update: Equatable {
        case idle
        case holding(since: Date)
        case unlocked
    }

    init(holdDuration: TimeInterval = KeyboardCleanController.unlockHoldSeconds) {
        self.holdDuration = holdDuration
    }

    mutating func handle(escape: Bool?, shift: Bool, now: Date) -> Update {
        if let escape { escapeDown = escape }
        shiftDown = shift
        guard escapeDown, shiftDown else {
            startedAt = nil
            return .idle
        }
        if let start = startedAt {
            if now.timeIntervalSince(start) >= holdDuration {
                reset()
                return .unlocked
            }
            return .holding(since: start)
        }
        startedAt = now
        return .holding(since: now)
    }

    mutating func reset() {
        escapeDown = false
        shiftDown = false
        startedAt = nil
    }
}

/// Keyboard cleaning mode modeled after antonyshakirov/hop's KeyboardLockController
/// and huseyinaslim/macos-keyboardblocker:
/// - Swallows keyDown, keyUp, flagsChanged and NX_SYSDEFINED (media/brightness/volume keys)
///   via a session CGEventTap while keeping mouse and trackpad active.
/// - Verifies real suppression with a harmless self-probe before raising the overlay so
///   a stale ad-hoc Accessibility grant never produces a fake lock.
/// - Unlocks immediately on mouse click, 3-second Esc+Shift hold, sleep/lock, or app exit.
@MainActor
final class KeyboardCleanController: ObservableObject {
    nonisolated static let unlockHoldSeconds: TimeInterval = 3.0
    nonisolated static let accessibilitySettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    )!

    @Published private(set) var isLocked = false
    @Published private(set) var isVerifying = false
    @Published private(set) var swallowedCount = 0
    @Published private(set) var chordSince: Date?

    var chordHeld: Bool { chordSince != nil }

    var onLockChange: ((Bool) -> Void)?
    var onPermissionNeeded: ((_ stale: Bool) -> Void)?
    var onFailure: ((String) -> Void)?

    // Test seams
    var isTrusted: () -> Bool = { AXIsProcessTrusted() }
    var requestTrust: () -> Void = {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }
    var installTapHook: (() -> Bool)?
    var removeTapHook: (() -> Void)?
    var isTapEnabledHook: (() -> Bool)?
    var reenableTapHook: (() -> Void)?
    var proofHook: ((@escaping (Bool) -> Void) -> Void)?
    var presentOverlayHook: (() -> Void)?
    var dismissOverlayHook: (() -> Void)?

    nonisolated(unsafe) private var eventTap: CFMachPort?
    nonisolated(unsafe) private var runLoopSource: CFRunLoopSource?
    nonisolated(unsafe) private var verifyTap: CFMachPort?
    nonisolated(unsafe) private var verifySource: CFRunLoopSource?

    private var watchdog = KeyboardCleanWatchdog()
    private var chordTracker = UnlockChordTracker()
    private var watchdogTimer: Timer?
    private var chordTimer: Timer?
    private var probeTimer: Timer?
    private var probeSeenByTap = false
    private var probeSeenDownstream = false
    private var probeCompletion: ((Bool) -> Void)?
    private var overlays: [NSWindow] = []
    private var appBeforeLock: NSRunningApplication?

    // Harmless unused NX_SYSDEFINED subtype ("NM") for self-probing tap suppression.
    private static let probeSubtype: Int16 = 0x4E4D
    private static let probeDeadline: TimeInterval = 0.30
    private static let probeGrace: TimeInterval = 0.06

    deinit {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        if let vTap = verifyTap {
            CGEvent.tapEnable(tap: vTap, enable: false)
            CFMachPortInvalidate(vTap)
        }
        if let vSource = verifySource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), vSource, .commonModes)
        }
    }

    func toggle() {
        if isLocked {
            unlock()
        } else {
            lock()
        }
    }

    func lock(completion: ((Bool) -> Void)? = nil) {
        guard !isLocked, !isVerifying else {
            completion?(false)
            return
        }
        guard isTrusted() else {
            requestTrust()
            onPermissionNeeded?(false)
            completion?(false)
            return
        }
        isVerifying = true
        let installed = installTapHook?() ?? installTap()
        guard installed else {
            isVerifying = false
            onPermissionNeeded?(true)
            completion?(false)
            return
        }
        proveLock(attempts: 3) { [weak self] proven in
            guard let self else { return }
            self.isVerifying = false
            guard proven else {
                self.teardownTap()
                self.onPermissionNeeded?(true)
                completion?(false)
                return
            }
            self.swallowedCount = 0
            self.watchdog.reset()
            self.chordTracker.reset()
            self.chordSince = nil
            self.isLocked = true
            self.onLockChange?(true)
            self.showOverlays()
            self.startWatchdog()
            completion?(true)
        }
    }

    func unlock() {
        cancelProbe()
        guard isLocked || isVerifying || eventTap != nil || !overlays.isEmpty else { return }
        let wasLocked = isLocked
        // Restore keyboard input and dismiss covers first for zero perceived lag.
        teardownTap()
        hideOverlays()
        if wasLocked && presentOverlayHook == nil {
            restoreFocusAfterLock()
        }
        watchdogTimer?.invalidate()
        watchdogTimer = nil
        watchdog.reset()
        cancelChord()
        isVerifying = false
        isLocked = false
        if wasLocked {
            onLockChange?(false)
        }
    }

    func refreshOverlayAppearance(dark: Bool) {
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        for window in overlays {
            window.appearance = appearance
        }
    }

    static func openAccessibilitySettings() {
        NSWorkspace.shared.open(accessibilitySettingsURL)
    }

    // MARK: - Watchdog

    private func startWatchdog() {
        watchdogTimer?.invalidate()
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.watchdogTick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        watchdogTimer = timer
    }

    func watchdogTick() {
        guard isLocked else { return }
        let live = isTapEnabledHook?() ?? eventTap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false
        switch watchdog.evaluate(tapEnabled: live) {
        case .ok:
            break
        case .reArm:
            reenableTap()
        case .surrender:
            unlock()
            onFailure?("系统已停用键盘拦截，已自动退出键盘清洁模式。")
        }
    }

    // MARK: - Event Tap

    private func installTap() -> Bool {
        let mask: CGEventMask =
            (1 << CGEventType.keyDown.rawValue)
            | (1 << CGEventType.keyUp.rawValue)
            | (1 << CGEventType.flagsChanged.rawValue)
            | (1 << 14) // NX_SYSDEFINED (brightness, volume, media & function keys)

        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let userInfo {
                    let controller = Unmanaged<KeyboardCleanController>
                        .fromOpaque(userInfo).takeUnretainedValue()
                    MainActor.assumeIsolated { controller.reenableTap() }
                }
                return Unmanaged.passUnretained(event)
            }
            guard let userInfo else { return nil }
            let controller = Unmanaged<KeyboardCleanController>
                .fromOpaque(userInfo).takeUnretainedValue()

            if type.rawValue == 14 {
                MainActor.assumeIsolated { controller.handleSystemDefined(event) }
                return nil
            }
            if type == .keyDown || type == .keyUp || type == .flagsChanged {
                let shift = event.flags.contains(.maskShift)
                let keycode = event.getIntegerValueField(.keyboardEventKeycode)
                let isEscape = (type == .keyDown || type == .keyUp) && keycode == 53
                let isKeyDown = type == .keyDown && event.getIntegerValueField(.keyboardEventAutorepeat) == 0
                MainActor.assumeIsolated {
                    if controller.isLocked && isKeyDown {
                        controller.swallowedCount += 1
                    }
                    controller.handleChord(escape: isEscape ? (type == .keyDown) : nil, shift: shift)
                }
            }
            return nil
        }

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        eventTap = tap
        runLoopSource = source
        return true
    }

    private func reenableTap() {
        if let hook = reenableTapHook {
            hook()
            return
        }
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: true)
        }
    }

    private func teardownTap() {
        if let hook = removeTapHook {
            hook()
        }
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        eventTap = nil
        runLoopSource = nil
    }

    // MARK: - Suppression Self-Probe

    private func proveLock(attempts: Int, done: @escaping (Bool) -> Void) {
        let measure = proofHook ?? { [weak self] callback in self?.verifySuppression(callback) }
        measure { [weak self] proven in
            guard let self else { return }
            guard self.isVerifying else { done(false); return }
            if proven || attempts <= 1 {
                done(proven)
                return
            }
            self.proveLock(attempts: attempts - 1, done: done)
        }
    }

    private func verifySuppression(_ done: @escaping (Bool) -> Void) {
        probeSeenByTap = false
        probeSeenDownstream = false
        probeCompletion = done
        installVerifyTap()
        postProbe()
        scheduleProbeDecision(after: Self.probeDeadline)
    }

    private func handleSystemDefined(_ event: CGEvent) {
        if isVerifying, !probeSeenByTap, isProbe(event) {
            probeSeenByTap = true
            scheduleProbeDecision(after: Self.probeGrace)
            return
        }
        if isLocked, let ns = NSEvent(cgEvent: event), ns.type == .systemDefined, ns.subtype.rawValue == 8 {
            // Media key down state lives in bits 8...15 of data1 (0x0A == key down).
            let keyState = (ns.data1 & 0xFF00) >> 8
            if keyState == 0x0A {
                swallowedCount += 1
            }
        }
    }

    private func noteProbeDownstream(_ event: CGEvent) {
        guard isVerifying, isProbe(event) else { return }
        probeSeenDownstream = true
    }

    private func isProbe(_ event: CGEvent) -> Bool {
        guard let ns = NSEvent(cgEvent: event), ns.type == .systemDefined else { return false }
        return ns.subtype.rawValue == Self.probeSubtype
    }

    private func scheduleProbeDecision(after delay: TimeInterval) {
        probeTimer?.invalidate()
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.finishProbe() }
        }
        timer.tolerance = 0
        RunLoop.main.add(timer, forMode: .common)
        probeTimer = timer
    }

    private func finishProbe() {
        probeTimer?.invalidate()
        probeTimer = nil
        removeVerifyTap()
        let done = probeCompletion
        probeCompletion = nil
        done?(probeSeenByTap && !probeSeenDownstream)
    }

    private func cancelProbe() {
        probeTimer?.invalidate()
        probeTimer = nil
        probeCompletion = nil
        removeVerifyTap()
    }

    private func postProbe() {
        guard let event = NSEvent.otherEvent(
            with: .systemDefined,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            subtype: Self.probeSubtype,
            data1: 0,
            data2: -1
        ) else { return }
        event.cgEvent?.post(tap: .cghidEventTap)
    }

    private func installVerifyTap() {
        guard verifyTap == nil else { return }
        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            if let userInfo, type.rawValue == 14 {
                let controller = Unmanaged<KeyboardCleanController>
                    .fromOpaque(userInfo).takeUnretainedValue()
                MainActor.assumeIsolated { controller.noteProbeDownstream(event) }
            }
            return Unmanaged.passUnretained(event)
        }
        guard let tap = CGEvent.tapCreate(
            tap: .cgAnnotatedSessionEventTap,
            place: .tailAppendEventTap,
            options: .listenOnly,
            eventsOfInterest: CGEventMask(1 << 14),
            callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        verifyTap = tap
        verifySource = source
    }

    private func removeVerifyTap() {
        if let tap = verifyTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source = verifySource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        verifyTap = nil
        verifySource = nil
    }

    // MARK: - Emergency Unlock Chord (Esc + Shift)

    private func handleChord(escape: Bool?, shift: Bool) {
        guard isLocked else { return }
        let now = Date()
        switch chordTracker.handle(escape: escape, shift: shift, now: now) {
        case .idle:
            cancelChord()
        case .holding(let since):
            if chordSince == nil {
                chordSince = since
                let timer = Timer(timeInterval: Self.unlockHoldSeconds, repeats: false) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self, self.isLocked, self.chordTracker.escapeDown, self.chordTracker.shiftDown else { return }
                        self.cancelChord()
                        self.unlock()
                    }
                }
                timer.tolerance = 0
                RunLoop.main.add(timer, forMode: .common)
                chordTimer = timer
            }
        case .unlocked:
            cancelChord()
            unlock()
        }
    }

    private func cancelChord() {
        chordTimer?.invalidate()
        chordTimer = nil
        chordTracker.reset()
        chordSince = nil
    }

    // MARK: - Full-Screen Cleaning Overlay

    private func showOverlays() {
        if let hook = presentOverlayHook {
            hook()
            return
        }
        hideOverlays()
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return }
        let mouseLocation = NSEvent.mouseLocation
        let primaryScreen = screens.first { $0.frame.contains(mouseLocation) } ?? NSScreen.main ?? screens[0]
        let dark = UserDefaults.standard.bool(forKey: "tech")
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)

        let previous = NSWorkspace.shared.frontmostApplication
        appBeforeLock = previous?.bundleIdentifier == Bundle.main.bundleIdentifier ? nil : previous

        var primaryWindow: NSWindow?
        for screen in screens {
            let isPrimary = (screen === primaryScreen)
            let window = KeyboardCleanWindow(
                contentRect: screen.frame,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 1)
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            window.ignoresMouseEvents = false
            window.appearance = appearance

            let host = FirstMouseHostingView(
                rootView: KeyboardCleanOverlayView(controller: self, isPrimary: isPrimary)
            )
            host.sizingOptions = []
            window.contentView = host
            window.setFrame(screen.frame, display: true)
            overlays.append(window)
            if isPrimary { primaryWindow = window }
        }

        NSApp.activate(ignoringOtherApps: true)
        for window in overlays where window !== primaryWindow {
            window.orderFrontRegardless()
        }
        primaryWindow?.makeKeyAndOrderFront(nil)
        primaryWindow?.orderFrontRegardless()
    }

    private func hideOverlays() {
        if let hook = dismissOverlayHook {
            hook()
            return
        }
        for window in overlays {
            window.orderOut(nil)
            window.contentView = nil
        }
        overlays.removeAll()
    }

    private func restoreFocusAfterLock() {
        defer { appBeforeLock = nil }
        guard let app = appBeforeLock, !app.isTerminated else {
            NSApp?.hide(nil)
            return
        }
        app.activate()
    }
}

private final class KeyboardCleanWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct KeyboardCleanOverlayView: View {
    @ObservedObject var controller: KeyboardCleanController
    let isPrimary: Bool
    @AppStorage("tech") private var tech = false

    var body: some View {
        ZStack {
            (tech ? Color(0x050B16).opacity(0.84) : Color(0x221814).opacity(0.68))
                .ignoresSafeArea()

            if isPrimary {
                VStack(spacing: 16) {
                    ZStack {
                        Circle()
                            .fill(Palette.rose.opacity(0.16))
                            .frame(width: 68, height: 68)
                        Image(systemName: "keyboard.fill")
                            .font(.soft(30, .semibold))
                            .foregroundStyle(Palette.rose)
                    }

                    VStack(spacing: 6) {
                        Text("键盘清洁模式")
                            .font(.soft(20, .bold))
                            .foregroundStyle(Palette.ink)
                        Text("按键与媒体功能键已锁定，可放心擦拭键盘")
                            .font(.soft(13, .medium))
                            .foregroundStyle(Palette.muted)
                    }

                    HStack(spacing: 6) {
                        Circle()
                            .fill(Palette.mint)
                            .frame(width: 6, height: 6)
                        Text(controller.swallowedCount > 0
                             ? "已拦截 \(controller.swallowedCount) 次按键误触"
                             : "拦截运行中 · 鼠标与触控板保持可用")
                            .font(.soft(12, .semibold))
                            .monospacedDigit()
                            .foregroundStyle(Palette.ink)
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 26)
                    .background(Palette.rail, in: Capsule())

                    Button("结束清洁") {
                        Haptics.tap()
                        controller.unlock()
                    }
                    .buttonStyle(CapsuleAction(primary: true))
                    .padding(.top, 2)

                    VStack(spacing: 7) {
                        Text("也可同时长按 ⎋ Esc + ⇧ Shift 3 秒解锁")
                            .font(.soft(11.5, .medium))
                            .foregroundStyle(controller.chordHeld ? Palette.cherry : Palette.muted)
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Palette.rail)
                                .frame(width: 176, height: 4)
                            if let since = controller.chordSince {
                                TimelineView(.animation) { timeline in
                                    let ratio = min(
                                        1,
                                        max(0, timeline.date.timeIntervalSince(since) / KeyboardCleanController.unlockHoldSeconds)
                                    )
                                    Capsule()
                                        .fill(Palette.rose)
                                        .frame(width: 176 * ratio, height: 4)
                                }
                            }
                        }
                        .opacity(controller.chordHeld ? 1 : 0.45)
                    }
                }
                .padding(.horizontal, 34)
                .padding(.vertical, 28)
                .frame(width: 348)
                .background { GlassSurface(cornerRadius: 26) }
                .shadow(color: .black.opacity(0.32), radius: 32, y: 12)
                .environment(\.colorScheme, tech ? .dark : .light)
            } else {
                Button {
                    Haptics.tap()
                    controller.unlock()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "keyboard.fill")
                            .foregroundStyle(Palette.rose)
                        Text("键盘清洁模式 · 点击结束")
                            .font(.soft(13.5, .semibold))
                            .foregroundStyle(Palette.ink)
                    }
                    .padding(.horizontal, 18)
                    .frame(height: 36)
                    .background { GlassSurface(cornerRadius: 18) }
                }
                .buttonStyle(.plain)
                .environment(\.colorScheme, tech ? .dark : .light)
            }
        }
    }
}
