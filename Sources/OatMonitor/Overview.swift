import SwiftUI

struct Overview: View {
    @Environment(\.colorScheme) private var scheme
    let report: Report
    let history: [SamplePoint]
    let thermal: ThermalFeed
    var body: some View {
        GeometryReader { geo in
            let small = (geo.size.width - 28) * 0.245
            HStack(spacing: 14) {
                if scheme == .dark {
                    MemorySummary(system: report.snapshot.system, compact: false)
                        .panel(tint: Palette.rose)
                } else {
                    CreamMemoryCard(system: report.snapshot.system)
                }
                ProcessorCard(report: report, resource: .cpu, history: history, thermal: thermal)
                    .frame(width: small)
                ProcessorCard(report: report, resource: .gpu, history: history, thermal: thermal)
                    .frame(width: small)
            }
        }
        .frame(height: 185)
    }
}

private struct CreamMemoryCard: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let system: SystemReading
    var memory: MemoryReading? { system.memory }
    var pressure: Pressure { system.pressure }

    var body: some View {
        let usedGB = memory.map { Double($0.used) / gigabyte }
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 9) {
                        Label("统一内存", systemImage: Resource.memory.symbol)
                            .labelStyle(TitleLabel(color: .init(0xDA607F, 0x43E9FF)))
                        HStack(spacing: 5) {
                            Circle().fill(pressure.ink).frame(width: 6)
                            Text("压力" + pressure.caption).font(.soft(12, .semibold))
                        }
                        .foregroundStyle(pressure.ink)
                        .fixedSize()
                        .padding(.horizontal, 9)
                        .frame(height: 23)
                        .background(pressure.light, in: Capsule())
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text(usedGB.map { String(format: "%.1f", $0) } ?? "—")
                            .font(.soft(38, .bold))
                            .monospacedDigit()
                            .contentTransition(.numericText(value: usedGB ?? 0))
                        Text("/ " + (memory.map { String(format: "%.0f GB", Double($0.total) / gigabyte) } ?? "—"))
                            .font(.soft(18, .semibold))
                            .foregroundStyle(Palette.muted)
                    }
                    .animation(reduceMotion ? nil : Motion.snappy, value: usedGB)
                    Text("约 \(bytes(memory?.available)) 可用")
                        .font(.soft(13, .medium))
                        .foregroundStyle(Palette.muted)
                        .help("包含可回收的缓存，实际可用量会随系统调度变化")
                }.fixedSize()
                Spacer(minLength: 4)
                Image(nsImage: Art.bunny)
                    .resizable().interpolation(.high).scaledToFit()
                    .frame(maxWidth: 188, maxHeight: 112)
                    .accessibilityHidden(true)
            }.frame(height: 108)
            Spacer(minLength: 5)
            SegmentedMemoryBar(memory: memory)
                .frame(height: 10)
            Spacer(minLength: 5)
            HStack(spacing: 0) {
                HStack(spacing: 5) {
                    Circle().fill(Palette.memoryCompressed).frame(width: 6, height: 6)
                    Text("已压缩  \(bytes(memory?.compressed))")
                }
                Spacer()
                Text("交换  \(bytes(system.swapBytes))")
                Spacer()
                Text(memory.map { String(format: "已用 %.0f%%", $0.fraction * 100) } ?? "—")
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.cherry)
                    .contentTransition(.numericText(value: (memory?.fraction ?? 0) * 100))
            }
            .font(.soft(12.5))
            .foregroundStyle(Palette.muted)
            .monospacedDigit()
            .animation(reduceMotion ? nil : Motion.snappy, value: memory?.used)
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .panel(tint: Palette.rose)
    }
}

