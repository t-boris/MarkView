import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The widths of the columns the tables of the AI Usage screen share; a name takes what is left.
private enum UsageColumn {
    static let figure: CGFloat = 66
    static let share: CGFloat = 98
    static let before: CGFloat = 64
    static let action: CGFloat = 62
}

/// A cell of a table of the screen.
private struct UsageCell: View {
    @Environment(\.palette) private var palette
    let text: String
    var width: CGFloat?
    var trailing = false
    var dim = false
    var strong = false

    var body: some View {
        Text(text).uiFont(size: 12, weight: strong ? .semibold : .regular).monospacedDigit().lineLimit(1).truncationMode(.tail)
            .foregroundColor(strong ? palette.textBright : (dim ? palette.textDim : palette.text))
            .frame(width: width, alignment: trailing ? .trailing : .leading)
            .frame(maxWidth: width == nil ? .infinity : nil, alignment: trailing ? .trailing : .leading)
    }
}

/// The rows the person opened, each with a way back, and a way back to everything.
struct AIUsageCrumbs: View {
    @Environment(\.palette) private var palette
    @ObservedObject var model: UsageScreenModel
    let query: UsageQuery

    var body: some View {
        if !query.filters.isEmpty || (query.calls ?? .all) != .all {
            AIUsageFlow(spacing: 6, lineSpacing: 4) {
                Text("Showing only").uiFont(size: 12).foregroundColor(palette.textDim)
                ForEach(Array(query.filters.enumerated()), id: \.offset) { index, filter in
                    crumb(filter.dimension.title, model.name(of: UsageRowKey(filter.value), by: filter.dimension)) {
                        model.change { $0.drop(index) }
                    }
                }
                if let calls = query.calls, calls != .all {
                    crumb("Calls", calls == .notAccepted ? "not accepted" : "failed") { model.change { $0.list(.all) } }
                }
                UsageLink(title: "Show everything") { model.change { $0.showEverything() } }
            }
        }
    }

    private func crumb(_ kind: String, _ name: String, remove: @escaping () -> Void) -> some View {
        HStack(spacing: 6) {
            Text(kind).foregroundColor(palette.textDim)
            Text(name).foregroundColor(palette.textBright).lineLimit(1)
            Button(action: remove) { Image(systemName: "xmark").uiFont(size: 8, weight: .semibold).foregroundColor(palette.textDim) }
                .buttonStyle(.plain).help("Show the other \(kind.lowercased())s too").accessibilityLabel("Remove \(kind) \(name)")
        }
        .uiFont(size: 12)
        .padding(.leading, 9).padding(.trailing, 7).padding(.vertical, 2)
        .background(palette.bgActive)
        .cornerRadius(10)
    }
}

/// The breakdown of what is shown: a table with a row for every value, largest first, or the single calls.
struct AIUsageBreakdown: View {
    @Environment(\.palette) private var palette
    @ObservedObject var model: UsageScreenModel
    let report: UsageReport
    let colours: UsageColours
    @State private var hovered: UsageRowKey?
    /// The breakdown whose long tail the person asked to see.
    @State private var unfolded: UsageDimension?

    /// A breakdown with more values than this shows the largest and says what the rest adds up to.
    private static let fold = 40

    private var query: UsageQuery { report.query }
    private var measure: UsageMeasure { query.measure }

    var body: some View {
        UsagePanel {
            HStack(spacing: 10) {
                Text("Break down by").uiFont(size: 12).foregroundColor(palette.textDim)
                UsageSegments(options: UsageDimension.offered.map { ($0, $0.title) }, current: query.calls == nil ? query.by : nil) { dimension in
                    model.change { $0.breakDown(by: dimension) }
                }
                Spacer(minLength: 8)
                UsageSegments(options: [(true, "Single calls")], current: query.calls != nil) { _ in
                    model.change { $0.list($0.calls == nil ? .all : nil) }
                }
            }
            AIUsageCrumbs(model: model, query: query)
            if query.calls != nil { calls } else { table }
        }
    }

    // MARK: - The table

