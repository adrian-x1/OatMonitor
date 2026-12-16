import Foundation
import IOKit

private enum FanFault: LocalizedError {
    case unsupported, unavailable, inUse, limits, changed, restore

    var errorDescription: String? {
        switch self {
        case .unsupported: "这台 Mac 不支持风扇调节"
        case .unavailable: "无法确认风扇读数"
        case .inUse: "请先将其他风扇工具切回系统模式"
        case .limits: "转速超出风扇允许范围"
        case .changed: "风扇控制状态已改变"
        case .restore: "尚未确认风扇已交还系统"
        }
    }
}

// The set of keys is closed. No untrusted string or raw SMC command enters
// the helper. Mac17,9 uses lowercase md, ui8 modes and little-endian flt RPM.
// See exelban/stats SMC/smc.swift (fanModeKey, resetFanControl) and the
// machine-specific checks in https://github.com/alvinmr/macfan/pull/11.
enum FanKey: String {
    case count = "FNum"
    case leftMode = "F0md", rightMode = "F1md"
    case leftTarget = "F0Tg", rightTarget = "F1Tg"
    case leftActual = "F0Ac", rightActual = "F1Ac"
    case leftMin = "F0Mn", rightMin = "F1Mn"
    case leftMax = "F0Mx", rightMax = "F1Mx"

    var isByte: Bool { self == .count || self == .leftMode || self == .rightMode }
    var size: UInt32 { isByte ? 1 : 4 }
    var type: UInt32 { isByte ? 0x75693820 : 0x666C7420 } // "ui8 " or "flt "
}

protocol FanRegisters: AnyObject {
    func read(_ key: FanKey) throws -> UInt32
    func write(_ key: FanKey, bits: UInt32) throws
}

private final class AppleFanRegisters: FanRegisters {
    private var port: io_connect_t = IO_OBJECT_NULL
    private var validated = Set<FanKey>()

    init() throws {
        func name(_ key: String) -> String? {
            var bytes = [CChar](repeating: 0, count: 64)
            var size = bytes.count
            guard sysctlbyname(key, &bytes, &size, nil, 0) == 0 else { return nil }
            return String(cString: bytes)
        }
        guard name("hw.model") == "Mac17,9", name("machdep.cpu.brand_string") == "Apple M5 Pro"
        else { throw FanFault.unsupported }
    }

    deinit { disconnect() }

    private func disconnect() {
        if port != IO_OBJECT_NULL { IOServiceClose(port) }
        port = IO_OBJECT_NULL
        validated.removeAll()
    }

    private func prepare(_ key: FanKey) throws {
        if validated.contains(key) { return }
        if port == IO_OBJECT_NULL {
            let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
            guard service != IO_OBJECT_NULL else { throw FanFault.unavailable }
            defer { IOObjectRelease(service) }
            var handle: io_connect_t = IO_OBJECT_NULL
            guard IOServiceOpen(service, mach_task_self_, 0, &handle) == KERN_SUCCESS else {
                throw FanFault.unavailable
            }
            port = handle
        }
        let info = try call(key, .info)
        guard info[7] == key.size, info[8] == key.type else { throw FanFault.unsupported }
        validated.insert(key)
    }

    private enum Operation: UInt32 { case read = 5, write = 6, info = 9 }

    private func call(_ key: FanKey, _ op: Operation, _ bits: UInt32 = 0) throws -> [UInt32] {
        var input = [UInt32](repeating: 0, count: 20)
        var output = [UInt32](repeating: 0, count: 20)
        input[0] = key.rawValue.utf8.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        input[7] = op == .info ? 0 : key.size
        input[10] = op.rawValue << 16
        input[12] = bits
        var length = 80
        let result = IOConnectCallStructMethod(port, 2, &input, 80, &output, &length)
        // Check both IOKit and the firmware. Reopen on the next operation so
        // a dead connection cannot permanently prevent a restore retry.
        guard result == KERN_SUCCESS, length == 80, output[10] & 0xFF == 0 else {
            disconnect()
            throw FanFault.unavailable
        }
        return output
    }

    func read(_ key: FanKey) throws -> UInt32 {
        try prepare(key)
        let bits = try call(key, .read)[12]
        return key.isByte ? bits & 0xFF : bits
    }

    func write(_ key: FanKey, bits: UInt32) throws {
        guard geteuid() == 0 else { throw FanFault.unavailable }
        switch key {
        case .leftMode, .rightMode:
            guard bits <= 1 else { throw FanFault.changed }
        case .leftTarget, .rightTarget:
            guard (2317...7826).contains(Float(bitPattern: bits)) else { throw FanFault.limits }
        default:
            throw FanFault.unsupported
        }
        try prepare(key)
        _ = try call(key, .write, bits)
    }
}