private struct SegmentedMemoryBar: View {
    let memory: MemoryReading?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var segments: [(label: String, bytes: UInt64, color: Color)] {
        guard let memory, memory.total > 0 else { return [] }
        let app = memory.used > memory.wired + memory.compressed
            ? memory.used - memory.wired - memory.compressed : 0
        return [
            ("活跃应用", app, Palette.memoryApp),
            ("固定内核", memory.wired, Palette.memoryWired),
            ("已压缩", memory.compressed, Palette.memoryCompressed)
        ].filter { $0.bytes > 0 }
    }

    private var tooltipText: String {
        guard let memory else { return "暂无内存构成数据" }
        let parts = segments.map { "\($0.label) \(bytes($0.bytes))" }
        return (parts + ["可用 \(bytes(memory.available))"]).joined(separator: " · ")
    }

    var body: some View {
        GeometryReader { g in
            let total = Double(memory?.total ?? 0)
            let gap: CGFloat = 2
            let items = segments
            let totalGap = CGFloat(max(0, items.count - 1)) * gap
            let usable = max(0, g.size.width - totalGap)
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.rail)
                if total > 0, !items.isEmpty {
                    HStack(spacing: gap) {
                        ForEach(items.indices, id: \.self) { index in
                            let seg = items[index]
                            let w = max(4, usable * Double(seg.bytes) / total)
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(seg.color)
                                .frame(width: w)
                        }
                    }
                    .clipShape(Capsule())
                    .animation(reduceMotion ? nil : Motion.bar, value: memory?.used)
                }
            }
        }
        .help(tooltipText)
        .accessibilityHidden(true)
    }
}

struct TitleLabel: LabelStyle {
    let color: Color
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 7) {
            configuration.icon.font(.soft(17, .semibold)).foregroundStyle(color)
            configuration.title.font(.soft(15.5, .bold))
        }.fixedSize()
    }
}

private struct ProcessorCard: View {
    let report: Report
    let resource: Resource
    let history: [SamplePoint]
    let thermal: ThermalFeed
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let cpu = resource == .cpu
        let data = report.snapshot
        let load = cpu ? data.system.cpuPercent : data.gpu.utilization
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center) {
                Label(cpu ? "CPU" : "GPU", systemImage: resource.symbol)
                    .labelStyle(TitleLabel(color: resource.color))
                Spacer()
                ThermalReadout(feed: thermal, resource: resource)
            }
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(load.map { String(format: "%.0f", $0) } ?? "—")
                    .font(.soft(36, .bold))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: (load ?? 0).rounded()))
                Text("%").font(.soft(20, .bold)).foregroundStyle(Palette.muted)
            }
            .padding(.top, 8)
            .padding(.bottom, 5)
            .animation(reduceMotion ? nil : Motion.snappy, value: load?.rounded())
            Text(cpu ? "\(ProcessInfo.processInfo.activeProcessorCount) 核处理器" : "共享内存  \(bytes(data.gpu.inUseBytes))")
                .font(.soft(12.5)).foregroundStyle(Palette.muted)
                .help(cpu ? "整机所有逻辑核心合计为 100%" : "GPU 驱动在用的系统内存，和统一内存有重叠")
            Spacer(minLength: 6)
            Sparkline(points: history, resource: resource)
                .frame(height: 50)
                .help("本次监测最近 60 秒，纵轴 0% 至 100%，悬停可查看历史读数")
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .panel(tint: resource.color)
    }
}

private struct Sparkline: View {
    let points: [SamplePoint]
    let resource: Resource
    @State private var hoverX: CGFloat?

    private struct PlotSample {
        let point: CGPoint
        let value: Double
        let age: TimeInterval
    }

    private func computeSamples(in size: CGSize) -> [PlotSample] {
        guard let latest = points.last?.date, let start = points.first?.date else { return [] }
        let period = max(1, latest.timeIntervalSince(start))
        return points.compactMap { item in
            guard let value = resource == .cpu ? item.cpu : item.gpu, value.isFinite else { return nil }
            let age = max(0, latest.timeIntervalSince(item.date))
            let x = points.count == 1
                ? size.width - 5
                : size.width - 5 - (size.width - 10) * age / period
            let y = 5 + (size.height - 10) * (1 - min(100, max(0, value)) / 100)
            return PlotSample(point: CGPoint(x: x, y: y), value: value, age: age)
        }
    }

