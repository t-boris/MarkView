import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension QABugChecks {
    func checkFiler() async {
        let list = drafts()
        let keys = list.map(\.key)

        // Filing creates each candidate once
        let sink = QABugFakeSink()
        let filer = QABugFiler(sink: sink)
        await checkFilingAgain(list: list, keys: keys, sink: sink, filer: filer)
        // What the sink is given
        let allCreated = await sink.created
        guard allCreated.count == 5 else {
            check("the sink was given five reports to look at", false)
            return
        }
        let report = allCreated[0]
        await checkReportContents(report: report, allCreated: allCreated, list: list)
        await checkExistingBug(list: list, keys: keys)
        await checkOneFailure(list: list, keys: keys)
        await checkFailedLookup(list: list)
        await checkRepeatedCandidate(list: list)
        await checkSimultaneousCalls(list: list)
        await checkCancelledCall(list: list)
    }

    func checkFilingAgain(list: [QABugCandidate], keys: [String], sink: QABugFakeSink, filer: QABugFiler) async {
        let first = await filer.file(list)
        check("every candidate is created, in order", first.count == 5 && first.allSatisfy(isCreated) && first.map(\.key) == keys)
        let createdKeys = await sink.created.map(\.key)
        check("the sink got the candidates in order with the ids it made", createdKeys == keys && first.first?.status == .created(id: "BUG-001"))
        let second = await filer.file(list)
        let createdAfterSecond = await sink.created.count
        check("filing the same candidates again creates nothing", second.allSatisfy(isAlreadyFiled) && createdAfterSecond == 5)
        check("filing again reports the ids the first time made", second.map(\.status) == first.map(\.status).map { status -> QAFilingStatus in
            if case .created(let id) = status { return .alreadyFiled(id: id) }
            return status
        })
        let other = QABugFiler(sink: sink)
        let third = await other.file(list)
        let createdAfterThird = await sink.created.count
        check("a new filer on the same sink also creates nothing", third.allSatisfy(isAlreadyFiled) && createdAfterThird == 5)
        let nothing = await filer.file([])
        check("filing nothing files nothing", nothing.isEmpty)
    }

    func checkReportContents(report: QABugReport, allCreated: [QABugReport], list: [QABugCandidate]) async {
        check("the report has the candidate's title, severity and the key as a field",
              report.title == list[0].title && report.severity == list[0].severity && report.fields.contains(QABugField(key: "qa_key", value: list[0].key)))
        check("the report has the run and the outcome as fields",
              report.fields.contains(QABugField(key: "qa_run", value: "20261109-101500-ab12")) && report.fields.contains(QABugField(key: "qa_outcome", value: "failed")))
        check("a finding's report has the outcome defect", allCreated.last?.fields.contains(QABugField(key: "qa_outcome", value: "defect")) == true)
        check("the report says where it came from", report.provenance == "Created by End-to-End QA from run 20261109-101500-ab12")
        check("a report without pictures has the candidate's body as it is", list[1].pictures.isEmpty && allCreated[1].body == list[1].body)
    }

    func checkExistingBug(list: [QABugCandidate], keys: [String]) async {
        // A bug that exists already
        let known = QABugFakeSink()
        await known.setPreexisting([keys[1]: "BUG-042"])
        let partly = await QABugFiler(sink: known).file(list)
        let knownCreated = await known.created.count
        check("a key a report names already is not created again, whatever its status",
              partly[1].status == .alreadyFiled(id: "BUG-042") && partly.filter(isCreated).count == 4 && knownCreated == 4)
    }

    func checkOneFailure(list: [QABugCandidate], keys: [String]) async {
        // One failure does not stop the others
        let flaky = QABugFakeSink()
        await flaky.setFailing([keys[1]])
        let flakyFiler = QABugFiler(sink: flaky)
        let attempt = await flakyFiler.file(list)
        check("a candidate that cannot be written is reported as failed and the others are created",
              attempt.map(isCreated) == [true, false, true, true, true] && attempt[1].status == .failed("disk full"))
        await flaky.setFailing([])
        let retry = await flakyFiler.file(list)
        let flakyCreated = await flaky.created.count
        check("filing again creates only what failed", retry.map(isCreated) == [false, true, false, false, false] && retry.filter(isAlreadyFiled).count == 4 && flakyCreated == 5)
    }

    func checkFailedLookup(list: [QABugCandidate]) async {
        // The look-up fails
        let blind = QABugFakeSink()
        await blind.setLookupFails(true)
        let blindResults = await QABugFiler(sink: blind).file(list)
        let blindCreated = await blind.created.count
        check("when the existing reports cannot be read nothing is filed", blindResults.allSatisfy(isFailed) && blindCreated == 0)
        check("the failure says why", blindResults.first.map { if case .failed(let message) = $0.status { return message.contains("the folder is locked") && message.contains("nothing was filed") } else { return false } } == true)
    }

    func checkRepeatedCandidate(list: [QABugCandidate]) async {
        // The same candidate twice in one call
        let doubled = QABugFakeSink()
        let twice = await QABugFiler(sink: doubled).file([list[0], list[0]])
        let doubledCreated = await doubled.created.count
        check("a candidate given twice in one call is created once", twice.map(isCreated) == [true, false] && isAlreadyFiled(twice[1]) && doubledCreated == 1)
        let doubledFailing = QABugFakeSink()
        await doubledFailing.setFailing([list[0].key])
        let twiceFailing = await QABugFiler(sink: doubledFailing).file([list[0], list[0]])
        check("a failed candidate given twice is reported failed twice and tried once", twiceFailing.count == 2 && twiceFailing.allSatisfy(isFailed) && twiceFailing[0].status == twiceFailing[1].status)
    }

    func checkSimultaneousCalls(list: [QABugCandidate]) async {
        // Two calls at the same time
        let slowSink = QABugFakeSink()
        await slowSink.setDelay(create: 60_000_000)
        let slowFiler = QABugFiler(sink: slowSink)
        async let one = slowFiler.file(list)
        async let two = slowFiler.file(list)
        let both = await [one, two]
        let slowCreated = await slowSink.created.count
        check("two calls at the same time create each report once", slowCreated == 5)
        check("one of two simultaneous calls creates and the other finds", both.map { $0.filter(isCreated).count }.sorted() == [0, 5] && both.map { $0.filter(isAlreadyFiled).count }.sorted() == [0, 5])
    }

    func checkCancelledCall(list: [QABugCandidate]) async {
            // Cancelled
            let waiting = QABugFakeSink()
            await waiting.setDelay(lookup: 300_000_000)
            let cancelFiler = QABugFiler(sink: waiting)
            let task = Task { await cancelFiler.file(list) }
            try? await Task.sleep(nanoseconds: 30_000_000)
            task.cancel()
            let cancelled = await task.value
            let waitingCreated = await waiting.created.count
            check("a cancelled call creates nothing and says so", cancelled.allSatisfy(isFailed) && cancelled.first?.status == .failed("Filing was cancelled.") && waitingCreated == 0)

        // MARK: Pictures
    }
}
