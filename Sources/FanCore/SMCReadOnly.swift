import IOKit

/// One short connection per batch. Does not share the fan controller's handle.
public enum SMCReadOnlyClient {
    private static let usbKeys = Set((1...4).flatMap { ["D\($0)JV", "D\($0)JI"] })
    private static let allowed = usbKeys.union(["PDTR", "PSTR", "B0AV", "B0AC", "TB0T", "PBwo", "PDBR", "PBLR"])

    private enum Operation: UInt32 { case read = 5, info = 9 }

    /// Returns native units (mV, mA for B0AV, B0AC). A USB entry with NaN
    /// means the channel exists but the sample failed. Its presence still
    /// rules out querying PowerOutDetails, which can block on these machines.
    public static func read(_ keys: [String]) -> [String: Double] {
        let requested = keys.filter { allowed.contains($0) }
        guard !requested.isEmpty else { return [:] }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != IO_OBJECT_NULL else { return [:] }
        defer { IOObjectRelease(service) }
        var port: io_connect_t = IO_OBJECT_NULL
        guard IOServiceOpen(service, mach_task_self_, 0, &port) == KERN_SUCCESS else { return [:] }
        defer { IOServiceClose(port) }

        func call(_ key: String, _ op: Operation, size: UInt32 = 0) -> [UInt32]? {
            var input = [UInt32](repeating: 0, count: 20)
            var output = [UInt32](repeating: 0, count: 20)
            input[0] = key.utf8.reduce(0) { $0 << 8 | UInt32($1) }
            input[7] = size
            input[10] = op.rawValue << 16
            var length = 80
            let status = IOConnectCallStructMethod(port, 2, &input, 80, &output, &length)
            guard status == KERN_SUCCESS, length == 80, output[10] & 0xFF == 0 else { return nil }
            return output
        }

        var readings: [String: Double] = [:]
        for key in requested {
            guard let info = call(key, .info) else { continue }
            if usbKeys.contains(key) { readings[key] = .nan }
            let size = info[7]
            guard (1...32).contains(size), let data = call(key, .read, size: size) else { continue }
            let bytes = data.withUnsafeBytes { Array($0[48..<(48 + Int(size))]) }
            if let value = decode(key, info[8], bytes) { readings[key] = value }
        }
        return readings
    }

    static func decode(_ key: String, _ type: UInt32, _ bytes: [UInt8]) -> Double? {
        switch (type, bytes.count) {
        case (0x75693136, 2) where key == "B0AV": // ui16 LE
            let mv = Double(bytes.withUnsafeBytes { UInt16(littleEndian: $0.loadUnaligned(as: UInt16.self)) })
            return (1000...30000).contains(mv) ? mv : nil
        case (0x73693136, 2) where key == "B0AC": // si16 LE
            let ma = Double(bytes.withUnsafeBytes { Int16(littleEndian: $0.loadUnaligned(as: Int16.self)) })
            return abs(ma) <= 30000 ? ma : nil
        case (0x73703738, 2) where key == "TB0T": // sp78 BE
            let value = Double(bytes.withUnsafeBytes { Int16(bigEndian: $0.loadUnaligned(as: Int16.self)) }) / 256
            return (-20...80).contains(value) ? value : nil
        case (0x66706532, 2) where key == "TB0T": // fpe2 BE
            let value = Double(bytes.withUnsafeBytes { UInt16(bigEndian: $0.loadUnaligned(as: UInt16.self)) }) / 4
            return value <= 80 ? value : nil
        case (0x666C7420, 4): // flt LE
            let bits = bytes.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self)) }
            let value = Double(Float(bitPattern: bits))
            guard value.isFinite else { return nil }
            switch key {
            case "PDTR": return (0...1000).contains(value) ? value : nil
            case "PSTR": return value > 0 && value <= 1000 ? value : nil
            case "TB0T": return (-20...80).contains(value) ? value : nil
            case "PBwo", "PDBR", "PBLR": return value > Double(Float(0.05)) && value <= 150 ? value : nil
            default: return usbKeys.contains(key) && value >= 0 ? value : nil
            }
        default: return nil
        }
    }
}
