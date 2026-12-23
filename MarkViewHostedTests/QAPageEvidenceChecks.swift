import XCTest
@testable import MarkView

/// The page-measuring script run on fixture pages: `run` goes through every group of fixtures with one page and one loopback server.
@MainActor final class QAPageEvidenceChecks {
    let server = QAEvidenceServer()
    let page = QAEvidencePage()
    let tinyGif = "data:image/gif;base64,R0lGODlhAQABAAAAACH5BAEKAAEALAAAAAABAAEAAAICTAEAOw=="

    struct Measured {
        var raw: String
        var evidence: QAPageEvidence?
        var seconds: Double
    }

    func run() {
        defer { server.stop(); page.web.stopLoading(); page.web.navigationDelegate = nil; page.window.contentView = nil; page.window.close() }
        checkCleanPage()
        checkSmallText()
        checkContrast()
        checkClippedContent()
        checkClickTargets()
        checkWidePage()
        checkIconOnlyControls()
        checkMouseOnlyElements()
        checkFields()
        checkHeadings()
        checkTypedValues()
        check("request timings: the fixture server is listening on the loopback interface", server.start(), "the server did not start")
        checkRequestTimings()
        checkManyRequests()
        checkIdentifiers()
        checkIdentifiedPages()
        checkUnidentifiedTypedValues()
        checkManyOffenders()
    }

    func check(_ name: String, _ condition: Bool, _ detail: @autoclosure () -> String = "") {
        if !condition { XCTFail("\(name): \(String(detail().prefix(900)))") }
    }

    /// Loads a fixture page, optionally runs some JavaScript on it (typing into fields), and runs the measuring script on it.
    func measure(_ step: String, body: String, bodyStyle: String = "", before: String? = nil) -> Measured {
        let html = """
        <!doctype html><html><head><meta charset="utf-8"><title>Fixture</title>
        <style>body{margin:8px;font:16px/1.4 Helvetica,Arial,sans-serif;color:#111;background:#fff;\(bodyStyle)} button,input,select,textarea{font:inherit}</style></head>
        <body>\(body)</body></html>
        """
        check("\(step): the fixture page loads", page.load(html), page.navigationError ?? "")
        if let before {
            let result = page.eval(before)
            check("\(step): the page was prepared", result.error == nil, result.error ?? "")
        }
        let start = Date()
        let result = page.eval(QAPageEvidence.script)
        let seconds = Date().timeIntervalSince(start)
        let raw = result.value as? String ?? ""
        check("\(step): the script returns a JSON string", result.error == nil && !raw.isEmpty, result.error ?? String(describing: result.value))
        return Measured(raw: raw, evidence: QAPageEvidence.parse(raw), seconds: seconds)
    }

    /// Serves a fixture page from the loopback server, waits until its own script says it is done (`window.qaDone`), and runs the measuring script.
    func measureServed(_ step: String, name: String, script: String) -> Measured {
        server.register(name, html: """
        <!doctype html><html><head><meta charset="utf-8"><title>Fixture</title>
        <style>body{margin:8px;font:16px/1.4 Helvetica,Arial,sans-serif;color:#111;background:#fff}</style></head>
        <body><h1>Orders</h1><p>Ordinary paragraph text.</p><script>window.qaDone = false; \(script)</script></body></html>
        """)
        check("\(step): the served page loads", page.load(url: server.address("/page/\(name)")), page.navigationError ?? "")
        check("\(step): the page's requests finished", page.waitFor("window.qaDone === true"))
        let start = Date()
        let result = page.eval(QAPageEvidence.script)
        let seconds = Date().timeIntervalSince(start)
        let raw = result.value as? String ?? ""
        check("\(step): the script returns a JSON string", result.error == nil && !raw.isEmpty, result.error ?? String(describing: result.value))
        return Measured(raw: raw, evidence: QAPageEvidence.parse(raw), seconds: seconds)
    }

    func verdict(_ evidence: QAPageEvidence?) -> String {
        guard let evidence else { return "(not readable)" }
        return String(decoding: (try? JSONEncoder().encode(evidence)) ?? Data(), as: UTF8.self)
    }
}
