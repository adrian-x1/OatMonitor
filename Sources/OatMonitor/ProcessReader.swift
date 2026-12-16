import Darwin
import Foundation

struct AppReading: Identifiable {
    let id: String
    let name: String
    let bundleURL: URL?
    let pids: [Int32]
    let memoryBytes: UInt64
    let cpuPercent: Double
    let gpuMS: Double
}

/// Call on a single sampling queue. The first sample establishes CPU baselines.
final class ProcessReader {
    private struct Identity {
        let key: String
        let isBundle: Bool

        init(pid: Int32) {
            let path = ProcessReader.executable(pid)
            key = ProcessReader.groupKey(path)
            isBundle = key != path
        }
    }

    private struct Counter {
        let start: UInt64
        let ticks: UInt64
        let timestamp: UInt64
        let image: UUID
        let identity: Identity
    }

    private struct Group {
        let name: String
        let bundleURL: URL?
        var pids: [Int32] = []
        var memory: UInt64 = 0
        var cpu: Double = 0
        var gpu: Double = 0

        mutating func add(pid: Int32, memory: UInt64, cpu: Double, gpu: Double) {
            pids.append(pid)
            self.memory += memory
            self.cpu += cpu
            self.gpu += gpu
        }
    }

    private let protectedCPU = ProtectedCPUReader()
    private let cores = Double(max(1, ProcessInfo.processInfo.activeProcessorCount))
    private var counters: [Int32: Counter] = [:]
    private var displayNames: [String: String] = [:]

    func read(gpuActivity: [Int32: Double]?) -> [AppReading] {
        var current: [Int32: Counter] = [:]
        current.reserveCapacity(counters.count)
        var groups: [String: Group] = [:]
        var pids = Set(Self.processIDs())
        if let gpuActivity { pids.formUnion(gpuActivity.keys) }

        var protected: [Int32] = []
        for pid in pids where pid > 0 {
            let gpu = gpuActivity?[pid] ?? 0
            guard let usage = Self.usage(pid) else {
                protected.append(pid)
                continue
            }
            var cpu = 0.0
            let identity: Identity
            // CPU and wall times use the same Mach ticks. Cache paths only
            // across matching starts and executable UUIDs (PID reuse, exec).
            let now = mach_absolute_time()
            let ticks = usage.ri_user_time + usage.ri_system_time
            let image = UUID(uuid: usage.ri_uuid)
            if let old = counters[pid], old.start == usage.ri_proc_start_abstime,
               old.image == image {
                identity = old.identity
                if ticks >= old.ticks, now > old.timestamp {
                    cpu = 100 * Double(ticks - old.ticks) / (Double(now - old.timestamp) * cores)
                }
            } else {
                identity = Identity(pid: pid)
            }
            current[pid] = Counter(start: usage.ri_proc_start_abstime, ticks: ticks,
                                   timestamp: now, image: image, identity: identity)
            groups[identity.key, default: makeGroup(identity)]
                .add(pid: pid, memory: usage.ri_phys_footprint, cpu: cpu, gpu: gpu)
        }

        // Only ask ps about the subset for which native counters were denied.
        let fallback = protectedCPU.read(pids: protected)
        for pid in protected {
            let gpu = gpuActivity?[pid] ?? 0
            guard gpu > 0 || fallback[pid] != nil else { continue }
            let identity = Identity(pid: pid)
            groups[identity.key, default: makeGroup(identity)]
                .add(pid: pid, memory: 0, cpu: fallback[pid] ?? 0, gpu: gpu)
        }

        counters = current
        displayNames = displayNames.filter { groups[$0.key] != nil }
        return groups.map { key, group in
            AppReading(id: key, name: group.name, bundleURL: group.bundleURL,
                       pids: group.pids.sorted(), memoryBytes: group.memory,
                       cpuPercent: min(100, group.cpu), gpuMS: group.gpu)
        }
    }

    /// Keep the outer bundle, even for renderers nested several helper apps deep.
    static func groupKey(_ path: String) -> String {
        guard let suffix = path.range(of: ".app/", options: .caseInsensitive) else { return path }
        return String(path[..<path.index(before: suffix.upperBound)])
    }

    private func makeGroup(_ identity: Identity) -> Group {
        let key = identity.key
        guard identity.isBundle else {
            return Group(name: String(key.split(separator: "/").last ?? "未知进程"), bundleURL: nil)
        }
        let url = URL(fileURLWithPath: key, isDirectory: true)
        let name = displayNames[key]
            ?? (Bundle(url: url)?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? url.deletingPathExtension().lastPathComponent
        displayNames[key] = name
        return Group(name: name, bundleURL: url)
    }

    private static func processIDs() -> [Int32] {
        let estimated = proc_listallpids(nil, 0)
        guard estimated > 0 else { return [] }
        // Reserve space for processes launched between sizing and enumeration.
        var pids = [Int32](repeating: 0, count: Int(estimated) + 128)
        let count = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        return Array(pids.prefix(max(0, Int(count))))
    }

    private static func usage(_ pid: Int32) -> rusage_info_v0? {
        var info = rusage_info_v0()
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: Optional<rusage_info_t>.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V0, $0)
            }
        }
        return status == 0 ? info : nil
    }

    private static func executable(_ pid: Int32) -> String {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        if proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ||
            proc_name(pid, &buffer, UInt32(buffer.count)) > 0 {
            return String(cString: buffer)
        }
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.size
        var mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        if sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0, info.kp_proc.p_comm.0 != 0 {
            return withUnsafeBytes(of: &info.kp_proc.p_comm) {
                String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
            }
        }
        return "进程 \(pid)"
    }
}
