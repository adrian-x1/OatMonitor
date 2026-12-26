import Foundation

public enum PowerModeCommand {
    private enum Settings {
        case unified(Int32)
        case legacy(low: Int32?, high: Int32?)

        init?(_ text: String) {
            var keys = [String: Int32]()
            for line in text.split(whereSeparator: \.isNewline) {
                let fields = line.split(whereSeparator: \.isWhitespace)
                guard let name = fields.first, ["powermode", "lowpowermode", "highpowermode"].contains(name) else { continue }
                guard fields.count >= 2, let value = Int32(fields[1]), keys[String(name)] == nil else { return nil }
                keys[String(name)] = value
            }
            if let mode = keys["powermode"] {
                guard (0...2).contains(mode) else { return nil }
                self = .unified(mode)
            } else {
                guard !keys.isEmpty, keys.values.allSatisfy({ $0 == 0 || $0 == 1 }),
                      keys.values.reduce(0, +) <= 1 else { return nil }
                self = .legacy(low: keys["lowpowermode"], high: keys["highpowermode"])
            }
        }

        var value: Int32 {
            switch self {
            case .unified(let mode): return mode
            case .legacy(let low, let high): return low == 1 ? 1 : high == 1 ? 2 : 0
            }
        }

        func commands(for mode: Int32) -> [[String]]? {
            switch self {
            case .unified: return [["-a", "powermode", String(mode)]]
            case .legacy(let low, let high):
                if (mode == 2 && high == nil) || (mode == 1 && low == nil) { return nil }
                var commands = [[String]]()
                if low != nil { commands.append(["-a", "lowpowermode", mode == 1 ? "1" : "0"]) }
                if high != nil { commands.append(["-a", "highpowermode", mode == 2 ? "1" : "0"]) }
                if mode == 1 { commands.reverse() } // Clear high before enabling low.
                return commands
            }
        }
    }

    static func parse(_ text: String) -> Int32? { Settings(text)?.value }

    static func hasHigh(_ text: String) -> Bool {
        text.split(whereSeparator: \.isWhitespace).contains("highpowermode")
    }

    public static func read() -> Int32? {
        run(["-g"], deadline: .now() + 3).flatMap(parse)
    }

    public static func supportsHigh() -> Bool {
        #if arch(arm64)
        return run(["-g", "cap"], deadline: .now() + 3).map(hasHigh) ?? false
        #else
        return false
        #endif
    }

    public static func set(_ mode: Int32) -> String? {
        let deadline = DispatchTime.now() + 3
        return apply(mode, confirmAttempts: 6, retryDelay: { Thread.sleep(forTimeInterval: 0.08) }) {
            run($0, deadline: deadline)
        }
    }

    static func apply(_ mode: Int32, confirmAttempts: Int = 1, retryDelay: () -> Void = {},
                      execute: ([String]) -> String?) -> String? {
        guard (0...2).contains(mode) else { return "无效的电源模式" }
        guard let text = execute(["-g"]), let settings = Settings(text),
              let commands = settings.commands(for: mode) else { return "当前设备不支持此电源模式" }
        if mode == 2 {
            #if arch(arm64)
            guard let caps = execute(["-g", "cap"]), hasHigh(caps) else { return "当前设备不支持高电量模式" }
            #else
            return "当前设备不支持高电量模式"
            #endif
        }
        for arguments in commands {
            guard execute(arguments) != nil else { return "切换电源模式失败或超时" }
        }
        let attempts = max(1, confirmAttempts)
        for attempt in 0..<attempts {
            if let updated = execute(["-g"]), parse(updated) == mode { return nil }
            if attempt + 1 < attempts { retryDelay() }
        }
        return "未能确认电源模式已切换"
    }

    private static func run(_ arguments: [String], deadline: DispatchTime) -> String? {
        runExecutable(URL(fileURLWithPath: "/usr/bin/pmset"), arguments: arguments, deadline: deadline)
    }

    static func runExecutable(_ executableURL: URL, arguments: [String], deadline: DispatchTime) -> String? {
        guard DispatchTime.now() < deadline else { return nil }
        let process = Process(), output = Pipe()
        let readHandle = output.fileHandleForReading
        let writeHandle = output.fileHandleForWriting
        defer { try? readHandle.close() }
        process.executableURL = executableURL
        process.arguments = arguments
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        do {
            try process.run()
            try? writeHandle.close()
        } catch {
            try? writeHandle.close()
            return nil
        }
        guard done.wait(timeout: deadline) == .success else {
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            return nil
        }
        guard process.terminationStatus == 0 else { return nil }
        do {
            let data = try readHandle.readToEnd() ?? Data()
            return String(decoding: data, as: UTF8.self)
        } catch {
            return nil
        }
    }
}
