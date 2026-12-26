import Foundation

struct USBOutput: Equatable {
    let channel: Int
    let watts: Double
    let name: String?
}

struct PowerSample: Equatable {
    var percentage: Int?
    var connected = false
    var isCharged = false
    var isCharging = false
    var minutes: Int?
    var adapter: Double?
    var system: Double?
    var battery: Double?
    var display: Double?
    var temperature: Double?
    var displayKey: String?
    var usb: [USBOutput] = []
    var adapterRating: Int?
    var interface: String?
    var health: Int?
    var condition: String?
    var cycles: Int?
    var uptime: TimeInterval?

    func remainingMinutes(limit: Int) -> Int? {
        guard let minutes, minutes > 0 else { return nil }
        if !connected { return minutes }
        guard isCharging, let current = percentage, current < limit, limit <= 100 else { return nil }
        return max(1, Int((Double(minutes) * Double(limit - current) / Double(100 - current)).rounded()))
    }

    enum BatteryState { case idle, charging, discharging, unknown }
    var batteryState: BatteryState {
        guard let battery else { return .unknown }
        if abs(battery) < 0.05 && connected { return .idle }
        return battery > 0 ? .charging : .discharging
    }
    var adapterTitle: String {
        !connected && (adapter ?? 0) < 0.05 ? "未接电源" : "充电器输入"
    }
}

struct PowerFlow: Equatable {
    enum Source: Equatable { case adapter(Double), battery(Double) }
    enum Kind: Equatable { case charge, display, usb(USBOutput), system, total }
    struct Row: Equatable {
        let kind: Kind
        let watts: Double
    }
    let source: Source
    let supplement: Double?
    let rows: [Row]
    var supply: Double {
        switch source {
        case .adapter(let w): return w + (supplement ?? 0)
        case .battery(let w): return w
        }
    }
}

struct FlowHistory {
    private var last: (flow: PowerFlow, time: TimeInterval, connected: Bool)?
    private static let adapterFloor = 5.0, batteryFloor = 1.0, residualTolerance = 0.75
    private static let breakdownHoldSeconds = 6.0

    mutating func update(_ s: PowerSample, at time: TimeInterval) -> PowerFlow? {
        let adapter = s.adapter ?? 0
        let discharge = max(0, -(s.battery ?? 0))
        let charge = max(0, s.battery ?? 0)
        let plugged = adapter >= Self.adapterFloor
        guard plugged || discharge >= Self.batteryFloor else { last = nil; return nil }
        let supplement = plugged && discharge >= Self.batteryFloor ? discharge : nil
        let source: PowerFlow.Source = plugged ? .adapter(adapter) : .battery(discharge)
        let budget = plugged ? adapter + (supplement ?? 0) : discharge
        var rows: [PowerFlow.Row] = []
        if charge > 0 { rows.append(.init(kind: .charge, watts: charge)) }
        let display = s.display.flatMap { $0 > 0.05 ? $0 : nil } ?? 0
        let residual = budget - charge - display - s.usb.reduce(0) { $0 + $1.watts }
        if residual < -Self.residualTolerance {
            if let last, last.connected == s.connected,
               (last.flow.supplement != nil) == (supplement != nil),
               time - last.time <= Self.breakdownHoldSeconds {
                switch (last.flow.source, source) {
                case (.adapter, .adapter), (.battery, .battery): return last.flow
                default: break
                }
            }
            last = nil
            if let total = s.system { rows.append(.init(kind: .total, watts: total)) }
        } else {
            if display > 0 { rows.append(.init(kind: .display, watts: display)) }
            for port in s.usb { rows.append(.init(kind: .usb(port), watts: port.watts)) }
            rows.append(.init(kind: .system, watts: max(0, residual)))
        }
        guard !rows.isEmpty else { return nil }
        let flow = PowerFlow(source: source, supplement: supplement, rows: rows)
        if residual >= -Self.residualTolerance { last = (flow, time, s.connected) }
        return flow
    }
}

struct PowerFlowLayout {
    enum Density { case compact, single, double }
    struct Row {
        let height: CGFloat
        let thickness: CGFloat
        var end: CGFloat { min(thickness, max(0, height - 8)) }
        var density: Density { height >= 34 ? .double : height > 22 ? .single : .compact }
    }
    let rows: [Row]
    static let bundle: CGFloat = 75.6
    init(supply: Double, watts: [Double]) {
        let scale = max(supply, watts.reduce(0, +), Double.leastNormalMagnitude)
        var live = watts.indices.filter { watts[$0] > 0 }
        var remaining = Self.bundle
        var widths = Array(repeating: CGFloat.zero, count: watts.count)
        let floor = min(6, remaining / CGFloat(max(1, live.count)))
        // Freeze undersized ribbons first, then redistribute the remaining space.
        while !live.isEmpty {
            let total = live.reduce(0.0) { $0 + watts[$1] }
            let small = live.filter { remaining * watts[$0] / total < floor }
            if small.isEmpty {
                for i in live { widths[i] = remaining * watts[i] / total }
                break
            }
            for i in small { widths[i] = floor; remaining -= floor }
            live.removeAll { small.contains($0) }
        }
        rows = watts.indices.map { Row(height: 16 + 64 * (watts[$0] / scale), thickness: widths[$0]) }
    }
}