/// One serial owner per session. A read-only instance never takes ownership.
public final class FanHardware: FanDevice {
    private struct Fan {
        let mode, target, actual, min, max: FanKey
    }

    private static let fans = [
        Fan(mode: .leftMode, target: .leftTarget, actual: .leftActual, min: .leftMin, max: .leftMax),
        Fan(mode: .rightMode, target: .rightTarget, actual: .rightActual, min: .rightMin, max: .rightMax)
    ]

    private struct Request {
        let rpm: Int
        let time: TimeInterval
    }

    private let io: FanRegisters
    private let now: () -> TimeInterval
    private let willTakeControl: (() throws -> Void)?
    private var owned: [FanKey: Request] = [:]
    public var ownsFans: Bool { !owned.isEmpty }

    public convenience init(willTakeControl: (() throws -> Void)? = nil) throws {
        self.init(registers: try AppleFanRegisters(), willTakeControl: willTakeControl)
    }

    init(registers: FanRegisters, willTakeControl: (() throws -> Void)? = nil,
         now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.io = registers
        self.willTakeControl = willTakeControl
        self.now = now
    }

    deinit { try? restore() }

    private func rpm(_ key: FanKey) throws -> Float {
        let value = Float(bitPattern: try io.read(key))
        guard (0...20_000).contains(value) else { throw FanFault.unavailable }
        return value
    }

    public func read() throws -> [FanReading] {
        guard try io.read(.count) == 2 else { throw FanFault.unsupported }
        return try Self.fans.map { fan in
            let actual = try rpm(fan.actual)
            let minimum = Int(try rpm(fan.min).rounded(.up))
            let maximum = Int(try rpm(fan.max).rounded(.down))
            // Accept narrower firmware limits, never expand the verified
            // hardware envelope on this particular Mac.
            guard minimum >= 2317, minimum < maximum, maximum <= 7826 else { throw FanFault.limits }
            let mode = try io.read(fan.mode)
            guard mode <= 1 else { throw FanFault.changed }
            if let request = owned[fan.mode] {
                guard mode == 1 else { throw FanFault.changed }
                // Target reads can lag an accepted write. Actual RPM takes
                // longer still, so never present a requested RPM as measured.
                if now() - request.time >= 1 {
                    guard abs(try rpm(fan.target) - Float(request.rpm)) <= 1 else { throw FanFault.changed }
                }
            }
            return FanReading(rpm: Int(actual.rounded()), minimum: minimum, maximum: maximum, mode: Int(mode))
        }
    }

    public func apply(left: Int, right: Int) throws {
        do {
            let readings = try read()
            let targets = [left, right]
            // Validate BOTH channels, including target key metadata, before
            // taking either fan out of automatic mode.
            for (i, fan) in Self.fans.enumerated() {
                let reading = readings[i]
                guard reading.mode == 0 || owned[fan.mode] != nil else { throw FanFault.inUse }
                guard (reading.minimum...reading.maximum).contains(targets[i]) else { throw FanFault.limits }
                if owned[fan.mode] == nil { _ = try rpm(fan.target) }
            }
            if owned.isEmpty { try willTakeControl?() }
            for (i, fan) in Self.fans.enumerated() {
                let target = targets[i]
                if owned[fan.mode]?.rpm == target { continue }
                if owned[fan.mode] == nil {
                    guard try io.read(fan.mode) == 0 else { throw FanFault.inUse }
                    // Even a failed call may already have changed hardware.
                    owned[fan.mode] = Request(rpm: target, time: now())
                    try io.write(fan.mode, bits: 1)
                }
                guard try io.read(fan.mode) == 1 else { throw FanFault.changed }
                try io.write(fan.target, bits: Float(target).bitPattern)
                owned[fan.mode] = Request(rpm: target, time: now())
            }
        } catch {
            try? restore()
            throw error
        }
    }

    public func restore() throws {
        for fan in Self.fans where owned[fan.mode] != nil {
            // Return control via the mode alone. Never command zero RPM.
            // Keep failed keys for the independent worker's next retry and
            // always attempt the other side, even when the first call fails.
            try? io.write(fan.mode, bits: 0)
            if (try? io.read(fan.mode)) == 0 { owned[fan.mode] = nil }
        }
        if ownsFans { throw FanFault.restore }
    }

    /// A separate supervisor calls this only after verifying the failed
    /// worker's session marker. It may return fans, never acquire them.
    public func recoverAfterCrash() throws {
        guard try io.read(.count) == 2 else { throw FanFault.unsupported }
        var confirmed = true
        for fan in Self.fans {
            if (try? io.read(fan.mode)) == 1 { try? io.write(fan.mode, bits: 0) }
            if (try? io.read(fan.mode)) != 0 { confirmed = false }
        }
        if !confirmed { throw FanFault.restore }
    }
}
