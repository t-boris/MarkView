import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The AI Usage tab (feature ai-usage-ledger, REQ-007): what the assistants used, in tokens, requests and time, for this
/// project or for all of them, against the stretch before, by day, week or month, and broken down by type of work, task,
/// model and the rest, down to single calls. Every figure is a sum of the usage ledger.
struct AIUsageView: View {
    @Environment(\.palette) private var palette
    @ObservedObject var model: UsageScreenModel
    @ObservedObject private var intake: SessionUsageIntake
    @WindowStorage(Setting.aiUsageScope) private var keptScope: String
    @WindowStorage(Setting.aiUsagePeriod) private var keptPeriod: String
    @WindowStorage(Setting.aiUsageFirstDay) private var keptFirstDay: Double
    @WindowStorage(Setting.aiUsageLastDay) private var keptLastDay: Double
    @WindowStorage(Setting.aiUsageMeasure) private var keptMeasure: String
    @WindowStorage(Setting.aiUsageStep) private var keptStep: String
    @WindowStorage(Setting.aiUsageBreakdown) private var keptBreakdown: String
    @State private var assigning: UsageChat?
    @State private var pickingDates = false
    @State private var firstDay = Date()
    @State private var lastDay = Date()

    init(model: UsageScreenModel) {
        self.model = model
        _intake = ObservedObject(wrappedValue: model.intake)
    }