    var body: some View {
        GeometryReader { geo in
            let samples = computeSamples(in: geo.size)
            let hovered: PlotSample? = hoverX.flatMap { x in
                samples.min { abs($0.point.x - x) < abs($1.point.x - x) }
            }
            ZStack(alignment: .topLeading) {
                Canvas { canvas, size in
                    for y in [5.0, size.height / 2, size.height - 5] {
                        var rule = Path()
                        rule.move(to: CGPoint(x: 0, y: y))
                        rule.addLine(to: CGPoint(x: size.width, y: y))
                        canvas.stroke(rule, with: .color(resource.color.opacity(0.20)), style: .init(lineWidth: 1, dash: [3, 4]))
                    }
                    guard var previous = samples.first?.point, let end = samples.last?.point else { return }
                    let color = resource.color
                    if samples.count >= 2 {
                        var line = Path()
                        line.move(to: previous)
                        for sample in samples.dropFirst() {
                            let dx = (sample.point.x - previous.x) * 0.38
                            line.addCurve(to: sample.point,
                                          control1: .init(x: previous.x + dx, y: previous.y),
                                          control2: .init(x: sample.point.x - dx, y: sample.point.y))
                            previous = sample.point
                        }
                        var area = line
                        area.addLine(to: .init(x: end.x, y: size.height))
                        area.addLine(to: .init(x: samples[0].point.x, y: size.height))
                        area.closeSubpath()
                        canvas.fill(area, with: .linearGradient(.init(colors: [color.opacity(0.34), color.opacity(0.02)]),
                                                                   startPoint: .zero, endPoint: .init(x: 0, y: size.height)))
                        canvas.stroke(line, with: .color(color), style: .init(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                    }
                    if let hovered {
                        var guide = Path()
                        guide.move(to: CGPoint(x: hovered.point.x, y: 2))
                        guide.addLine(to: CGPoint(x: hovered.point.x, y: size.height - 2))
                        canvas.stroke(guide, with: .color(color.opacity(0.45)), style: .init(lineWidth: 1, dash: [2, 2]))
                        canvas.fill(Path(ellipseIn: .init(x: hovered.point.x - 6, y: hovered.point.y - 6, width: 12, height: 12)),
                                    with: .color(color.opacity(0.24)))
                        canvas.fill(Path(ellipseIn: .init(x: hovered.point.x - 3.6, y: hovered.point.y - 3.6, width: 7.2, height: 7.2)),
                                    with: .color(color))
                    } else {
                        canvas.fill(Path(ellipseIn: .init(x: end.x - 6.5, y: end.y - 6.5, width: 13, height: 13)),
                                    with: .color(color.opacity(0.22)))
                        canvas.fill(Path(ellipseIn: .init(x: end.x - 3.6, y: end.y - 3.6, width: 7.2, height: 7.2)),
                                    with: .color(color))
                    }
                }
                if let hovered {
                    let ageText = hovered.age < 1 ? "刚刚" : "\(Int(hovered.age.rounded()))s前"
                    Text("\(ageText) · \(Int(hovered.value.rounded()))%")
                        .font(.soft(10.5, .bold))
                        .monospacedDigit()
                        .foregroundStyle(Palette.ink)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Palette.paper.opacity(0.92), in: Capsule())
                        .overlay { Capsule().strokeBorder(resource.color.opacity(0.45), lineWidth: 0.8) }
                        .offset(x: min(max(0, hovered.point.x - 36), max(0, geo.size.width - 78)), y: -2)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let location): hoverX = location.x
                case .ended: hoverX = nil
                }
            }
        }
        .accessibilityLabel("最近一分钟的利用率变化")
    }
}
