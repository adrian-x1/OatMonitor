import Foundation

struct Snapshot {
    let date: Date
    let system: SystemReading
    let gpu: GPUReading
    let apps: [AppReading]
}

final class Sampler {
    private let system = SystemReader()
    private let gpu = GPUReader()
    private let processes = ProcessReader()

    func read() -> Snapshot {
        let date = Date()
        let metrics = system.read()
        let graphics = gpu.read()
        return Snapshot(date: date, system: metrics, gpu: graphics,
                        apps: processes.read(gpuActivity: graphics.activity))
    }
}
