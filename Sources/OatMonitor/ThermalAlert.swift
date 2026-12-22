import AppKit
import Foundation
@preconcurrency import UserNotifications

enum ThermalAlertEvent: Equatable {
    case none
    case notify(source: String, temperature: Double)
    case clear
}

/// Hysteresis + streak + cooldown thermal alert evaluator, modeled after
/// Stats's consecutive notification guard with added reset band and cooldown.
struct ThermalAlertMonitor {
    let threshold: Double
    let resetThreshold: Double
    let requiredStreak: Int
    let cooldown: TimeInterval

    private var streak = 0
    private var isActive = false
    private var lastNotifiedAt: TimeInterval?

    init(threshold: Double = 80,
         resetThreshold: Double = 75,
         requiredStreak: Int = 3,
         cooldown: TimeInterval = 300) {
        self.threshold = threshold
        self.resetThreshold = resetThreshold
        self.requiredStreak = max(1, requiredStreak)
        self.cooldown = cooldown
    }

    mutating func resetTransientState() {
        streak = 0
    }

    mutating func evaluate(temperatures: Temperatures,
                           fanMode: FanMode,
                           paused: Bool,
                           fansPanelOpen: Bool,
                           now: TimeInterval) -> ThermalAlertEvent {
        if paused {
            streak = 0
            return .none
        }
        if fanMode != .system {
            streak = 0
            if isActive {
                isActive = false
                return .clear
            }
            return .none
        }

        let cpu = temperatures.cpu.flatMap { $0.isFinite ? $0 : nil }
        let gpu = temperatures.gpu.flatMap { $0.isFinite ? $0 : nil }
        guard let hotter = [cpu, gpu].compactMap({ $0 }).max() else {
            streak = 0
            return .none
        }

        if hotter < resetThreshold {
            streak = 0
            if isActive {
                isActive = false
                return .clear
            }
            return .none
        }

        guard hotter >= threshold else {
            streak = 0
            return .none
        }

        if fansPanelOpen {
            streak = 0
            return .none
        }

        if isActive {
            return .none
        }

        if let lastNotifiedAt, now - lastNotifiedAt < cooldown {
            streak = 0
            return .none
        }

        streak += 1
        guard streak >= requiredStreak else { return .none }
        streak = 0
        isActive = true
        lastNotifiedAt = now

        let cpuHot = (cpu ?? -.infinity) >= threshold
        let gpuHot = (gpu ?? -.infinity) >= threshold
        let source: String = switch (cpuHot, gpuHot) {
        case (true, true): "CPU 与 GPU"
        case (true, false): "CPU"
        default: "GPU"
        }
        return .notify(source: source, temperature: hotter)
    }
}

@MainActor
protocol ThermalNotifier: AnyObject {
    var onOpenFans: (() -> Void)? { get set }
    func prepare()
    func post(source: String, temperature: Double)
    func clear()
}

@MainActor
final class SystemThermalNotifier: NSObject, ThermalNotifier, UNUserNotificationCenterDelegate {
    private static let notificationID = "local.nuomi.OatMonitor.thermalHigh"
    private static let categoryID = "local.nuomi.OatMonitor.thermal"
    nonisolated private static let openFansActionID = "local.nuomi.OatMonitor.openFans"

    var onOpenFans: (() -> Void)?

    private var isAppBundle: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    func prepare() {
        guard isAppBundle else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let openAction = UNNotificationAction(
            identifier: Self.openFansActionID,
            title: "调节风扇",
            options: [.foreground]
        )
        let category = UNNotificationCategory(
            identifier: Self.categoryID,
            actions: [openAction],
            intentIdentifiers: [],
            options: []
        )
        center.setNotificationCategories([category])
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .notDetermined else { return }
            center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }
    }

    func post(source: String, temperature: Double) {
        guard isAppBundle else { return }
        let center = UNUserNotificationCenter.current()
        let content = UNMutableNotificationContent()
        content.title = "温度已超过 80°C"
        content.body = String(format: "%@ 当前 %.1f°C（系统温控），点击前往风扇调节降温。", source, temperature)
        content.sound = .default
        content.categoryIdentifier = Self.categoryID

        let request = UNNotificationRequest(identifier: Self.notificationID, content: content, trigger: nil)
        center.getNotificationSettings { settings in
            switch settings.authorizationStatus {
            case .authorized, .provisional:
                center.add(request) { _ in }
            case .notDetermined:
                center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                    if granted { center.add(request) { _ in } }
                }
            default:
                break
            }
        }
    }

    func clear() {
        guard isAppBundle else { return }
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: [Self.notificationID])
        center.removePendingNotificationRequests(withIdentifiers: [Self.notificationID])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .list])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let shouldOpen = response.actionIdentifier == UNNotificationDefaultActionIdentifier
            || response.actionIdentifier == Self.openFansActionID
        if shouldOpen {
            Task { @MainActor [weak self] in
                self?.onOpenFans?()
            }
        }
        completionHandler()
    }
}