    var body: some View {
        VStack(spacing: 0) {
            head
            Rectangle().fill(palette.border).frame(height: 1)
            AIUsageReadingBar(intake: intake)
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(palette.bg)
        .onAppear {
            model.change { $0.kept = kept }
            model.appeared()
        }
        .onDisappear { model.disappeared() }
        .onChange(of: model.query.kept) { keep($0) }
        .sheet(item: $assigning) { chat in
            AIUsageAssignSheet(summary: chatSummary(chat), options: model.assignable,
                               assign: { task in
                                   model.assign(chat, to: task)
                                   assigning = nil
                               },
                               cancel: { assigning = nil })
                .environment(\.palette, palette)
        }
    }

    private var colours: UsageColours {
        UsageColours(series: model.report?.series ?? [], dark: palette.isDark)
    }

    // MARK: - What the window keeps

    private var kept: UsageQuery.Kept {
        UsageQuery.Kept(scope: keptScope, period: keptPeriod, firstDay: keptFirstDay, lastDay: keptLastDay, measure: keptMeasure,
                        step: keptStep, breakdown: keptBreakdown)
    }

    private func keep(_ kept: UsageQuery.Kept) {
        keptScope = kept.scope
        keptPeriod = kept.period
        keptFirstDay = kept.firstDay
        keptLastDay = kept.lastDay
        keptMeasure = kept.measure
        keptStep = kept.step
        keptBreakdown = kept.breakdown
    }

    // MARK: - The bar at the top

    private var head: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                headTitle
                scopeChoice
                periodChoice
                Spacer(minLength: 8)
                measureChoice
                counted
            }
            AIUsageFlow(spacing: 10, lineSpacing: 7) {
                headTitle
                scopeChoice
                periodChoice
                measureChoice
                counted
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var headTitle: some View {
        Text("AI Usage").uiFont(size: 14, weight: .semibold).foregroundColor(palette.textBright).lineLimit(1).fixedSize()
    }

    private var scopeChoice: some View {
        UsageSegments(options: UsageScope.allCases.map { ($0, $0.title) }, current: model.query.scope) { scope in
            model.change { $0.choose(scope, project: model.project) }
        }
    }

    private var periodChoice: some View {
        HStack(spacing: 10) {
            UsageSegments(options: UsagePeriod.offered.map { ($0, $0.title) }, current: model.query.period == .dates ? nil : model.query.period) { period in
                model.change { $0.choose(period) }
            }
            UsageButton(title: datesTitle, prominent: model.query.period == .dates) {
                firstDay = model.query.firstDay
                lastDay = model.query.lastDay
                pickingDates = true
            }
            .fixedSize()
            .popover(isPresented: $pickingDates, arrowEdge: .bottom) { datesPicker.environment(\.palette, palette) }
        }
    }

    private var measureChoice: some View {
        UsageSegments(options: UsageMeasure.allCases.map { ($0, $0.title) }, current: model.query.measure) { measure in
            model.change { $0.measure = measure }
        }
    }

    @ViewBuilder
    private var counted: some View {
        if let report = model.report {
            Text("counted to " + Self.clock.string(from: report.made)).uiFont(size: 11.5).foregroundColor(palette.textDim).lineLimit(1).fixedSize()
                .help("The figures are sums of the usage ledger as it was at this moment. They are read again whenever the ledger changes.")
        }
    }

    private static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private var datesTitle: String {
        guard model.query.period == .dates else { return "Dates…" }
        let calendar = UsageQuery.calendar
        let first = min(model.query.firstDay, model.query.lastDay), last = max(model.query.firstDay, model.query.lastDay)
        let from = UsageScreenModel.dayWords(first, calendar: calendar)
        return calendar.isDate(first, inSameDayAs: last) ? from : from + " – " + UsageScreenModel.dayWords(last, calendar: calendar)
    }

    private var datesPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Show the days from").uiFont(size: 12).foregroundColor(palette.textDim)
            DatePicker("From", selection: $firstDay, in: ...Date(), displayedComponents: .date).labelsHidden()
            Text("to, the last day counted in").uiFont(size: 12).foregroundColor(palette.textDim)
            DatePicker("To", selection: $lastDay, in: ...Date(), displayedComponents: .date).labelsHidden()
            HStack {
                Spacer()
                UsageButton(title: "Show", prominent: true) {
                    model.change {
                        $0.firstDay = firstDay
                        $0.lastDay = lastDay
                        $0.choose(.dates)
                    }
                    pickingDates = false
                }
            }
        }
        .padding(14).frame(width: 230)
    }

    // MARK: - The figures

    @ViewBuilder
    private var content: some View {
        if let report = model.report {
            if let nothing = report.nothing {
                self.nothing(nothing, in: report)
            } else {
                // A pane narrower than the tables' columns scrolls sideways instead of squeezing them.
                let narrowest: CGFloat = report.query.calls == nil ? Self.narrowest : Self.narrowestWithCalls
                ViewThatFits(in: .horizontal) {
                    ScrollView { page(of: report).frame(minWidth: narrowest, idealWidth: narrowest, maxWidth: .infinity) }
                    ScrollView([.vertical, .horizontal]) { page(of: report).frame(width: narrowest) }
                }
            }
        } else {
            VStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Reading the usage ledger…").uiFont(size: 12).foregroundColor(palette.textDim)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// The narrowest the page is laid out: the breakdown's columns and a name beside them; the single calls have more columns.
    private static let narrowest: CGFloat = 860
    private static let narrowestWithCalls: CGFloat = 1100

    private func page(of report: UsageReport) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                UsagePhrases(phrases: model.sentence(for: report), colours: colours, size: 14)
                findings(of: report)
            }
            tiles(of: report)
            AIUsageChart(report: report, colours: colours, step: model.query.step,
                         name: { model.name(of: $0, by: report.query.by) },
                         choose: { step in model.change { $0.step = step } })
            if report.query.showsChatsWithNoTask {
                AIUsageChats(model: model, report: report) { assigning = $0 }
            }
            AIUsageBreakdown(model: model, report: report, colours: colours)
        }
        .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 18)
        .opacity(report.query == model.query ? 1 : 0.55)
    }

    @ViewBuilder
    private func findings(of report: UsageReport) -> some View {
        let found = model.findings(for: report)
        if !found.isEmpty || model.problem != nil {
            VStack(alignment: .leading, spacing: 4) {
                if let problem = model.problem {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("!").uiFont(size: 12.5, weight: .semibold).foregroundColor(palette.red).frame(width: 14)
                        Text("The chat was not assigned: " + problem).uiFont(size: 12.5).foregroundColor(palette.text)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                ForEach(found) { finding in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(finding.warns ? "!" : "i").uiFont(size: 12.5, weight: .semibold)
                            .foregroundColor(finding.warns ? palette.yellow : palette.blue).frame(width: 14)
                        UsagePhrases(phrases: finding.phrases, colours: colours)
                        if let action = finding.action { UsageLink(title: action.title) { model.act(action) } }
                    }
                }
            }
        }
    }

    private func tiles(of report: UsageReport) -> some View {
        let now = report.now, before = report.before
        let fresh = max(0, now.input - now.cacheRead)
        return UsageWeightedRow(weights: [1.5, 1, 1, 1]) {
            tile("Tokens", UsageFormat.tokens(now.tokens)) {
                VStack(alignment: .leading, spacing: 5) {
                    UsageWeightedRow(weights: [fresh, now.cacheRead, now.output].map { CGFloat(max($0, now.tokens / 100)) }, spacing: 2) {
                        RoundedRectangle(cornerRadius: 2).fill(colours.newInput)
                        RoundedRectangle(cornerRadius: 2).fill(colours.cached)
                        RoundedRectangle(cornerRadius: 2).fill(colours.output)
                    }
                    .frame(height: 6)
                    HStack(spacing: 12) {
                        key(colours.newInput, "New input " + UsageFormat.tokens(fresh))
                        key(colours.cached, "Read from cache " + UsageFormat.tokens(now.cacheRead))
                        key(colours.output, "Output " + UsageFormat.tokens(now.output))
                    }
                }
                .padding(.top, 4)
            }
            tile("Requests", UsageFormat.count(now.requests)) {
                detail(before.map { UsageChange(now: Double(now.requests), before: Double($0.requests)) },
                       UsageFormat.tokens(now.tokens / max(1, now.requests)) + " tokens a request")
            }
            tile("Assistant time", UsageFormat.duration(now.seconds)) {
                detail(before.map { UsageChange(now: now.seconds, before: $0.seconds) }, "waited for you " + UsageFormat.duration(now.waited))
            }
            tile("Not accepted or failed", UsageFormat.count(now.notAccepted + now.failed)) {
                detail(nil, UsageFormat.count(now.notAccepted) + " not accepted · " + UsageFormat.count(now.failed) + " failed")
            }
        }
    }

    private func tile<Detail: View>(_ title: String, _ value: String, @ViewBuilder detail: () -> Detail) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).uiFont(size: 11).foregroundColor(palette.textDim)
            Text(value).uiFont(size: 22, weight: .semibold).foregroundColor(palette.textBright).monospacedDigit().lineLimit(1)
            detail()
        }
        .padding(.horizontal, 12).padding(.top, 9).padding(.bottom, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.bgSidebar)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(palette.border, lineWidth: 1))
        .cornerRadius(6)
        .accessibilityElement(children: .combine)
    }

    private func detail(_ change: UsageChange?, _ text: String) -> some View {
        HStack(spacing: 5) {
            if let change {
                UsageChangeMark(change: change, colours: colours)
                Text("·").foregroundColor(palette.textDim)
            }
            Text(text).foregroundColor(palette.textDim).lineLimit(1)
        }
        .uiFont(size: 11.5).monospacedDigit()
    }

    private func key(_ colour: Color, _ text: String) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2).fill(colour).frame(width: 8, height: 8)
            Text(text).uiFont(size: 11.5).foregroundColor(palette.textDim).lineLimit(1)
        }
    }

    // MARK: - Nothing to show

    private func nothing(_ nothing: UsageReport.Nothing, in report: UsageReport) -> some View {
        let period = UsageScreenModel.periodWords(report.query, span: report.span, calendar: UsageQuery.calendar)
        let whose = report.query.scope == .project ? "this project" : "any project"
        return VStack(spacing: 10) {
            switch nothing {
            case .ever:
                Text(report.query.scope == .project ? "Nothing counted for this project yet" : "Nothing counted yet")
                    .uiFont(size: 16, weight: .semibold).foregroundColor(palette.textBright)
                Text("Every call MarkView makes for a project, every assistant tab it opens there and every assistant session started in its "
                     + "folder is counted: tokens, requests and time, by task, model and type of work.")
                    .uiFont(size: 13).foregroundColor(palette.textDim).multilineTextAlignment(.center).lineSpacing(3).frame(maxWidth: 520)
                if report.query.scope == .project {
                    UsageButton(title: "Show all projects") { model.change { $0.choose(.all, project: model.project) } }
                }
            case .inPeriod:
                Text("\(period) nothing was counted for \(whose)").uiFont(size: 16, weight: .semibold).foregroundColor(palette.textBright)
                Text("There are figures of other days.").uiFont(size: 13).foregroundColor(palette.textDim)
                UsageButton(title: "Show all the time counted") { model.change { $0.choose(.all) } }
            case .chosen:
                Text("\(period) nothing was counted in what is chosen").uiFont(size: 16, weight: .semibold).foregroundColor(palette.textBright)
                AIUsageCrumbs(model: model, query: report.query)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Assigning a chat

    private func chatSummary(_ chat: UsageChat) -> String {
        let assistant = CLITool(rawValue: chat.assistant)?.displayName ?? chat.assistant
        return "\(chat.source.title), \(assistant), \(AIUsageChats.when(chat)) · \(UsageFormat.tokens(chat.sum.tokens)) tokens, "
            + "\(UsageFormat.count(chat.sum.requests)) requests, \(UsageFormat.duration(chat.sum.seconds))."
    }
}

/// How far the reading of the assistants' own logs is: on a Mac with months of sessions the first one takes minutes, and the
/// figures grow while it goes.
struct AIUsageReadingBar: View {
    @Environment(\.palette) private var palette
    @ObservedObject var intake: SessionUsageIntake

    /// A reading shorter than this is over before anybody could read the line.
    private static let worthShowing: TimeInterval = 2

    var body: some View {
        if intake.paused {
            line {
                Text("The reading of the assistants' logs is stopped: sessions it has not read are not in the figures.")
                Spacer(minLength: 8)
                UsageButton(title: "Continue") { intake.resume() }
            }
        } else if let reading = intake.reading {
            TimelineView(.periodic(from: reading.began, by: 1)) { moment in
                let elapsed = moment.date.timeIntervalSince(reading.began)
                if elapsed >= Self.worthShowing {
                    line {
                        Text("Reading the assistants' logs")
                        ProgressView(value: Double(reading.bytesRead), total: Double(max(reading.bytes, 1)))
                            .progressViewStyle(.linear).frame(width: 220)
                        Text("\(UsageFormat.count(reading.filesRead)) of \(UsageFormat.count(reading.files)) files").monospacedDigit()
                        Text(Self.clock(elapsed) + " so far" + Self.left(reading, elapsed: elapsed)).foregroundColor(palette.textDim).monospacedDigit()
                        Spacer(minLength: 8)
                        Text("Figures grow as it reads.").foregroundColor(palette.textDim)
                        UsageButton(title: "Pause") { intake.pause() }
                    }
                }
            }
        }
    }

    private func line<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) { content() }
                .uiFont(size: 12).foregroundColor(palette.text).lineLimit(1)
                .padding(.horizontal, 16).padding(.vertical, 7)
                .background(palette.bgBanner)
            Rectangle().fill(palette.border).frame(height: 1)
        }
    }

    static func clock(_ seconds: TimeInterval) -> String {
        let whole = Int(max(0, seconds))
        return "\(whole / 60):" + String(format: "%02d", whole % 60)
    }

    /// What is left at the pace so far, once there is a pace to speak of.
    static func left(_ reading: SessionUsageIntake.Reading, elapsed: TimeInterval) -> String {
        guard reading.bytesRead > 0, reading.bytes > reading.bytesRead, elapsed >= 5 else { return "" }
        let left = elapsed * Double(reading.bytes - reading.bytesRead) / Double(reading.bytesRead)
        if left < 50 { return ", less than a minute left" }
        return ", about \(max(1, Int((left / 60).rounded()))) min left"
    }
}
