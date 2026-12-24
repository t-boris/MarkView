import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The machine itself: load, memory, uptime and disks.
struct EnvironmentSystemSection: View {
    @Environment(\.palette) private var palette
    let snap: SystemSnapshot
    let history: [DeploymentStore.Sample]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 10, alignment: .top)], spacing: 10) {
                GaugeCard(reading: load)
                GaugeCard(reading: memory)
                GaugeCard(reading: uptime)
            }
            disks
        }
    }

    private var load: GaugeReading {
        GaugeReading(title: "CPU load", value: min(snap.loadPerCPU, 2) / 2, text: String(format: "%.2f per CPU", snap.loadPerCPU),
                     detail: snap.load.map { String(format: "%.2f", $0) }.joined(separator: "  ") + " · \(snap.cpus) CPUs",
                     level: GaugeLevel(warn: snap.loadPerCPU > 1.5, bad: snap.loadPerCPU > 3),
                     series: history.map { min($0.load, 2) / 2 })
    }

    private var memory: GaugeReading {
        GaugeReading(title: "Memory", value: snap.memUsedFraction, text: "\(Int(snap.memUsedFraction * 100)) %",
                     detail: "\(bytes(snap.memUsedKB)) of \(bytes(snap.memTotalKB))",
                     level: GaugeLevel(warn: snap.memUsedFraction > 0.8, bad: snap.memUsedFraction > 0.9),
                     series: history.map(\.memory))
    }

    private var uptime: GaugeReading {
        GaugeReading(title: "Uptime", value: nil, text: SystemProbe.uptimeText(snap.uptimeSeconds), detail: "\(snap.os) \(snap.kernel)\n\(snap.host)",
                     level: GaugeLevel(warn: false, bad: false), series: [])
    }

    private var disks: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("DISKS").uiFont(size: 9, weight: .semibold).foregroundColor(palette.textDim)
            ForEach(snap.disks, id: \.mount) { disk in diskRow(disk) }
        }
        .padding(10).background(palette.bgSidebar).cornerRadius(6)
    }

    private func diskRow(_ disk: SystemSnapshot.Disk) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text(disk.mount).uiFont(size: 11, design: .monospaced).foregroundColor(palette.text).lineLimit(1).truncationMode(.middle).frame(maxWidth: 170, alignment: .leading)
                UsageBar(fraction: Double(disk.percent) / 100, level: GaugeLevel(warn: disk.percent >= 80, bad: disk.percent >= 90))
                Text("\(disk.percent) %").uiFont(size: 10, design: .monospaced).foregroundColor(palette.textDim).frame(width: 40, alignment: .trailing)
            }
            Text("\(bytes(disk.usedKB)) used of \(bytes(disk.sizeKB))").uiFont(size: 9).foregroundColor(palette.textDim)
        }
    }

    private func bytes(_ kb: Int64) -> String { ByteCountFormatter.string(fromByteCount: kb * 1024, countStyle: .binary) }
}

/// Whether a reading asks for attention; `bad` wins over `warn`.
struct GaugeLevel {
    let warn: Bool
    let bad: Bool
}

/// What one gauge card shows.
struct GaugeReading {
    let title: String
    /// The filled part of the bar, 0…1; nil draws no bar.
    let value: Double?
    let text: String
    let detail: String
    let level: GaugeLevel
    let series: [Double]
}

/// One number of the machine, with its bar and recent history.
private struct GaugeCard: View {
    @Environment(\.palette) private var palette
    let reading: GaugeReading

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(reading.title.uppercased()).uiFont(size: 9, weight: .semibold).foregroundColor(palette.textDim)
            Text(reading.text).uiFont(size: 20, weight: .semibold).foregroundColor(reading.level.bad ? palette.red : reading.level.warn ? palette.orange : palette.text)
            if let value = reading.value { UsageBar(fraction: value, level: reading.level) }
            if reading.series.count > 1 { Sparkline(values: reading.series, color: reading.level.bad ? palette.red : reading.level.warn ? palette.orange : palette.blue).frame(height: 22) }
            Text(reading.detail).uiFont(size: 10).foregroundColor(palette.textDim).lineLimit(3)
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading).background(palette.bgSidebar).cornerRadius(6)
    }
}

private struct UsageBar: View {
    @Environment(\.palette) private var palette
    let fraction: Double
    let level: GaugeLevel

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3).fill(palette.bgInput)
                RoundedRectangle(cornerRadius: 3).fill(level.bad ? palette.red : level.warn ? palette.orange : palette.green)
                    .frame(width: max(2, proxy.size.width * CGFloat(min(max(fraction, 0), 1))))
            }
        }.frame(height: 8)
    }
}

/// A small line of recent values (0…1).
private struct Sparkline: View {
    let values: [Double]
    let color: Color

    var body: some View {
        GeometryReader { proxy in
            line(in: proxy.size)
                .stroke(color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }
    }

    private func line(in size: CGSize) -> Path {
        Path { path in
            guard values.count > 1 else { return }
            for (i, v) in values.enumerated() {
                let point = CGPoint(x: size.width * CGFloat(i) / CGFloat(values.count - 1), y: size.height * (1 - CGFloat(min(max(v, 0), 1))))
                if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
        }
    }
}

/// Containers and failed services of the machine.
struct EnvironmentServicesSection: View {
    @Environment(\.palette) private var palette
    let snap: SystemSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if !snap.containers.isEmpty {
                containers
            }
            if !snap.failedUnits.isEmpty {
                Text("FAILED SERVICES").uiFont(size: 9, weight: .semibold).foregroundColor(palette.red).padding(.top, 4)
                ForEach(snap.failedUnits, id: \.self) { Text($0).uiFont(size: 11, design: .monospaced).foregroundColor(palette.red) }
            }
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading).background(palette.bgSidebar).cornerRadius(6)
    }

    @ViewBuilder private var containers: some View {
        Text("CONTAINERS").uiFont(size: 9, weight: .semibold).foregroundColor(palette.textDim)
        ForEach(snap.containers, id: \.name) { c in
            HStack(spacing: 8) {
                Circle().fill(c.status.lowercased().hasPrefix("up") ? palette.green : palette.orange).frame(width: 7, height: 7)
                Text(c.name).uiFont(size: 11, weight: .medium).foregroundColor(palette.text)
                Text(c.image).uiFont(size: 10, design: .monospaced).foregroundColor(palette.textDim).lineLimit(1)
                Spacer()
                Text(c.status).uiFont(size: 10).foregroundColor(palette.textDim)
            }
        }
    }
}

/// The processes that use the machine most.
struct EnvironmentProcessesSection: View {
    @Environment(\.palette) private var palette
    let snap: SystemSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("BUSIEST PROCESSES").uiFont(size: 9, weight: .semibold).foregroundColor(palette.textDim)
            ForEach(snap.processes, id: \.pid) { p in
                HStack {
                    Text(p.name).uiFont(size: 11, design: .monospaced).foregroundColor(palette.text).lineLimit(1)
                    Spacer()
                    Text(String(format: "%.1f %% CPU", p.cpu)).uiFont(size: 10, design: .monospaced).foregroundColor(palette.textDim)
                    Text(String(format: "%.1f %% mem", p.memory)).uiFont(size: 10, design: .monospaced).foregroundColor(palette.textDim)
                }
            }
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading).background(palette.bgSidebar).cornerRadius(6)
    }
}
