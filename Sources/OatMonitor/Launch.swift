import Foundation

@main
enum Launch {
    static func main() {
        sample()
    }

    static func sample() {
        let sampler = Sampler()
        _ = sampler.read()
        Thread.sleep(forTimeInterval: 1.5)
        let data = sampler.read()
        let system = data.system
        let memory = system.memory
        print("内存压力\(system.pressure.caption) · \(bytes(memory?.used)) / \(bytes(memory?.total)) · 已压缩 \(bytes(memory?.compressed)) · 交换 \(bytes(system.swapBytes))")
        print("CPU \(percent(system.cpuPercent)) · GPU \(percent(data.gpu.utilization)) · GPU 在用 \(bytes(data.gpu.inUseBytes))")
        for app in data.apps.sorted(by: { $0.memoryBytes > $1.memoryBytes }).prefix(5) {
            print("\(app.name) × \(app.pids.count) · \(bytes(app.memoryBytes)) · CPU \(percent(app.cpuPercent)) · GPU \(Int(app.gpuMS)) ms/s")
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
