import SwiftUI

/// What the session has to tell above the preview: notices, repairs and problems, and the work in progress.
struct UIStudioBanners: View {
    @Environment(\.palette) private var palette
    @ObservedObject var session: StudioSession
    @Binding var panel: UIStudioView.Panel
    @Binding var showingLog: Bool

    var body: some View {
        noticeBanner
        degradedBanner
        repairedBanner
        problemBanner
        preparingBanner
        lateRulesBanner
        busyBanner
        UIStudioMapBanner(mapper: session.mapping) { session.cancelMapping() }
        screenWorkBanner
    }

    @ViewBuilder private var noticeBanner: some View {
        if let notice = session.notice {
            banner(notice, symbol: "info.circle", color: palette.blue) { session.notice = nil }
        }
    }

    @ViewBuilder private var degradedBanner: some View {
        if session.state == .degraded, !session.limitations.isEmpty {
            banner("Degraded: " + session.limitations.joined(separator: " · "), symbol: "exclamationmark.triangle", color: palette.orange) {
                panel = .environment
            }
        }
    }

    @ViewBuilder private var repairedBanner: some View {
        if let undo = session.repair.repairUndo, session.busy == nil {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "checkmark.circle").uiFont(size: 10).foregroundColor(palette.green)
                Text((undo.automatic ? "Fixed automatically: " : "Fixed: ") + undo.summary)
                    .uiFont(size: 10).foregroundColor(palette.text).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                Spacer()
                Button("Undo") { session.repair.undoRepair() }.controlSize(.small)
                    .help("Write the records back as they were, and load the page again")
                Button { session.repair.dismissRepairNotice() } label: { Image(systemName: "xmark").uiFont(size: 9) }
                    .buttonStyle(.plain).foregroundColor(palette.textDim)
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(palette.bgBanner)
        }
    }

    @ViewBuilder private var problemBanner: some View {
        // A problem Studio repairs by itself is not offered here (it is about to be repaired); one it will not repair again, or any
        // problem when the automatic repair is off, is (REQ-019).
        let offered = session.repair.repairItems(automatic: false).filter { item in
            !session.spec.repairsAutomatically || !session.repair.repairItems(automatic: true).contains { $0.id == item.id }
        }
        if let problem = offered.first, session.busy == nil {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "wrench.and.screwdriver").uiFont(size: 10).foregroundColor(palette.orange)
                Text("The page reported a problem: " + String(problem.text.prefix(160)) + (offered.count > 1 ? " (and \(offered.count - 1) more)" : ""))
                    .uiFont(size: 10).foregroundColor(palette.text).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                Spacer()
                Button("Fix problems") { session.repair.fixProblems() }.controlSize(.small)
                    .help("Repairs what Studio can: signs the test user in, prepares missing rules, corrects simulated records that caused a page error")
                Button("Open Log") { showingLog = true }.controlSize(.small)
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(palette.bgBanner)
        }
    }

    @ViewBuilder private var preparingBanner: some View {
        if session.state == .preparing, session.busy == nil {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(session.stateDetail).uiFont(size: 10).foregroundColor(palette.text).lineLimit(1)
                Spacer()
                Button("Cancel") { session.cancelWork() }.controlSize(.small)
                    .help("Stop preparing; requests without a rule then end in a controlled error")
            }
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(palette.bgBanner)
        }
    }

    @ViewBuilder private var lateRulesBanner: some View {
        if session.rulesArrivedLate {
            HStack(spacing: 8) {
                Image(systemName: "arrow.clockwise.circle").uiFont(size: 10).foregroundColor(palette.blue)
                Text("New simulation rules are ready for requests this page made before they existed. Reload to render it with them.")
                    .uiFont(size: 10).foregroundColor(palette.text).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Reload") { session.reloadPage() }.controlSize(.small)
                    .help("Load this address again: the scenario's data stays, text typed on this page is lost")
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(palette.bgBanner)
        }
    }

    @ViewBuilder private var busyBanner: some View {
        if let busy = session.busy {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(busy + (session.busyDetail.isEmpty ? "" : " — " + session.busyDetail)).uiFont(size: 10).foregroundColor(palette.text).lineLimit(1)
                Spacer()
                Button("Cancel") { session.cancelWork() }.controlSize(.small)
            }
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(palette.bgBanner)
        }
    }

    @ViewBuilder private var screenWorkBanner: some View {
        if let work = session.screenWork {
            HStack(spacing: 8) {
                progress(of: work)
                Text(work.text + (work.total > 0 ? " (\(min(work.done + 1, work.total)) of \(work.total))" : "")).uiFont(size: 10).foregroundColor(palette.text).lineLimit(1)
                Spacer()
                Button("Cancel") { session.cancelScreenWork() }.controlSize(.small)
                    .help("Stop preparing screens: what is prepared stays; the others are prepared when you open them")
            }
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(palette.bgBanner)
        }
    }

    @ViewBuilder private func progress(of work: StudioSession.ScreenWork) -> some View {
        if work.total > 0 {
            ProgressView(value: Double(min(work.done, work.total)), total: Double(work.total)).progressViewStyle(.linear).frame(width: 90)
        } else {
            ProgressView().controlSize(.small)
        }
    }

    private func banner(_ text: String, symbol: String, color: Color, action: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: symbol).uiFont(size: 10).foregroundColor(color)
            Text(text).uiFont(size: 10).foregroundColor(palette.text).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            Spacer()
            Button(action: action) { Image(systemName: "xmark").uiFont(size: 9) }.buttonStyle(.plain).foregroundColor(palette.textDim)
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(palette.bgBanner)
    }
}
