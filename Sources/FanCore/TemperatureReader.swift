import Foundation
import IOKit

public struct Temperatures: Equatable, Sendable {
    public let cpu: Double?
    public let gpu: Double?

    public init(cpu: Double?, gpu: Double?) {
        self.cpu = cpu
        self.gpu = gpu
    }
}

/// Read from the serial sampling worker. AppleSMC keys are model-specific,
/// undocumented temperature zones, not an official per-core thermometer.
public final class TemperatureReader {
    public init() {}

    // Averages are for display. The safety check uses each individual probe.
    public private(set) var hottest: Double?
    private var expected = 0
    private var samples = 0
    public var hasAllProbes: Bool { expected > 0 && samples == expected }
    private var connection: io_connect_t = IO_OBJECT_NULL
    private var cpu: [UInt32] = []
    private var gpu: [UInt32] = []
    private var retryAfter: TimeInterval = 0
    private static let unavailable = Temperatures(cpu: nil, gpu: nil)

    deinit { close() }

    public func read() -> Temperatures {
        hottest = nil
        samples = 0
        let now = ProcessInfo.processInfo.systemUptime
        if connection == IO_OBJECT_NULL {
            guard now >= retryAfter else { return Self.unavailable }
            open()
        }
        let result = Temperatures(cpu: mean(cpu), gpu: mean(gpu))
        if result == Self.unavailable {
            close()
            retryAfter = now + 30
        }
        return result
    }

    // M5 Pro / Max temperature zones, cross-checked against the iSMC sensor
    // table (github.com/dkorunic/iSMC, src/temp.txt). One probe per active
    // Super triplet, two from each performance cluster, four GPU regions.
    static func zones(chip: String, superCores: Int) -> (cpu: [String], gpu: [String]) {
        guard ["Apple M5 Pro", "Apple M5 Max"].contains(chip),
              (1...6).contains(superCores) else { return ([], []) }
        let fast = ["Tp00", "Tp0C", "Tp0O", "Tp0X", "Tp0g", "Tp0p"].prefix(superCores)
        return (Array(fast) + ["Tm00", "Tm0m", "Tm1M", "Tm2H"],
                ["Tg0U", "Tg1Y", "Tg2f", "Tg3R"])
    }

    private func open() {
        var name = [CChar](repeating: 0, count: 64)
        var length = name.count
        guard sysctlbyname("machdep.cpu.brand_string", &name, &length, nil, 0) == 0 else { return }
        var count: Int32 = 0
        length = MemoryLayout.size(ofValue: count)
        guard sysctlbyname("hw.perflevel0.physicalcpu", &count, &length, nil, 0) == 0 else { return }
        let keys = Self.zones(chip: String(cString: name), superCores: Int(count))
        guard !keys.cpu.isEmpty else { return }

        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != IO_OBJECT_NULL else { return }
        defer { IOObjectRelease(service) }
        var port: io_connect_t = IO_OBJECT_NULL
        guard IOServiceOpen(service, mach_task_self_, 0, &port) == KERN_SUCCESS else { return }
        connection = port
        expected = keys.cpu.count + keys.gpu.count
        cpu = keys.cpu.compactMap(verifiedKey)
        gpu = keys.gpu.compactMap(verifiedKey)
    }

    private func close() {
        if connection != IO_OBJECT_NULL { IOServiceClose(connection) }
        connection = IO_OBJECT_NULL
        cpu = []
        gpu = []
    }

    private func verifiedKey(_ name: String) -> UInt32? {
        let key = name.utf8.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        guard fetch(key, .metadata), output[7] == 4, output[8] == 0x666C7420 else { return nil } // "flt "
        return key
    }

    static func degrees(_ bits: UInt32) -> Double? {
        let value = Double(Float(bitPattern: bits))
        return (5...125).contains(value) ? value : nil
    }

    private func mean(_ keys: [UInt32]) -> Double? {
        var sum = 0.0
        var count = 0
        for key in keys {
            guard fetch(key, .temperature), let value = Self.degrees(output[12]) else { continue }
            samples += 1
            hottest = max(hottest ?? value, value)
            sum += value
            count += 1
        }
        return count == 0 ? nil : sum / Double(count)
    }

    // AppleSMC selector 2 uses an 80-byte message on Apple Silicon. Command
    // is byte 42, result byte 40, and the little-endian float starts at 48.
    private enum Query: UInt32 { case metadata = 9, temperature = 5 }
    private var input = [UInt32](repeating: 0, count: 20)
    private var output = [UInt32](repeating: 0, count: 20)

    private func fetch(_ key: UInt32, _ query: Query) -> Bool {
        input[0] = key
        input[7] = query == .temperature ? 4 : 0
        input[10] = query.rawValue << 16
        var length = 80
        let status = IOConnectCallStructMethod(connection, 2, &input, 80, &output, &length)
        return status == KERN_SUCCESS && length == 80 && output[10] & 0xFF == 0
    }
}