    private var table: some View {
        let folded = unfolded != query.by && report.rows.count > Self.fold
        let rows = folded ? Array(report.rows.prefix(Self.fold)) : report.rows
        return VStack(alignment: .leading, spacing: 0) {
            header([query.by.title, "New input", "From cache", "Output", "Tokens", "Requests", "Time", "Share", "Before", ""])
            LazyVStack(spacing: 0) {
                ForEach(rows) { row in self.row(row) }
            }
            if folded { rest(Array(report.rows.dropFirst(Self.fold))) }
            total
            if query.by == .work {
                Text("The type of work is declared, never read from a name: by the operation for MarkView's own calls, by the step's type in a "
                     + "Cockpit run, by the hand-off of a feature or a bug. A chat with none of these is classed by what each of its turns did: "
                     + "changed files, Coding; searched the web, Research; only read, Code analysis; used no tool, Conversation.")
                    .uiFont(size: 11.5).foregroundColor(palette.textDim).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
            }
        }
    }

    private func header(_ titles: [String]) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                UsageCell(text: titles[0], dim: true)
                ForEach(1..<7, id: \.self) { UsageCell(text: titles[$0], width: UsageColumn.figure, trailing: true, dim: true) }
                UsageCell(text: titles[7], width: UsageColumn.share, dim: true).padding(.leading, 12)
                UsageCell(text: titles[8], width: UsageColumn.before, trailing: true, dim: true)
                UsageCell(text: titles[9], width: UsageColumn.action, dim: true).padding(.leading, 8)
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            Rectangle().fill(palette.border).frame(height: 1)
        }
    }

    private func figures(_ sum: UsageSum, strong: Bool = false) -> some View {
        HStack(spacing: 0) {
            UsageCell(text: UsageFormat.tokens(max(0, sum.input - sum.cacheRead)), width: UsageColumn.figure, trailing: true, strong: strong)
            UsageCell(text: UsageFormat.tokens(sum.cacheRead), width: UsageColumn.figure, trailing: true, strong: strong)
            UsageCell(text: UsageFormat.tokens(sum.output), width: UsageColumn.figure, trailing: true, strong: strong)
            UsageCell(text: UsageFormat.tokens(sum.tokens), width: UsageColumn.figure, trailing: true, strong: strong)
            UsageCell(text: UsageFormat.count(sum.requests), width: UsageColumn.figure, trailing: true, strong: strong)
            UsageCell(text: UsageFormat.duration(sum.seconds), width: UsageColumn.figure, trailing: true, strong: strong)
        }
    }

    private func row(_ row: UsageRow) -> some View {
        let share = UsageFormat.share(measure.value(of: row.sum), of: measure.value(of: report.now))
        let name = model.name(of: row.key, by: query.by)
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button {
                    model.change { $0.open(row.key.value, project: row.key.project) }
                } label: {
                    HStack(spacing: 0) {
                        HStack(spacing: 7) {
                            RoundedRectangle(cornerRadius: 2).fill(colours.colour(of: row.key)).frame(width: 9, height: 9)
                            Text(name).uiFont(size: 12).foregroundColor(palette.textBright).lineLimit(1).truncationMode(.middle)
                            if let note = model.note(of: row.key, by: query.by) {
                                Text(note).uiFont(size: 10.5).foregroundColor(palette.textDim).lineLimit(1).truncationMode(.head)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        figures(row.sum)
                        HStack(spacing: 6) {
                            GeometryReader { geometry in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(palette.border)
                                    Capsule().fill(palette.accent.opacity(0.75)).frame(width: geometry.size.width * CGFloat(min(100, max(0, share))) / 100)
                                }
                            }
                            .frame(width: 54, height: 5)
                            UsageCell(text: "\(share)%", width: 36)
                        }
                        .frame(width: UsageColumn.share, alignment: .leading).padding(.leading, 12)
                        Group {
                            if report.before != nil {
                                UsageChangeMark(change: UsageChange(now: measure.value(of: row.sum), before: row.before.map(measure.value(of:)) ?? 0),
                                                colours: colours)
                            } else {
                                Text("")
                            }
                        }
                        .uiFont(size: 12).monospacedDigit().lineLimit(1)
                        .frame(width: UsageColumn.before, alignment: .trailing)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Show only \(name)")
                // A stack, so the column keeps its width in a row that offers nothing.
                ZStack(alignment: .leading) { action(for: row) }.frame(width: UsageColumn.action, alignment: .leading).padding(.leading, 8)
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(hovered == row.key ? palette.bgHover : Color.clear)
            .onHover { inside in hovered = inside ? row.key : (hovered == row.key ? nil : hovered) }
            Rectangle().fill(palette.border.opacity(0.45)).frame(height: 1)
        }
    }

    /// What a task's row offers beside being opened: the task itself, or the chats that have none.
    @ViewBuilder
    private func action(for row: UsageRow) -> some View {
        if query.by == .task {
            if row.key.value.isEmpty {
                UsageLink(title: "Show") { model.change { $0.showChatsWithNoTask(of: row.key.project) } }
                    .help("Show the chats that have no task, to assign them")
            } else if let task = model.ownTask(of: row.key) {
                UsageLink(title: "Open") { model.open(task) }.help("Open it in this window")
            }
        }
    }

    private func rest(_ rows: [UsageRow]) -> some View {
        let sum = rows.reduce(into: UsageSum()) { $0.add($1.sum) }
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                HStack(spacing: 8) {
                    Text("and \(UsageFormat.count(rows.count)) more").uiFont(size: 12).foregroundColor(palette.textDim)
                    UsageLink(title: "Show all") { unfolded = query.by }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                figures(sum)
                UsageCell(text: "\(UsageFormat.share(measure.value(of: sum), of: measure.value(of: report.now)))%", width: UsageColumn.share, dim: true)
                    .padding(.leading, 12)
                UsageCell(text: "", width: UsageColumn.before)
                UsageCell(text: "", width: UsageColumn.action).padding(.leading, 8)
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            Rectangle().fill(palette.border.opacity(0.45)).frame(height: 1)
        }
    }

    private var total: some View {
        VStack(spacing: 0) {
            Rectangle().fill(palette.border).frame(height: 1)
            HStack(spacing: 0) {
                UsageCell(text: "Total", strong: true)
                figures(report.now, strong: true)
                UsageCell(text: "100%", width: UsageColumn.share, strong: true).padding(.leading, 12)
                UsageCell(text: "", width: UsageColumn.before)
                UsageCell(text: "", width: UsageColumn.action).padding(.leading, 8)
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
        }
    }

    // MARK: - Single calls

    private static let moment: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.dateFormat = "MMM d HH:mm"
        return formatter
    }()

    private var calls: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    UsageCell(text: "When", width: 92, dim: true)
                    UsageCell(text: "Operation", dim: true)
                    UsageCell(text: "Task", width: 170, dim: true)
                    UsageCell(text: "Model", width: 150, dim: true)
                    UsageCell(text: "Started from", width: 108, dim: true)
                    UsageCell(text: "New input", width: 66, trailing: true, dim: true)
                    UsageCell(text: "From cache", width: 70, trailing: true, dim: true)
                    UsageCell(text: "Output", width: 58, trailing: true, dim: true)
                    UsageCell(text: "Time", width: 62, trailing: true, dim: true)
                    UsageCell(text: "Answer or session", width: 116, dim: true).padding(.leading, 10)
                }
                .padding(.horizontal, 8).padding(.vertical, 5)
                Rectangle().fill(palette.border).frame(height: 1)
            }
            LazyVStack(spacing: 0) {
                ForEach(report.calls, id: \.key) { call in self.call(call) }
            }
            // A call that used a further model, or started a subagent, has a line for each of them.
            Text((report.calls.count >= UsageReport.listedCalls ? "Only the newest \(UsageFormat.count(report.calls.count)) are listed. " : "")
                 + "A call keeps no prompt and no answer: only when, what for, by which model, and what it used.")
                .uiFont(size: 11.5).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true).padding(.top, 8)
        }
    }

    private func call(_ call: UsageEntry) -> some View {
        let task = call.task.map { model.title(of: $0, in: call.project) } ?? "Not assigned"
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                UsageCell(text: Self.moment.string(from: call.started), width: 92)
                HStack(spacing: 6) {
                    Text(UsageScreenModel.operationName(call.operation)).uiFont(size: 12).foregroundColor(palette.text).lineLimit(1)
                    if !call.detail.isEmpty {
                        Text(call.detail).uiFont(size: 10.5).foregroundColor(palette.textDim).lineLimit(1).truncationMode(.middle)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                UsageCell(text: task, width: 170, dim: true)
                UsageCell(text: model.name(of: UsageRowKey(call.model), by: .model), width: 150)
                UsageCell(text: call.source.title, width: 108, dim: true)
                UsageCell(text: UsageFormat.tokens(max(0, call.tokens.input - (call.tokens.cacheRead ?? 0))), width: 66, trailing: true)
                UsageCell(text: UsageFormat.tokens(call.tokens.cacheRead ?? 0), width: 70, trailing: true)
                UsageCell(text: UsageFormat.tokens(call.tokens.output), width: 58, trailing: true)
                UsageCell(text: UsageFormat.duration(call.seconds), width: 62, trailing: true)
                verdict(of: call).frame(width: 116, alignment: .leading).padding(.leading, 10)
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            Rectangle().fill(palette.border.opacity(0.45)).frame(height: 1)
        }
    }

    /// How a call ended and what its answer was worth; a call of a session names the session.
    @ViewBuilder
    private func verdict(of call: UsageEntry) -> some View {
        switch call.outcome {
        case .failed: pill("failed", palette.red)
        case .timeout: pill("timed out", palette.red)
        case .cancelled: pill("stopped", palette.red)
        case .ok:
            switch call.acceptance {
            case .accepted: pill("accepted", palette.green)
            case .repairNeeded: pill("asked again", palette.yellow)
            case .rejected: pill("not accepted", palette.red)
            case nil:
                if call.session.isEmpty {
                    Text("")
                } else {
                    Text("session " + call.session.prefix(8) + "…").uiFont(size: 11.5).foregroundColor(palette.textDim).lineLimit(1)
                        .help(call.session)
                }
            }
        }
    }

    private func pill(_ text: String, _ colour: Color) -> some View {
        Text(text).uiFont(size: 11).foregroundColor(palette.textBright).lineLimit(1)
            .padding(.horizontal, 7).padding(.vertical, 1)
            .background(colour.opacity(0.32))
            .cornerRadius(9)
    }
}

