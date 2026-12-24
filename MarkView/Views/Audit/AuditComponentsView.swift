import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// One component with what the last check found in it.
struct AuditComponentHealth: Identifiable {
    let id: String
    let name: String
    let lines: Int
    let counts: [AuditRuleGroup: Int]
    /// Problems past the high limit.
    let serious: Int
    /// Files with a reason past its high limit that makes them hard for an AI assistant; nil when the run did not measure it.
    let hardFiles: Int?

    var total: Int { counts.values.reduce(0, +) }
    /// Serious problems per 1,000 lines of production code.
    var density: Double { lines > 0 ? Double(serious) * 1000 / Double(lines) : 0 }
    var level: AuditLevel { density > Self.poor ? .high : density > Self.good ? .warning : .ok }

    static let good = 1.0
    static let poor = 3.0

    static func all(run: AuditRun, problems: [AuditProblem], components: AuditComponents.Index) -> [AuditComponentHealth] {
        var lines: [String: Int] = [:]
        for file in run.files where !file.isTest {
            if let id = components.component(of: file.path) { lines[id, default: 0] += file.lines }
        }
        var counts: [String: [AuditRuleGroup: Int]] = [:]
        var serious: [String: Int] = [:]
        for problem in problems {
            guard let id = components.component(of: problem.path) else { continue }
            counts[id, default: [:]][problem.group, default: 0] += 1
            if problem.level == .high { serious[id, default: 0] += 1 }
        }
        var hard: [String: Int] = [:]
        for file in run.readiness?.files ?? [] where file.isHard {
            if let id = components.component(of: file.path) { hard[id, default: 0] += 1 }
        }
        let measured = run.readiness != nil
        return lines.map { AuditComponentHealth(id: $0.key, name: components.name(of: $0.key), lines: $0.value, counts: counts[$0.key] ?? [:],
                                               serious: serious[$0.key] ?? 0, hardFiles: measured ? hard[$0.key] ?? 0 : nil) }
            .sorted { ($1.lines, $0.name) < ($0.lines, $1.name) }
    }
}

/// Splits a rectangle among values so that each gets its share of the area and stays close to a square.
enum AuditTreemap {
    static func layout(_ values: [Double], in rect: CGRect) -> [CGRect] {
        var result = Array(repeating: CGRect.zero, count: values.count)
        func place(_ indices: ArraySlice<Int>, _ rect: CGRect) {
            guard let first = indices.first else { return }
            if indices.count == 1 { result[first] = rect; return }
            let total = indices.reduce(0) { $0 + values[$1] }
            guard total > 0 else { return }
            // The first part takes values until it holds half of the area.
            var sum = 0.0
            var cut = indices.startIndex
            while cut < indices.endIndex - 1, sum + values[indices[cut]] / 2 < total / 2 {
                sum += values[indices[cut]]
                cut += 1
            }
            if cut == indices.startIndex {
                sum = values[first]
                cut += 1
            }
            let share = CGFloat(sum / total)
            if rect.width >= rect.height {
                place(indices[indices.startIndex..<cut], CGRect(x: rect.minX, y: rect.minY, width: rect.width * share, height: rect.height))
                place(indices[cut...], CGRect(x: rect.minX + rect.width * share, y: rect.minY, width: rect.width * (1 - share), height: rect.height))
            } else {
                place(indices[indices.startIndex..<cut], CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height * share))
                place(indices[cut...], CGRect(x: rect.minX, y: rect.minY + rect.height * share, width: rect.width, height: rect.height * (1 - share)))
            }
        }
        place(ArraySlice(Array(values.indices)), rect)
        return result
    }
}

/// The project's components by size and health (Project Audit, REQ-013): a map where the area is the code and the colour
/// is how many serious problems it holds, and the same components as a table by kind of problem.
struct AuditComponentsView: View {
    @Environment(\.palette) private var palette
    @ObservedObject var host: AuditHost
    let run: AuditRun
    let seeComponent: (String, AuditRuleGroup?) -> Void
    /// Opens the AI readiness section on the hard files of a component.
    let seeHardFiles: (String) -> Void

    var body: some View {
        let all = AuditComponentHealth.all(run: run, problems: host.problems, components: host.components)
        VStack(alignment: .leading, spacing: 14) {
            if all.isEmpty {
                AuditPanel(title: "Components") {
                    Text("The components of this project are not known yet. Check everything now works them out the way Code Organism "
                         + "groups its organs.").uiFont(size: 12).foregroundColor(palette.text)
                }
            } else {
                mapPanel(all)
                AuditPanel(title: "") { table(all) }
            }
        }
    }

    private func mapPanel(_ all: [AuditComponentHealth]) -> some View {
        AuditPanel(title: "Components by size and health") {
            map(Array(all.prefix(40)))
            HStack(spacing: 14) {
                legend(.ok, "up to \(Int(AuditComponentHealth.good)) serious problem per 1,000 lines")
                legend(.warning, "up to \(Int(AuditComponentHealth.poor))")
                legend(.high, "more")
                Spacer()
                Text("Area = lines of code. The components are grouped the way Code Organism groups its organs. Click one for its problems.")
                    .uiFont(size: 11).foregroundColor(palette.textDim)
            }
        }
    }

