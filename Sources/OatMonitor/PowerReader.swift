import CoreGraphics
import FanCore
import Foundation
import IOKit.ps

/// Invoked on the serial sampling queue only.
final class PowerReader {
    private static let displayKeys = ["PBwo", "PDBR", "PBLR"]
    private static let usbKeys = (1...4).flatMap { ["D\($0)JV", "D\($0)JI"] }
    private typealias Dict = [String: Any]

    func read(detail: Bool) -> PowerSample {
        var sample = PowerSample()
        let source = Self.source()
        if let level = source[kIOPSCurrentCapacityKey] as? Int, (0...100).contains(level) {
            sample.percentage = level
        }
        sample.connected = source[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
        sample.isCharged = source[kIOPSIsChargedKey] as? Bool ?? false
        sample.isCharging = source[kIOPSIsChargingKey] as? Bool ?? false
        if let time = source[sample.connected ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey] as? Int, time > 0 {
            sample.minutes = time
        }

        var keys = ["PDTR", "PSTR", "B0AV", "B0AC"]
        if detail {
            keys += ["TB0T"] + Self.usbKeys
            if Self.displayAwake { keys += Self.displayKeys }
        }
        let smc = SMCReadOnlyClient.read(keys)
        sample.system = smc["PSTR"]
        sample.adapter = smc["PDTR"]
        if let mv = smc["B0AV"], let ma = smc["B0AC"] { sample.battery = mv * ma / 1e6 }
        guard detail || (sample.percentage != nil && sample.battery == nil) else { return sample }

        let battery = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        defer { if battery != 0 { IOObjectRelease(battery) } }
        func property(_ key: String) -> Any? {
            battery != 0 ? PowerRegistry.property(battery, key) : nil
        }
        if sample.battery == nil, let mv = Self.number(property("Voltage"))?.doubleValue,
           let ma = Self.number(property("Amperage"))?.int64Value,
           (1000...30000).contains(mv), (-30000...30000).contains(ma) {
            sample.battery = mv * Double(ma) / 1e6
        }
        guard detail else { return sample }

        sample.displayKey = Self.displayKeys.first { smc[$0] != nil }
        sample.display = sample.displayKey.flatMap { smc[$0] }
        sample.uptime = Self.uptime
        let ports = USBPowerTopology.read()
        if sample.connected {
            sample.interface = ports.interface
            if let adapter = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? Dict,
               let rating = adapter[kIOPSPowerAdapterWattsKey] as? Int, rating > 0 {
                sample.adapterRating = rating
            }
        }

        if sample.adapter == nil, let telemetry = property("PowerTelemetryData") as? Dict,
           let mw = Self.number(telemetry["SystemPowerIn"])?.doubleValue, (0...1e6).contains(mw) {
            sample.adapter = mw / 1000
        }
        let watts = Self.usbWatts(smc) { property("PowerOutDetails") as? [Dict] ?? [] }
        sample.usb = USBPowerTopology.outputs(watts, inputChannel: ports.inputChannel, names: ports.names)
        sample.temperature = smc["TB0T"] ?? Self.packTemperature(battery)
        sample.cycles = property("CycleCount") as? Int
        if sample.percentage != nil {
            let health = BatteryHealth.read()
            sample.health = health.capacity
            let condition = health.state ?? source["BatteryHealth"] as? String
            if (property("PermanentFailureStatus") as? Int ?? 0) > 0 ||
                ["Fair", "Poor", "Check Battery"].contains(condition ?? "") {
                sample.condition = "建议维修"
            } else if condition == "Good" {
                sample.condition = "正常"
            }
        }
        return sample
    }

    private static func number(_ value: Any?) -> NSNumber? {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
        return n
    }

    static func usbWatts(_ smc: [String: Double], fallback: () -> [[String: Any]]) -> [Int: Double] {
        var watts: [Int: Double] = [:]
        // Even a single successful USB key-info call rules out the blocking fallback.
        if usbKeys.contains(where: { smc[$0] != nil }) {
            for port in 1...4 {
                if let v = smc["D\(port)JV"], let a = smc["D\(port)JI"], (0...150).contains(v * a) {
                    watts[port] = v * a
                }
            }
        } else {
            for entry in fallback() {
                if let channel = number(entry["PortIndex"])?.intValue, channel > 0,
                   let mw = number(entry["Watts"])?.doubleValue {
                    watts[channel] = mw / 1000
                }
            }
        }
        return watts
    }

    private static func source() -> Dict {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [AnyObject] else { return [:] }
        for source in sources {
            if let data = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? Dict,
               data[kIOPSTypeKey] as? String == kIOPSInternalBatteryType { return data }
        }
        return [:]
    }

    private static func packTemperature(_ battery: io_registry_entry_t) -> Double? {
        var iterator: io_iterator_t = 0
        guard battery != 0, IORegistryEntryCreateIterator(battery, kIOServicePlane,
            IOOptionBits(kIORegistryIterateRecursively), &iterator) == KERN_SUCCESS else { return nil }
        return PowerRegistry.collect(iterator) { child -> Double? in
            guard IOObjectConformsTo(child, "AppleSmartBatteryPack") != 0,
                  let data = PowerRegistry.property(child, "BatteryData") as? Dict,
                  let raw = number(data["Temperature"])?.doubleValue, (1000...8000).contains(raw) else { return nil }
            return raw / 100
        }.first
    }

    private static var displayAwake: Bool {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return false }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &ids, &count) == .success else { return false }
        return ids.prefix(Int(count)).contains { CGDisplayIsBuiltin($0) != 0 && CGDisplayIsAsleep($0) == 0 }
    }

    private static var uptime: TimeInterval? {
        var boot = timeval()
        var size = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &boot, &size, nil, 0) == 0 else { return nil }
        return Date().timeIntervalSince1970 - Double(boot.tv_sec)
    }
}