/// The chats of what is shown that nobody gave a task: each is one session of an assistant, and the only thing to assign.
struct AIUsageChats: View {
    @Environment(\.palette) private var palette
    @ObservedObject var model: UsageScreenModel
    let report: UsageReport
    let assign: (UsageChat) -> Void
    @State private var showsAll = false

    private static let fold = 30

    private static let day: DateFormatter = formatter("MMM d")
    private static let clock: DateFormatter = formatter("HH:mm")

    private static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.dateFormat = format
        return formatter
    }

    /// "Dec 29, 14:02–16:40", or "Dec 27 – Dec 29" for a chat that went on for days.
    static func when(_ chat: UsageChat) -> String {
        if UsageQuery.calendar.isDate(chat.first, inSameDayAs: chat.last) {
            let from = clock.string(from: chat.first), to = clock.string(from: chat.last)
            return day.string(from: chat.first) + ", " + (from == to ? from : from + "–" + to)
        }
        return day.string(from: chat.first) + " – " + day.string(from: chat.last)
    }

    var body: some View {
        let chats = showsAll ? report.chats : Array(report.chats.prefix(Self.fold))
        UsagePanel {
            Text("Chats with no task").uiFont(size: 12).foregroundColor(palette.textDim)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    UsageCell(text: "Chat", dim: true)
                    UsageCell(text: "Assistant", width: 104, dim: true)
                    UsageCell(text: "When", width: 150, dim: true)
                    UsageCell(text: "Mostly", width: 136, dim: true)
                    UsageCell(text: "Tokens", width: UsageColumn.figure, trailing: true, dim: true)
                    UsageCell(text: "Requests", width: UsageColumn.figure, trailing: true, dim: true)
                    UsageCell(text: "Time", width: UsageColumn.figure, trailing: true, dim: true)
                    UsageCell(text: "", width: 110).padding(.leading, 10)
                }
                .padding(.horizontal, 8).padding(.vertical, 5)
                Rectangle().fill(palette.border).frame(height: 1)
                LazyVStack(spacing: 0) {
                    ForEach(chats) { chat in row(chat) }
                }
                if chats.count < report.chats.count {
                    HStack(spacing: 8) {
                        Text("and \(UsageFormat.count(report.chats.count - chats.count)) smaller ones").uiFont(size: 12).foregroundColor(palette.textDim)
                        UsageLink(title: "Show all") { showsAll = true }
                    }
                    .padding(.horizontal, 8).padding(.vertical, 5)
                }
            }
            Text("MarkView's own calls for the whole project (X-Ray, Audit, translations) have no task by their nature and stay under Not assigned.")
                .uiFont(size: 11.5).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true).padding(.top, 2)
        }
    }

    private func row(_ chat: UsageChat) -> some View {
        let mine = chat.project == model.project
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                HStack(spacing: 6) {
                    Text(chat.source.title).uiFont(size: 12).foregroundColor(palette.textBright).lineLimit(1)
                    if report.query.scope == .all {
                        Text(UsageScreenModel.projectName(chat.project)).uiFont(size: 10.5).foregroundColor(palette.textDim).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                UsageCell(text: CLITool(rawValue: chat.assistant)?.displayName ?? chat.assistant, width: 104)
                UsageCell(text: Self.when(chat), width: 150)
                UsageCell(text: chat.work.title, width: 136, dim: true)
                UsageCell(text: UsageFormat.tokens(chat.sum.tokens), width: UsageColumn.figure, trailing: true)
                UsageCell(text: UsageFormat.count(chat.sum.requests), width: UsageColumn.figure, trailing: true)
                UsageCell(text: UsageFormat.duration(chat.sum.seconds), width: UsageColumn.figure, trailing: true)
                Group {
                    if mine {
                        UsageLink(title: "Assign…") { assign(chat) }
                    } else {
                        Text("another project").uiFont(size: 11.5).foregroundColor(palette.textDim).lineLimit(1)
                            .help("A chat is assigned to a feature or a bug of its own project, in a window of that project.")
                    }
                }
                .frame(width: 110, alignment: .leading).padding(.leading, 10)
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            Rectangle().fill(palette.border.opacity(0.45)).frame(height: 1)
        }
    }
}

