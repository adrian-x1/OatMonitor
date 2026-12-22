import SwiftUI
import FanCore

typealias TemperatureReader = FanCore.TemperatureReader
typealias Temperatures = FanCore.Temperatures

extension Temperatures {
    static let empty = Temperatures(cpu: nil, gpu: nil)
    func value(for resource: Resource) -> Double? {
        switch resource {
        case .memory: nil
        case .cpu: cpu
        case .gpu: gpu
        }
    }

    static func label(_ value: Double?, compact: Bool = false) -> String {
        guard let value, value.isFinite else { return "—" }
        return String(format: compact ? "%.0f°" : "%.1f°C", value)
    }

    static func numericText(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "—" }
        return String(format: "%.1f", value)
    }

    static func thermalColor(_ value: Double?, normal: Color = Palette.ink) -> Color {
        guard let value, value.isFinite else { return normal }
        if value >= 88 { return Color(0xB52745, 0xFF8396) }
        if value >= 75 { return Color(0x9A4E14, 0xFFD082) }
        return normal
    }

    static func plotColor(_ value: Double?, fallback: Color) -> Color {
        guard let value, value.isFinite else { return fallback }
        if value >= 88 { return Palette.hot }
        if value >= 75 { return Palette.warm }
        return fallback
    }
}

struct TemperaturePoint {
    let date: Date
    let values: Temperatures
}

private actor TemperatureSampler {
    private let reader = TemperatureReader()
    func read() -> Temperatures { reader.read() }
}

// The second hand updates only the views that display temperature. Neither
// SwiftUI's leaderboard nor the expensive per-process counters subscribe to it.
@MainActor
final class ThermalFeed: ObservableObject {
    @Published private(set) var current: Temperatures = .empty
    private(set) var history: [TemperaturePoint] = []
    private let sensor = TemperatureSampler()
    private var task: Task<Void, Never>?
    var onSample: ((Temperatures) -> Void)?

    func start() {
        guard task == nil else { return }
        task = Task { [weak self, sensor] in
            let clock = ContinuousClock()
            var next = clock.now
            while !Task.isCancelled {
                let values = await sensor.read()
                guard !Task.isCancelled, let self else { return }
                append(values, at: Date())
                next += .seconds(1)
                if next < clock.now { next = clock.now + .seconds(1) }
                try? await clock.sleep(until: next, tolerance: .milliseconds(35))
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    func append(_ values: Temperatures, at date: Date) {
        if let last = history.last, !(0...3).contains(date.timeIntervalSince(last.date)) {
            history.removeAll(keepingCapacity: true)
        }
        history.append(TemperaturePoint(date: date, values: values))
        history.removeAll { date.timeIntervalSince($0.date) > 60 }
        if history.count > 61 { history.removeFirst(history.count - 61) }
        current = values
        onSample?(values)
    }
}

struct ThermalReadout: View {
    @ObservedObject var feed: ThermalFeed
    let resource: Resource
    var prominent = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let value = feed.current.value(for: resource)
        let ink = Temperatures.thermalColor(value)
        Group {
            if prominent {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(Temperatures.numericText(value))
                        .font(.soft(25, .bold))
                        .foregroundStyle(ink)
                        .contentTransition(.numericText(value: value ?? 0))
                    if value?.isFinite == true {
                        Text("°C")
                            .font(.soft(14, .semibold))
                            .foregroundStyle(Palette.muted)
                    }
                }
                .monospacedDigit()
            } else {
                HStack(spacing: 3) {
                    Image(systemName: "thermometer.medium")
                        .font(.soft(12, .semibold))
                        .foregroundStyle(Temperatures.plotColor(value, fallback: resource.color))
                    Text(Temperatures.label(value))
                        .font(.soft(14, .bold))
                        .foregroundStyle(ink)
                        .monospacedDigit()
                        .contentTransition(.numericText(value: value ?? 0))
                }
            }
        }
        .animation(reduceMotion ? nil : Motion.snappy, value: value)
        .fixedSize()
        .help(value == nil ? "暂时无法读取芯片温度" : "芯片内部温区均值，每秒更新")
        .accessibilityLabel("\(resource == .cpu ? "CPU" : "GPU") 温度 \(Temperatures.label(value))")
    }
}
