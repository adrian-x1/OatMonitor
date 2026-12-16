import Foundation
import IOKit

struct GPUReading {
    let utilization: Double?       // Whole device, percent.
    let inUseBytes: UInt64?        // Driver-reported usage within the unified pool.
    let activity: [Int32: Double]? // Observed queue time, ms/s by PID. Can overlap.
}

/// Sample serially. The AGX keys are driver-specific and can disappear on OS updates.
final class GPUReader {
    struct Client {
        let pid: Int32
        let nanoseconds: UInt64
    }

    private var previous: (time: TimeInterval, clients: [UInt64: Client])?

    func read() -> GPUReading {
        let accelerator = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOAccelerator"))
        guard accelerator != IO_OBJECT_NULL else {
            previous = nil
            return GPUReading(utilization: nil, inUseBytes: nil, activity: nil)
        }
        defer { IOObjectRelease(accelerator) }

        let stats = IORegistryEntryCreateCFProperty(
            accelerator, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0
        )?.takeRetainedValue() as? [String: Any]
        let utilization = (stats?["Device Utilization %"] as? NSNumber)?.doubleValue
        let bytes = (stats?["In use system memory"] as? NSNumber)?.int64Value
        let clients = readClients(of: accelerator)
        return GPUReading(
            utilization: utilization.flatMap { (0...100).contains($0) ? $0 : nil },
            inUseBytes: bytes.flatMap { UInt64(exactly: $0) },
            activity: activity(clients, at: ProcessInfo.processInfo.systemUptime)
        )
    }

    // A process can open multiple Metal clients. Diff by stable registry ID before
    // grouping by PID so a closed client cannot cancel another client's work.
    func activity(_ clients: [UInt64: Client], at now: TimeInterval) -> [Int32: Double]? {
        defer { previous = clients.isEmpty ? nil : (now, clients) }
        guard let previous, now > previous.time, !clients.isEmpty else { return nil }
        let divisor = (now - previous.time) * 1_000_000
        var rates: [Int32: Double] = [:]
        var hasBaseline = false
        for (id, client) in clients {
            guard let old = previous.clients[id], old.pid == client.pid,
                  client.nanoseconds >= old.nanoseconds else { continue }
            hasBaseline = true
            let delta = client.nanoseconds - old.nanoseconds
            if delta > 0 { rates[client.pid, default: 0] += Double(delta) / divisor }
        }
        return hasBaseline ? rates : nil
    }

    private func readClients(of accelerator: io_service_t) -> [UInt64: Client] {
        // AGXDeviceUserClient instances aren't registered services. Enumerate
        // children directly and fetch their properties in a single call per client.
        var iterator: io_iterator_t = IO_OBJECT_NULL
        guard IORegistryEntryGetChildIterator(accelerator, kIOServicePlane, &iterator) == KERN_SUCCESS
        else { return [:] }
        defer { IOObjectRelease(iterator) }

        var clients: [UInt64: Client] = [:]
        while case let entry = IOIteratorNext(iterator), entry != IO_OBJECT_NULL {
            defer { IOObjectRelease(entry) }
            var id: UInt64 = 0
            var properties: Unmanaged<CFMutableDictionary>?
            guard IOObjectConformsTo(entry, "AGXDeviceUserClient") != 0,
                  IORegistryEntryGetRegistryEntryID(entry, &id) == KERN_SUCCESS,
                  IORegistryEntryCreateCFProperties(entry, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                  let info = properties?.takeRetainedValue() as? [String: Any],
                  let queues = info["AppUsage"] as? [[String: Any]], !queues.isEmpty,
                  let owner = info["IOUserClientCreator"] as? String, owner.hasPrefix("pid "),
                  let pid = Int32(owner.dropFirst(4).prefix(while: { $0.isNumber })), pid > 0
            else { continue }
            let times = queues.compactMap { ($0["accumulatedGPUTime"] as? NSNumber)?.uint64Value }
            guard !times.isEmpty else { continue }
            clients[id] = Client(pid: pid, nanoseconds: times.reduce(0, +))
        }
        return IOIteratorIsValid(iterator) != 0 ? clients : [:]
    }
}
