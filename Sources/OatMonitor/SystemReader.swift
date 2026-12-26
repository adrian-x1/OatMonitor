import Foundation
import Darwin

enum Pressure: Int32 {
    case unknown = 0, normal = 1, warning = 2, critical = 4

    var caption: String {
        switch self {
        case .normal: "正常"
        case .warning: "偏高"
        case .critical: "紧张"
        case .unknown: "未知"
        }
    }
}

struct MemoryReading {
    let total: UInt64
    let used: UInt64
    let compressed: UInt64
    let wired: UInt64

    var fraction: Double { total == 0 ? 0 : Double(used) / Double(total) }
    var available: UInt64 { total - used }

    // Keep the legend and bar consistent if the sampled counters exceed RAM.
    var breakdown: (app: UInt64, wired: UInt64, compressed: UInt64) {
        let fixed = min(wired, used)
        let packed = min(compressed, used - fixed)
        return (used - fixed - packed, fixed, packed)
    }

    init(total: UInt64, pages: vm_statistics64, pageSize: UInt64) {
        self.total = total
        compressed = UInt64(pages.compressor_page_count) * pageSize
        wired = UInt64(pages.wire_count) * pageSize
        // Anonymous, non-purgeable memory excludes file-backed cache. The
        // compressor counts the actual pages occupied, not their logical size.
        let internalPages = Int64(pages.internal_page_count) - Int64(pages.purgeable_count)
        let app = UInt64(max(0, internalPages)) * pageSize
        used = min(total, app + wired + compressed)
    }
}

struct SystemReading {
    let memory: MemoryReading?
    let pressure: Pressure
    let swapBytes: UInt64?
    let cpuPercent: Double?
}

struct Ticks {
    let user, system, idle, nice: UInt32

    func load(since prior: Ticks) -> Double? {
        let busy = UInt64(user &- prior.user) + UInt64(system &- prior.system) + UInt64(nice &- prior.nice)
        let all = busy + UInt64(idle &- prior.idle)
        return all == 0 ? nil : 100 * Double(busy) / Double(all)
    }
}

final class SystemReader {
    private let host = mach_host_self()
    private var previous: Ticks?
    deinit { mach_port_deallocate(mach_task_self_, host) }

    func read() -> SystemReading {
        var pressure: Int32 = 0
        var swap = xsw_usage()
        var size = MemoryLayout<Int32>.size
        let status = sysctlbyname("kern.memorystatus_vm_pressure_level", &pressure, &size, nil, 0)
        size = MemoryLayout<xsw_usage>.size
        let swapOK = sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0
        let ticks = cpuTicks()
        defer { previous = ticks }
        return SystemReading(
            memory: memory(),
            pressure: status == 0 ? Pressure(rawValue: pressure) ?? .unknown : .unknown,
            swapBytes: swapOK ? swap.xsu_used : nil,
            cpuPercent: previous.flatMap { ticks?.load(since: $0) }
        )
    }

    private func memory() -> MemoryReading? {
        var pages = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: pages) / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &pages) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return MemoryReading(total: ProcessInfo.processInfo.physicalMemory, pages: pages, pageSize: UInt64(vm_kernel_page_size))
    }

    private func cpuTicks() -> Ticks? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let (user, system, idle, nice) = info.cpu_ticks
        return Ticks(user: user, system: system, idle: idle, nice: nice)
    }
}
