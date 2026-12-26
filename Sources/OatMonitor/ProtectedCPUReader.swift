import Foundation

/// macOS restricts libproc for processes owned by other users, including WindowServer.
/// Use this sample only for PIDs that lack the higher-resolution native counters.
final class ProtectedCPUReader {
    private struct Counter {
        let started: String
        let seconds: Double
    }

    private let cores: Double
    private let executableURL: URL
    private let timeout: TimeInterval
    private var previous: [Int32: Counter] = [:]
    private var lastTime = 0.0

    init(cores: Int = ProcessInfo.processInfo.activeProcessorCount,
         executableURL: URL = URL(fileURLWithPath: "/bin/ps"),
         timeout: TimeInterval = 1.0) {
        self.cores = Double(max(1, cores))
        self.executableURL = executableURL
        self.timeout = max(0.05, timeout)
    }

    private final class ReadResultBox: @unchecked Sendable {
        var data: Data?
    }

    func read(pids: [Int32]) -> [Int32: Double] {
        guard !pids.isEmpty else {
            previous.removeAll()
            return [:]
        }
        let output = Pipe()
        let readHandle = output.fileHandleForReading
        let writeHandle = output.fileHandleForWriting
        let process = Process()
        process.executableURL = executableURL
        process.arguments = ["-p", pids.map(String.init).joined(separator: ","), "-o", "pid=,time=,lstart="]
        process.environment = ["LC_ALL": "C"]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do {
            try process.run()
            try? writeHandle.close()
        } catch {
            try? writeHandle.close()
            try? readHandle.close()
            previous.removeAll()
            return [:]
        }

        // Drain stdout off-thread so a full pipe cannot deadlock and a hung child
        // process cannot block past the timeout.
        let readDone = DispatchSemaphore(value: 0)
        let box = ReadResultBox()
        DispatchQueue.global(qos: .utility).async {
            defer {
                try? readHandle.close()
                readDone.signal()
            }
            box.data = try? readHandle.readToEnd()
        }

        if finished.wait(timeout: .now() + timeout) == .success {
            _ = readDone.wait(timeout: .now() + 0.5)
            if process.terminationStatus == 0,
               let data = box.data,
               let text = String(data: data, encoding: .utf8) {
                return percentages(text, at: ProcessInfo.processInfo.systemUptime)
            }
        } else {
            if process.isRunning { process.terminate() }
            _ = finished.wait(timeout: .now() + 0.2)
            _ = readDone.wait(timeout: .now() + 0.2)
        }
        previous.removeAll()
        return [:]
    }

    func percentages(_ text: String, at now: TimeInterval) -> [Int32: Double] {
        let capacity = (now - lastTime) * cores
        var current: [Int32: Counter] = [:]
        current.reserveCapacity(previous.count)
        var values: [Int32: Double] = [:]
        for line in text.split(separator: "\n") {
            let fields = line.split(maxSplits: 2, whereSeparator: \.isWhitespace)
            guard fields.count == 3, let pid = Int32(fields[0]), pid > 0,
                  let seconds = Self.seconds(fields[1]) else { continue }
            // lstart is stable for the lifetime of the process, even if a PID is reused.
            let start = fields[2].drop(while: \.isWhitespace)
            guard !start.isEmpty else { continue }
            let counter = Counter(started: String(start), seconds: seconds)
            current[pid] = counter
            if let old = previous[pid], old.started == counter.started,
               seconds > old.seconds, capacity > 0 {
                values[pid] = min(100, (seconds - old.seconds) * 100 / capacity)
            }
        }
        previous = current
        lastTime = now
        return values
    }

    /// BSD ps prints cumulative minutes (e.g. 121:12.30). Also accept [days-]hh:mm:ss.
    static func seconds(_ text: Substring) -> Double? {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard (2...3).contains(parts.count), let minutes = UInt(parts[parts.count - 2]),
              let seconds = Double(parts[parts.count - 1]), (0..<60).contains(seconds)
        else { return nil }
        let base = Double(minutes) * 60 + seconds
        if parts.count == 2 { return base }
        let prefix = parts[0].split(separator: "-", omittingEmptySubsequences: false)
        guard minutes < 60, (1...2).contains(prefix.count), let hours = UInt(prefix[prefix.count - 1])
        else { return nil }
        if prefix.count == 1 { return Double(hours) * 3600 + base }
        guard hours < 24, let days = UInt(prefix[0]) else { return nil }
        return Double(days) * 86400 + Double(hours) * 3600 + base
    }
}
