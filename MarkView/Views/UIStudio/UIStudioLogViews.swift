import AppKit
import SwiftUI

// MARK: - Log

/// The toolbar's Log button (REQ-011): opens the log drawer under the preview and counts the problems in the log.
struct UIStudioLogButton: View {
    @ObservedObject var log: StudioLog
    @Binding var shown: Bool

    var body: some View {
        Button { shown.toggle() } label: {
            Label(log.problems > 0 ? "Log \(log.problems)" : "Log", systemImage: shown ? "list.bullet.rectangle.fill" : "list.bullet.rectangle")
        }
        .controlSize(.small).fixedSize()
        .help((shown ? "Hide" : "Show") + " the log: navigations and redirects, requests, rule preparations, page events, server output "
              + "and notices" + (log.problems > 0 ? " (\(log.problems) problem\(log.problems == 1 ? "" : "s"))" : ""))
    }
}

/// The log drawer under the preview (REQ-011): the session's entries, newest first, filtered, redacted, selectable.
struct UIStudioLogDrawer: View {
    @Environment(\.palette) private var palette
    @ObservedObject var log: StudioLog
    /// The page errors Fix may be offered for (REQ-017: those of this scenario, also of an earlier page), the ones the assistant judged not
    /// caused by data, whether a sign-in page or requests without a rule are waiting for a repair now, whether anything can be repaired
    /// at all, whether the session is busy, and what an action does (REQ-019).
    var fixable: Set<String> = []
    var notData: Set<String> = []
    var hasSignInWall = false
    var hasMissingRules = false
    var canFixAll = false
    var busy = false
    var act: (StudioProblem.Kind, String) -> Void = { _, _ in }
    var fixAll: () -> Void = {}
    let close: () -> Void
    @State private var filter: Filter = .all

    enum Filter: String, CaseIterable, Identifiable {
        case all = "All", problems = "Problems", requests = "Requests", server = "Server"
        var id: String { rawValue }

        func includes(_ entry: StudioLogEntry) -> Bool {
            switch self {
            case .all: return true
            case .problems: return entry.problem
            case .requests: return entry.kind == .request || entry.kind == .preparation
            case .server: return entry.kind == .server
            }
        }
    }

    private static let time: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    var body: some View {
        let shown = log.entries.filter(filter.includes)
        VStack(spacing: 0) {
            toolbar(shown)
            Divider().background(palette.border)
            if shown.isEmpty {
                Text(log.entries.isEmpty ? "Nothing logged yet." : "No entries match this filter.")
                    .uiFont(size: 10).foregroundColor(palette.textDim)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                entryList(shown)
            }
        }
        .frame(height: 220)
        .background(palette.bg)
        .onAppear { if canFixAll { filter = .problems } }
    }

    private func toolbar(_ shown: [StudioLogEntry]) -> some View {
        HStack(spacing: 8) {
                Text("LOG").uiFont(size: 9, weight: .semibold).foregroundColor(palette.textDim)
                    .help("Every entry is also written to .dde/studio/session.log")
            filterPicker
                Text("\(shown.count) of \(log.entries.count)").uiFont(size: 9).foregroundColor(palette.textDim)
                Button("Fix problems", action: fixAll)
                    .controlSize(.small).disabled(!canFixAll || busy)
                    .help("Repairs every problem Studio can, one after the other: signs the test user in, prepares missing rules, corrects simulated records that caused a page error. Code errors and blocked services are only reported.")
                Spacer()
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(StudioLog.text(shown), forType: .string)
                }
                .controlSize(.small).disabled(shown.isEmpty)
                .help("Copy the entries shown, oldest first, as lines of the log file")
                Button("Clear") { log.clear() }
                    .controlSize(.small).disabled(log.entries.isEmpty)
                    .help("Empty this view; .dde/studio/session.log keeps every line")
                Button(action: close) { Image(systemName: "xmark").uiFont(size: 9) }
                    .buttonStyle(.plain).foregroundColor(palette.textDim)
                    .help("Hide the log")
        }
        .padding(.horizontal, 10).padding(.vertical, 4)
        .background(palette.bgSidebar)
    }

    private var filterPicker: some View {
        Picker("", selection: $filter) {
            ForEach(Filter.allCases) { item in
                Text(item == .problems && log.problems > 0 ? "Problems \(log.problems)" : item.rawValue).tag(item)
            }
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize().controlSize(.small)
        .help("Requests include rule preparations; Problems are errors, failures and requests nothing could answer")
    }

    private func entryList(_ shown: [StudioLogEntry]) -> some View {
        let kinds = Dictionary(uniqueKeysWithValues: log.entries.map { entry in
            (entry.id, StudioProblem.classify(kind: entry.kind, problem: entry.problem, text: entry.text, errorKey: entry.errorKey, notData: notData))
        })
        // One action per problem: on its latest row.
        let newestError = Dictionary(log.entries.compactMap { entry in entry.errorKey.map { ($0, entry.id) } }, uniquingKeysWith: max)
        let newestRules = log.entries.last { kinds[$0.id] == .missingRule }?.id
        let newestSignIn = log.entries.last { kinds[$0.id] == .signInRedirect }?.id
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 1) {
                ForEach(shown.reversed()) { entry in
                    let kind = kinds[entry.id] ?? .other
                    row(entry, kind: kind, offers: offer(entry, kind: kind, newestError: newestError, newestRules: newestRules, newestSignIn: newestSignIn))
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 4)
        }
    }

    /// The action a row carries, if any: the one that fits its kind, on the latest row of its problem, while a repair can still help.
    private func offer(_ entry: StudioLogEntry, kind: StudioProblem.Kind, newestError: [String: Int], newestRules: Int?,
                       newestSignIn: Int?) -> StudioProblem.Action? {
        switch kind {
        case .dataError:
            guard let key = entry.errorKey, fixable.contains(key), newestError[key] == entry.id else { return nil }
            return .fix
        case .missingRule: return hasMissingRules && newestRules == entry.id ? .prepare : nil
        case .signInRedirect: return hasSignInWall && newestSignIn == entry.id ? .signIn : nil
        case .blockedService, .notData, .noise, .other: return nil
        }
    }

    private func row(_ entry: StudioLogEntry, kind: StudioProblem.Kind, offers action: StudioProblem.Action?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(Self.time.string(from: entry.date)).foregroundColor(palette.textDim)
            Text(entry.kind.rawValue).foregroundColor(color(entry.kind)).frame(width: 72, alignment: .leading)
            Text(entry.text).foregroundColor(entry.problem ? palette.red : palette.text)
                .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            if let action {
                Button(action.title) { act(kind, entry.errorKey ?? "") }.controlSize(.mini).disabled(busy)
                    .help(action.help + " Nothing is saved until every correction has been checked.")
            } else if kind == .notData {
                Text("not data").foregroundColor(palette.textDim)
                    .help("The assistant judged that simulated data did not cause this error: look at the code it pointed at.")
            } else if kind == .blockedService {
                Text("blocked service").foregroundColor(palette.textDim)
                    .help("The connection policy blocks this third-party service; nothing Studio repairs can change that.")
            }
        }
        .uiFont(size: 9, design: .monospaced)
        .textSelection(.enabled)
    }

    private func color(_ kind: StudioLogEntry.Kind) -> Color {
        switch kind {
        case .navigation: return palette.blue
        case .request: return palette.green
        case .preparation: return palette.purple
        case .page: return palette.yellow
        case .server: return palette.orange
        case .notice: return palette.cyan
        }
    }
}
