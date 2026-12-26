import Foundation

@main
enum Launch {
    @MainActor static func main() {
        if CommandLine.arguments.contains("--sample") {
            sample()
        } else if CommandLine.arguments.dropFirst().first == "--login-item" {
            manageLoginItem(CommandLine.arguments.dropFirst(2).first)
        } else {
            MonitorHost.run()
        }
    }

    private static func manageLoginItem(_ command: String?) {
        guard Bundle.main.bundleIdentifier == "local.nuomi.OatMonitor" else {
            print("请从打包后的糯米监视器.app 运行此命令。")
            exit(1)
        }
        let login = LoginItem()
        do {
            switch command {
            case "on": try login.setEnabled(true)
            case "off": try login.setEnabled(false)
            case nil, "status": break
            default:
                print("--login-item [on|off|status]")
                exit(1)
            }
            switch login.status {
            case .enabled: print("登录时启动已开启")
            case .notRegistered: print("登录时启动已关闭")
            case .requiresApproval: print("需要在系统设置中批准登录项")
            default: print("登录项不可用")
            }
            if command == "on" && login.status != .enabled ||
                command == "off" && login.status != .notRegistered { exit(1) }
        } catch {
            print(error.localizedDescription)
            exit(1)
        }
    }

    static func sample() {
        let power = PowerReader().read(detail: true)
        let charge = ChargeState.read()
        print("PowerUI supported=\(charge.supported), mclLimit=\(charge.limit), enabled=\(charge.enabled)")
        func watts(_ value: Double?) -> String { value.map { String(format: "%.2f W", $0) } ?? "—" }
        print("PDTR \(watts(power.adapter)) · PSTR \(watts(power.system)) · 电池 \(watts(power.battery)) · \(power.displayKey ?? "内建屏幕") \(watts(power.display))")
        print("充电接口 \(power.interface ?? "—") · 最大容量 \(power.health.map { "\($0)%" } ?? "—") · \(power.condition ?? "—")")
        for port in power.usb { print("USB 供电 · \(port.name ?? "端口 \(port.channel)") \(watts(port.watts))") }
        let sampler = Sampler()
        _ = sampler.read()
        Thread.sleep(forTimeInterval: 1.5)
        let data = sampler.read()
        let system = data.system
        let memory = system.memory
        print("内存压力\(system.pressure.caption) · \(bytes(memory?.used)) / \(bytes(memory?.total)) · 已压缩 \(bytes(memory?.compressed)) · 交换 \(bytes(system.swapBytes))")
        print("CPU \(percent(system.cpuPercent)) · GPU \(percent(data.gpu.utilization)) · GPU 在用 \(bytes(data.gpu.inUseBytes))")
        let temps = TemperatureReader().read()
        print("温区均值 · CPU \(Temperatures.label(temps.cpu)) · GPU \(Temperatures.label(temps.gpu))")
        let report = Report(data)
        for ranking in [report.memory, report.cpu, report.gpu] {
            let items = ranking.items.map { "\($0.name) \(ranking.resource.format($0.value))" }
            print("\(ranking.resource.rawValue) · \(items.joined(separator: "，"))")
        }
    }
}

func percent(_ value: Double?) -> String {
    value.map { String(format: "%.1f%%", $0) } ?? "—"
}

let gigabyte = 1_073_741_824.0

func bytes(_ value: UInt64?) -> String {
    guard let value else { return "—" }
    if value >= UInt64(gigabyte) {
        return String(format: "%.2f GB", Double(value) / gigabyte)
    }
    return String(format: "%.0f MB", Double(value) / 1_048_576)
}
