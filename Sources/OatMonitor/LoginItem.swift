import Foundation
import ServiceManagement

protocol LoginItemService {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
}

extension SMAppService: LoginItemService {}

struct LoginItem {
    private let service: any LoginItemService

    init(service: any LoginItemService = SMAppService.mainApp) {
        self.service = service
    }

    // System Settings can change the selection while the app is running.
    var status: SMAppService.Status { service.status }

    @discardableResult
    func setEnabled(_ enabled: Bool) throws -> SMAppService.Status {
        let target: SMAppService.Status = enabled ? .enabled : .notRegistered
        let current = status
        if current == target || (enabled && current == .requiresApproval) { return current }

        do {
            if enabled {
                try service.register()
            } else {
                try service.unregister()
            }
        } catch {
            // Registration can throw when the user needs to approve it.
            let actual = status
            if actual == target || (enabled && actual == .requiresApproval) { return actual }
            throw error
        }
        return status
    }

    static func openSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
