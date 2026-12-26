import SwiftUI

/// The menu and the main window share the same legend and physical memory scale.
struct MemorySummary: View {
    let system: SystemReading?
    let compact: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var memory: MemoryReading? { system?.memory }
    private var pressure: Pressure { system?.pressure ?? .unknown }

    private struct Segment: Identifiable {
        let id: String
        let amount: UInt64?
        let color: Color
    }

    private var segments: [Segment] {
        let parts = memory?.breakdown
        return [
            Segment(id: "应用内存", amount: parts?.app, color: Palette.memoryApp),
            Segment(id: "固定内存", amount: parts?.wired, color: Palette.memoryWired),
            Segment(id: "已压缩", amount: parts?.compressed, color: Palette.memoryCompressed)
        ]
    }

    var body: some View {
        let items = segments
        VStack(spacing: 0) {
            HStack {
                Text("统一内存").font(.soft(compact ? 13 : 16, .bold))
                Spacer()
                if !compact, let memory {
                    Text(String(format: "已用 %.0f%%", memory.fraction * 100))
                        .font(.soft(12, .medium))
                        .monospacedDigit()
                        .foregroundStyle(Palette.muted)
                }
                HStack(spacing: 5) {
                    Circle().fill(pressure.ink).frame(width: 5, height: 5)
                    Text("压力" + pressure.caption).font(.soft(compact ? 11 : 12, .semibold))
                }
                .foregroundStyle(pressure.ink)
                .padding(.horizontal, 9)
                .frame(height: compact ? 19 : 23)
                .background(pressure.light, in: Capsule())
            }
            HStack(spacing: 8) {
                usage
                Spacer(minLength: 0)
                Grid(horizontalSpacing: compact ? 12 : 16, verticalSpacing: compact ? 2 : 6) {
                    ForEach(items) { item in
                        GridRow {
                            HStack(spacing: 6) {
                                Circle().fill(item.color).frame(width: 6, height: 6)
                                Text(item.id)
                            }
                            .gridColumnAlignment(.leading)
                            .foregroundStyle(Palette.muted)
                            Text(bytes(item.amount))
                                .gridColumnAlignment(.trailing)
                                .foregroundStyle(Palette.ink.opacity(0.90))
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .font(.soft(compact ? 11 : 13, .medium))
                .fixedSize()
            }
            .monospacedDigit()
            .frame(maxHeight: .infinity)
            bar(items).frame(height: compact ? 7 : 10)
        }
        .padding(.horizontal, compact ? 14 : 20)
        .padding(.vertical, compact ? 10 : 16)
        .frame(height: compact ? 100 : 185)
    }

    private var usage: some View {
        let usedGB = memory.map { Double($0.used) / gigabyte }
        return VStack(alignment: .leading, spacing: compact ? 1 : 5) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(usedGB.map { String(format: "%.1f", $0) } ?? "—")
                    .font(.soft(compact ? 27 : 38, .bold))
                    .contentTransition(.numericText(value: usedGB ?? 0))
                if let memory {
                    Text(String(format: "/ %.0f GB", Double(memory.total) / gigabyte))
                        .font(.soft(compact ? 14 : 18, .semibold))
                        .foregroundStyle(Palette.muted)
                }
            }
            .animation(reduceMotion ? nil : Motion.snappy, value: usedGB)
            .accessibilityElement(children: .combine)
            HStack(spacing: 7) {
                Text("可用 " + bytes(memory?.available))
                    .help("包含可回收的缓存，实际可用量会随系统调度变化")
                if !compact {
                    Text("·")
                    Text("交换 " + bytes(system?.swapBytes))
                }
            }
            .font(.soft(compact ? 11 : 13))
            .foregroundStyle(Palette.muted)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    private func bar(_ items: [Segment]) -> some View {
        GeometryReader { geo in
            let total = Double(memory?.total ?? 0)
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.rail)
                if total > 0 {
                    HStack(spacing: 0) {
                        ForEach(items) { item in
                            let width = geo.size.width * Double(item.amount ?? 0) / total
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(item.color)
                                .padding(.trailing, item.id == items.last?.id ? 0 : min(1.5, width / 4))
                                .frame(width: width)
                        }
                    }
                    .animation(reduceMotion ? nil : Motion.bar, value: memory?.used)
                }
            }
            .clipShape(Capsule())
        }
        .accessibilityHidden(true)
    }
}