private struct BatteryHealth {
    let capacity: Int?
    let state: String?
    private static let lock = NSLock()
    private static var cached: (value: BatteryHealth, expiry: Date)?

    static func read() -> Self {
        lock.lock()
        defer { lock.unlock() }
        if let cached, cached.expiry > Date() { return cached.value }
        let value = precise() ?? profiler() ?? Self(capacity: nil, state: nil)
        cached = (value, Date().addingTimeInterval(value.capacity == nil ? 60 : 600))
        return value
    }

    private static func precise() -> Self? {
        typealias Copy = @convention(c) (UInt32, UnsafeMutablePointer<Unmanaged<CFArray>?>) -> IOReturn
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "IOPSCopyPowerSourcesByTypePrecise") else { return nil }
        var out: Unmanaged<CFArray>?
        guard unsafeBitCast(symbol, to: Copy.self)(1, &out) == kIOReturnSuccess,
              let battery = (out?.takeRetainedValue() as? [[String: Any]])?.first,
              let capacity = battery["Maximum Capacity Percent"] as? Int, (1...100).contains(capacity) else { return nil }
        return Self(capacity: capacity, state: battery["BatteryHealth"] as? String ?? battery["Battery Health"] as? String)
    }

    private static func profiler() -> Self? {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["SPPowerDataType", "-json", "-detailLevel", "mini"]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        do { try process.run() } catch { return nil }
        guard done.wait(timeout: .now() + 1) == .success else {
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            return nil
        }
        guard process.terminationStatus == 0, let data = try? pipe.fileHandleForReading.readToEnd(),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = json["SPPowerDataType"] as? [[String: Any]],
              let health = items.compactMap({ $0["sppower_battery_health_info"] as? [String: Any] }).first else { return nil }
        let raw = health["sppower_battery_health_maximum_capacity"] as? String ?? ""
        let capacity = Int(raw.trimmingCharacters(in: CharacterSet(charactersIn: "% ")))
        return Self(capacity: capacity.flatMap { (1...100).contains($0) ? $0 : nil },
                    state: health["sppower_battery_health"] as? String)
    }
}