    private func legend(_ level: AuditLevel, _ text: String) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2).fill(palette.color(of: level)).frame(width: 10, height: 10)
            Text(text).uiFont(size: 11).foregroundColor(palette.textDim)
        }
    }

    private func map(_ shown: [AuditComponentHealth]) -> some View {
        GeometryReader { area in
            let rects = AuditTreemap.layout(shown.map { Double(max(1, $0.lines)) }, in: CGRect(origin: .zero, size: area.size))
            ZStack(alignment: .topLeading) {
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, item in
                    tile(item, in: rects[index])
                }
            }
        }
        .frame(height: 300)
    }

    private func tile(_ item: AuditComponentHealth, in rect: CGRect) -> some View {
        Button { seeComponent(item.id, nil) } label: {
            tileLabel(item, in: rect)
        }
        .buttonStyle(.plain)
        .help("\(item.name): \(item.lines.formatted()) lines, \(item.total.formatted()) problems, \(item.serious.formatted()) serious")
        .offset(x: rect.minX + 1, y: rect.minY + 1)
    }

    /// The name and the numbers, as far as the rectangle has room for them.
    private func tileLabel(_ item: AuditComponentHealth, in rect: CGRect) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if rect.width > 56, rect.height > 22 {
                Text(item.name).uiFont(size: 12, weight: .semibold).foregroundColor(.white).lineLimit(1)
            }
            if rect.width > 80, rect.height > 40 {
                Text(item.total == 0 ? "clean" : "\(item.total.formatted()) problems, \(item.serious.formatted()) serious")
                    .uiFont(size: 10.5).foregroundColor(.white.opacity(0.85)).lineLimit(1)
            }
        }
        .padding(7).frame(width: max(0, rect.width - 2), height: max(0, rect.height - 2), alignment: .topLeading)
        .background(palette.color(of: item.level).opacity(0.72))
        .cornerRadius(3).contentShape(Rectangle())
    }

    private func table(_ all: [AuditComponentHealth]) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 0) {
            tableHeader
            ForEach(all) { item in
                Divider().background(palette.border)
                tableRow(item)
            }
        }
    }

    private var tableHeader: some View {
        GridRow {
            Text("Component").uiFont(size: 11).foregroundColor(palette.textDim)
            Text("Lines").uiFont(size: 11).foregroundColor(palette.textDim).gridColumnAlignment(.trailing)
            ForEach(AuditRuleGroup.allCases, id: \.self) { group in
                Text(group.title).uiFont(size: 11).foregroundColor(palette.textDim).gridColumnAlignment(.trailing)
            }
            Text("Serious per 1,000 lines").uiFont(size: 11).foregroundColor(palette.textDim).gridColumnAlignment(.trailing)
            Text("Hard for AI").uiFont(size: 11).foregroundColor(palette.textDim).gridColumnAlignment(.trailing)
                .help("Files with a reason past its high limit that makes them expensive for an AI assistant")
        }
        .padding(.vertical, 5)
    }

    /// The component's files that are hard for an assistant; the number opens them in the AI readiness section.
    @ViewBuilder
    private func hardFilesCell(_ item: AuditComponentHealth) -> some View {
        if let hard = item.hardFiles {
            Button(hard == 0 ? "·" : hard.formatted()) { seeHardFiles(item.id) }.buttonStyle(.plain)
                .uiFont(size: 12).foregroundColor(hard == 0 ? palette.textDim : palette.red).monospacedDigit().disabled(hard == 0)
        } else {
            Text("–").uiFont(size: 12).foregroundColor(palette.textDim).help("This run is from before AI readiness was measured. Run the audit again.")
        }
    }

    private func tableRow(_ item: AuditComponentHealth) -> some View {
        GridRow {
            Button { seeComponent(item.id, nil) } label: {
                HStack(spacing: 7) {
                    Circle().fill(palette.color(of: item.level)).frame(width: 8, height: 8)
                    Text(item.name).uiFont(size: 12, weight: .medium).foregroundColor(palette.textBright).lineLimit(1)
                }
            }
            .buttonStyle(.plain)
            Text(item.lines.formatted()).uiFont(size: 12).foregroundColor(palette.text).monospacedDigit()
            ForEach(AuditRuleGroup.allCases, id: \.self) { group in
                let count = item.counts[group] ?? 0
                Button(count == 0 ? "·" : count.formatted()) { seeComponent(item.id, group) }.buttonStyle(.plain)
                    .uiFont(size: 12).foregroundColor(count == 0 ? palette.textDim : palette.color(of: group)).monospacedDigit()
                    .disabled(count == 0)
            }
            Text(item.density.formatted(.number.precision(.fractionLength(1)))).uiFont(size: 12)
                .foregroundColor(palette.color(of: item.level)).monospacedDigit()
            hardFilesCell(item)
        }
        .padding(.vertical, 6)
    }
}
