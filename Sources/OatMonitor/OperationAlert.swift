import AppKit
import UserNotifications

/// User-initiated failures are events, never part of a sampled view's state.
@MainActor
enum OperationAlert {
    static func show(_ title: String, _ message: String) {
        Task { @MainActor in
            if Bundle.main.bundleURL.pathExtension == "app" {
                let center = UNUserNotificationCenter.current()
                let settings = await center.notificationSettings()
                if settings.authorizationStatus == .authorized, settings.alertSetting == .enabled {
                    let content = UNMutableNotificationContent()
                    content.title = title
                    content.body = message
                    let request = UNNotificationRequest(identifier: "local.nuomi.OatMonitor.operation",
                                                        content: content, trigger: nil)
                    do {
                        try await center.add(request)
                        return
                    } catch { /* Fall back to AppKit when delivery is unavailable. */ }
                }
            }
            let alert = NSAlert()
            alert.messageText = title
            alert.informativeText = message
            alert.addButton(withTitle: "好")
            alert.window.level = .popUpMenu
            alert.runModal()
        }
    }
}
