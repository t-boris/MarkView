import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// MARK: - Fallback limit form (DEC-014)

struct FallbackLimitForm: View {
    @Environment(\.palette) private var palette
    let agent: CLITool
    @ObservedObject var tracker: AgentUsageTracker
    let recordsCost: Bool
    let done: () -> Void

    @State private var valueText = ""
    @State private var unit = UsageUnit.tokens
    @State private var anchor = Date()
    /// Index into `LimitPeriod.presets`, or -1 for a custom period.
    @State private var preset = 0
    @State private var customCount = 12
    @State private var customInDays = false
    @State private var loaded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Limit for \(agent.displayName)").uiFont(size: 11, weight: .semibold)
            valueRow
            if !recordsCost {
                Text("\(agent.displayName)'s logs record no cost, so the limit is in tokens.")
                    .uiFont(size: 9).foregroundColor(palette.textDim)
            }
            DatePicker("Window starts", selection: $anchor, displayedComponents: [.date, .hourAndMinute])
                .uiFont(size: 10)
            periodRow
            if preset == -1 { customPeriodRow }
            if let limit {
                let window = limit.window(containing: Date())
                Text("Current window: \(Self.windowFormatter.string(from: window.start)) – \(Self.windowFormatter.string(from: window.end))")
                    .uiFont(size: 9).foregroundColor(palette.textDim)
            }
            buttonRow
        }
        .onAppear(perform: load)
    }

    private var valueRow: some View {
        HStack {
            TextField(unit == .tokens ? "e.g. 50M" : "e.g. 20", text: $valueText).textFieldStyle(.roundedBorder)
            Picker("", selection: $unit) {
                Text("tokens").tag(UsageUnit.tokens)
                Text("USD").tag(UsageUnit.usd).disabled(!recordsCost)
            }
            .labelsHidden().fixedSize()
        }
    }

    private var periodRow: some View {
        HStack {
            Text("Resets every").uiFont(size: 10)
            Picker("", selection: $preset) {
                ForEach(LimitPeriod.presets.indices, id: \.self) { index in
                    Text(LimitPeriod.presets[index].title).tag(index)
                }
                Text("Custom").tag(-1)
            }
            .labelsHidden().fixedSize()
        }
    }

    private var customPeriodRow: some View {
        HStack {
            TextField("", value: $customCount, format: .number).textFieldStyle(.roundedBorder).frame(width: 60)
            Picker("", selection: $customInDays) {
                Text("hours").tag(false)
                Text("days").tag(true)
            }
            .labelsHidden().fixedSize()
        }
    }

    private var buttonRow: some View {
        HStack {
            if AgentUsageTracker.limit(for: agent) != nil {
                Button("Clear limit") {
                    tracker.setLimit(nil, for: agent)
                    done()
                }
            }
            Spacer()
            Button("Cancel", action: done).keyboardShortcut(.cancelAction)
            Button("Save") {
                tracker.setLimit(limit, for: agent)
                done()
            }
            .keyboardShortcut(.defaultAction)
            .disabled(limit == nil)
        }
        .uiFont(size: 10)
    }

    private var period: LimitPeriod {
        if preset >= 0 && preset < LimitPeriod.presets.count { return LimitPeriod.presets[preset] }
        return customInDays ? .days(customCount) : .hours(customCount)
    }

    /// The limit as entered, or nil while it is not valid.
    private var limit: FallbackLimit? {
        guard let value = Self.parse(valueText) else { return nil }
        let limit = FallbackLimit(value: value, unit: recordsCost ? unit : .tokens, anchor: anchor, period: period)
        return limit.isValid ? limit : nil
    }

    /// "50M", "500k", "1.5b", "20".
    private static func parse(_ text: String) -> Double? {
        var string = text.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: ",", with: "")
        var factor = 1.0
        if let last = string.last, let multiplier = ["k": 1e3, "m": 1e6, "b": 1e9][String(last)] {
            factor = multiplier
            string.removeLast()
        }
        guard let value = Double(string.trimmingCharacters(in: .whitespaces)) else { return nil }
        return value * factor
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        // The anchor defaults to now when the form is first opened (DEC-014).
        guard let existing = AgentUsageTracker.limit(for: agent) else { return }
        valueText = existing.unit == .tokens ? String(format: "%.0f", existing.value) : String(format: "%g", existing.value)
        unit = existing.unit
        anchor = existing.anchor
        if let index = LimitPeriod.presets.firstIndex(of: existing.period) {
            preset = index
        } else {
            preset = -1
            switch existing.period {
            case .hours(let n): customCount = n; customInDays = false
            case .days(let n): customCount = n; customInDays = true
            case .months(let n): customCount = n * 30; customInDays = true
            }
        }
    }

    private static let windowFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter
    }()
}
