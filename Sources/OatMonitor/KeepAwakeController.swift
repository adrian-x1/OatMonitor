import Foundation
import IOKit.pwr_mgt

protocol PowerAssertionBackend: Sendable {
    func acquire(reason: String) -> IOPMAssertionID?
    func release(_ id: IOPMAssertionID)
}

/// Native IOKit power assertion backend modeled after KeepingYouAwake / OnlySwitch / Hop.
/// Uses `PreventUserIdleDisplaySleep` so both the display and the system stay awake
/// without spawning child processes; the kernel also releases the assertion if the app exits.
struct IOPowerAssertionBackend: PowerAssertionBackend {
    func acquire(reason: String) -> IOPMAssertionID? {
        var id: IOPMAssertionID = 0
        let status = IOPMAssertionCreateWithName(
            "PreventUserIdleDisplaySleep" as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            reason as CFString,
            &id
        )
        return status == kIOReturnSuccess ? id : nil
    }

    func release(_ id: IOPMAssertionID) {
        IOPMAssertionRelease(id)
    }
}

@MainActor
final class KeepAwakeController: ObservableObject {
    static let assertionReason = "糯米监视器 · 保持系统唤醒"

    @Published private(set) var isActive = false
    var onFailure: ((String) -> Void)?
    var onStateChange: ((Bool) -> Void)?

    private let backend: PowerAssertionBackend
    nonisolated(unsafe) private var assertionID: IOPMAssertionID?

    init(backend: PowerAssertionBackend = IOPowerAssertionBackend()) {
        self.backend = backend
    }

    deinit {
        if let id = assertionID {
            backend.release(id)
            assertionID = nil
        }
    }

    func toggle() {
        if isActive {
            deactivate()
        } else {
            activate()
        }
    }

    @discardableResult
    func activate() -> Bool {
        if isActive { return true }
        guard let id = backend.acquire(reason: Self.assertionReason) else {
            onFailure?("未能开启保持系统唤醒，请稍后重试。")
            return false
        }
        assertionID = id
        isActive = true
        onStateChange?(true)
        return true
    }

    func deactivate() {
        let hadState = isActive || assertionID != nil
        if let id = assertionID {
            backend.release(id)
            assertionID = nil
        }
        isActive = false
        if hadState {
            onStateChange?(false)
        }
    }
}