/// Which feature or bug a chat is filed under.
struct AIUsageAssignSheet: View {
    @Environment(\.palette) private var palette
    let summary: String
    let options: [UsageAssignable]
    let assign: (UsageTask) -> Void
    let cancel: () -> Void
    @State private var search = ""
    @State private var chosen: UsageAssignable?

    private var found: [UsageAssignable] {
        let words = search.trimmingCharacters(in: .whitespaces)
        return words.isEmpty ? options : options.filter { $0.title.localizedCaseInsensitiveContains(words) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Assign this chat to a task").uiFont(size: 14, weight: .semibold).foregroundColor(palette.textBright)
            Text(summary + " Its calls move to the task you choose, and so do the calls it makes later; no figure changes.")
                .uiFont(size: 12.5).foregroundColor(palette.textDim).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            if options.isEmpty {
                Text("This project has no feature and no bug to file it under yet.").uiFont(size: 12.5).foregroundColor(palette.text)
                    .padding(.vertical, 12)
            } else {
                TextField("Search features and bugs…", text: $search).textFieldStyle(.roundedBorder).uiFont(size: 12.5)
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(found) { option in
                            Button { chosen = option } label: {
                                HStack(spacing: 8) {
                                    Text(option.title).lineLimit(1).truncationMode(.middle)
                                    Spacer(minLength: 8)
                                    Text(option.note).foregroundColor(chosen == option ? palette.onAccent.opacity(0.8) : palette.textDim).lineLimit(1)
                                }
                                .uiFont(size: 12.5)
                                .foregroundColor(chosen == option ? palette.onAccent : palette.text)
                                .padding(.horizontal, 9).padding(.vertical, 6)
                                .background(chosen == option ? palette.accent : Color.clear)
                                .cornerRadius(5)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(height: 260)
            }
            HStack(spacing: 8) {
                Spacer()
                UsageButton(title: "Cancel", action: cancel).keyboardShortcut(.cancelAction)
                UsageButton(title: "Assign", prominent: true) {
                    if let chosen { assign(chosen.task) }
                }
                .disabled(chosen == nil).opacity(chosen == nil ? 0.5 : 1).keyboardShortcut(.defaultAction)
            }
            .padding(.top, 4)
        }
        .padding(.horizontal, 18).padding(.top, 16).padding(.bottom, 14)
        .frame(width: 520)
        .background(palette.bgSidebar)
    }
}
