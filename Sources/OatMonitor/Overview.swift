import SwiftUI

struct Overview: View {
    let report: Report
    let history: [SamplePoint]
    let thermal: ThermalFeed
    var body: some View {
        GeometryReader { geo in
            let small = (geo.size.width - 28) * 0.245
            HStack(spacing: 14) {
                MemoryCard(system: report.snapshot.system)
                ProcessorCard(report: report, resource: .cpu, history: history, thermal: thermal)
                    .frame(width: small)
                ProcessorCard(report: report, resource: .gpu, history: history, thermal: thermal)
                    .frame(width: small)
            }
        }
        .frame(height: 185)
    }
}

private struct MemoryCard: View {
    @Environment(\.colorScheme) private var scheme
    let system: SystemReading
    var memory: MemoryReading? { system.memory }
    var pressure: Pressure { system.pressure }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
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
                        Text(memory.map { String(format: "%.1f", Double($0.used) / gigabyte) } ?? "—")
                            .font(.soft(39, .bold)).monospacedDigit()
                        Text("/ " + (memory.map { String(format: "%.0f GB", Double($0.total) / gigabyte) } ?? "—"))
                            .font(.soft(18, .semibold))
                            .foregroundStyle(Palette.muted)
                    }
                    Text("约 \(bytes(memory?.available)) 可用")
                        .font(.soft(13, .medium))
                        .foregroundStyle(Palette.muted)
                        .help("包含可回收的缓存，实际可用量会随系统调度变化")
                }.fixedSize()
                Spacer(minLength: 4)
                Group {
                    if scheme == .dark {
                        Chip()
                    } else {
                        Image(nsImage: Art.bunny)
                            .resizable().interpolation(.high).scaledToFit()
                    }
                }
                .frame(maxWidth: 194, maxHeight: 120)
                .accessibilityHidden(true)
            }.frame(height: 112)
            Spacer(minLength: 5)
            GeometryReader { g in
                let fraction = memory?.fraction ?? 0
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(0xF4DCD6, 0x203C5A))
                    if fraction > 0 {
                        Capsule().fill(LinearGradient(colors: [Color(0xFFA689, 0x377BFE), Color(0xF6819D, 0x3DEBFE)], startPoint: .leading, endPoint: .trailing))
                            .frame(width: g.size.width * fraction)
                    }
                }
            }
            .frame(height: 11)
            .accessibilityHidden(true)
            Spacer(minLength: 5)
            HStack(spacing: 0) {
                Text("已压缩  \(bytes(memory?.compressed))")
                Spacer()
                Text("交换  \(bytes(system.swapBytes))")
                Spacer()
                Text(memory.map { String(format: "已用 %.0f%%", $0.fraction * 100) } ?? "—")
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.cherry)
            }
            .font(.soft(12.5))
            .foregroundStyle(Palette.muted)
            .monospacedDigit()
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(
            LinearGradient(colors: [Color(0xFFF9F1, 0x0D1F35), Color(0xFFE9E5, 0x10294C)], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 22, style: .continuous)
        )
        .panel(.clear, border: Color(0xF0D5C9, 0x185774))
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
                    .font(.soft(36, .bold)).monospacedDigit()
                Text("%").font(.soft(22, .bold)).foregroundStyle(Palette.muted)
            }.padding(.vertical, 6)
            Text(cpu ? "\(ProcessInfo.processInfo.activeProcessorCount) 核处理器" : "共享内存  \(bytes(data.gpu.inUseBytes))")
                .font(.soft(12.5)).foregroundStyle(Palette.muted)
                .help(cpu ? "整机所有逻辑核心合计为 100%" : "GPU 驱动在用的系统内存，和统一内存有重叠")
            Spacer(minLength: 6)
            Sparkline(points: history, resource: resource)
                .frame(height: 47)
                .help("本次监测最近 60 秒，纵轴 0% 至 100%")
        }
        .padding(.horizontal, 18)
        .padding(.top, 20)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .panel(cpu ? Color(0xFFFBF2, 0x10213D) : Color(0xFCF9FF, 0x1B1C3C), border: cpu ? Color(0xF2DEC3, 0x224574) : Color(0xEADFF1, 0x40366B))
    }
}

private struct Sparkline: View {
    let points: [SamplePoint]
    let resource: Resource

    var body: some View {
        Canvas { canvas, size in
            for y in [5.0, size.height / 2, size.height - 5] {
                var rule = Path()
                rule.move(to: CGPoint(x: 0, y: y))
                rule.addLine(to: CGPoint(x: size.width, y: y))
                canvas.stroke(rule, with: .color(resource.color.opacity(0.22)), style: .init(lineWidth: 1, dash: [3, 4]))
            }
            guard let latest = points.last?.date, let start = points.first?.date else { return }
            let period = max(1, latest.timeIntervalSince(start))
            let samples: [CGPoint] = points.compactMap { item in
                guard let value = resource == .cpu ? item.cpu : item.gpu else { return nil }
                let x = size.width - 5 - (size.width - 10) * latest.timeIntervalSince(item.date) / period
                return CGPoint(x: x, y: 5 + (size.height - 10) * (1 - value / 100))
            }
            guard var previous = samples.first, let end = samples.last else { return }
            var line = Path()
            line.move(to: previous)
            for sample in samples.dropFirst() {
                let dx = (sample.x - previous.x) * 0.38
                line.addCurve(to: sample,
                              control1: .init(x: previous.x + dx, y: previous.y),
                              control2: .init(x: sample.x - dx, y: sample.y))
                previous = sample
            }
            var area = line
            area.addLine(to: .init(x: end.x, y: size.height))
            area.addLine(to: .init(x: samples[0].x, y: size.height))
            area.closeSubpath()
            let color = resource.color
            canvas.fill(area, with: .linearGradient(.init(colors: [color.opacity(0.36), color.opacity(0.025)]),
                                                       startPoint: .zero, endPoint: .init(x: 0, y: size.height)))
            canvas.stroke(line, with: .color(color), style: .init(lineWidth: 2.25, lineCap: .round, lineJoin: .round))
            canvas.fill(Path(ellipseIn: .init(x: end.x - 4, y: end.y - 4, width: 8, height: 8)), with: .color(color))
        }
        .accessibilityLabel("最近一分钟的利用率变化")
    }
}
