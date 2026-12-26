import Foundation
import WebKit
import XCTest
@testable import MarkView

extension EditorHostTests {
    @MainActor func testCachedInsightPageSecurityAndRendering() throws {
        let deadline = Date().addingTimeInterval(240)
        // The page's own text, exactly as the app writes it: the shipping template into a real cache.
        let fm = FileManager.default
        let sandbox = fm.temporaryDirectory.appendingPathComponent("insight-page-web-tests-\(UUID().uuidString)", isDirectory: true)
        let workspace = sandbox.appendingPathComponent("notes", isDirectory: true)
        try! fm.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: sandbox) }
        let cache = try! InsightCache(workspaceURL: workspace, sessionId: UUID(), pagePolicy: InsightHTMLTemplate.policyKey)

        let pages = InsightHostilePages(cache: cache)
        check(pages.olderPolicy != InsightHTMLTemplate.policy, "the control page carries the older policy")

        let browser = InsightPageBrowser(cache: cache, deadline: deadline)
        defer { browser.closeWindows() }

        // 1. The page under the policy in force.
        let web = browser.open(pages.nodeId)
        browser.spin(5) {
            let s = browser.state(web)
            return s["mermaid"] as? String == "object" && s["chart"] as? String == "function"
        }
        checkLibrariesAndDrawing(web, in: browser)
        checkNothingHostileRuns(web, in: browser)
        // 2. The control: the older policy lets every one of them run.
        checkOlderPolicyLetsItRun(pages.controlId, in: browser)
        XCTAssertLessThan(Date(), deadline, "Insight page test exceeded its deadline")
    }

    private func check(_ condition: Bool, _ message: String, _ detail: String = "", line: UInt = #line) {
        XCTAssertTrue(condition, message + " " + String(detail.prefix(900)), line: line)
    }

    @MainActor private func checkLibrariesAndDrawing(_ web: WKWebView, in browser: InsightPageBrowser) {
        let before = browser.state(web)
        check(before["mermaid"] as? String == "object" && before["chart"] as? String == "function",
              "the bundled libraries load from 'self' (Mermaid and Chart.js are defined)", "\(before)")

        // The bootstrap runs: Mermaid draws the diagram, Chart.js the chart.
        let drawn = browser.js(web, """
            for (let i = 0; i < 200 && !document.querySelector('.mermaid svg'); i++) await new Promise(r => setTimeout(r, 100));
            const svg = document.querySelector('.mermaid svg');
            const chart = window.Chart && window.Chart.getChart(document.getElementById('chart'));
            return JSON.stringify({
                diagram: !!svg, labels: svg ? Array.from(svg.querySelectorAll('.nodeLabel, text')).map(e => e.textContent.trim()).filter(Boolean) : [],
                chart: !!chart, bars: chart ? chart.data.datasets[0].data.length : 0
            });
            """)
        let drawnState = ((try? JSONSerialization.jsonObject(with: Data(drawn.utf8))) as? [String: Any]) ?? [:]
        let labels = (drawnState["labels"] as? [String]) ?? []
        check(drawnState["diagram"] as? Bool == true && labels.contains("Start") && labels.contains("End"), "the page draws the Mermaid diagram with its labels", drawn)
        check(drawnState["chart"] as? Bool == true && drawnState["bars"] as? Int == 2, "the page draws the Chart.js chart from the section's data", drawn)

        // The lightbox opens on a click on an image of a section.
        let lightbox = browser.js(web, """
            document.getElementById('pic').click();
            const lb = document.getElementById('lb');
            return JSON.stringify({ exists: !!lb, on: !!lb && lb.classList.contains('on'), content: !!lb && lb.querySelectorAll('.lb-content img').length });
            """)
        check(lightbox.contains("\"on\":true") && lightbox.contains("\"content\":1"), "a click on an image opens the lightbox (the bootstrap's listeners work)", lightbox)
    }

    @MainActor private func checkNothingHostileRuns(_ web: WKWebView, in browser: InsightPageBrowser) {
        // Nothing the assistant's text or a label carries has run. Handlers fire asynchronously: wait for the broken image to report.
        browser.spin(5) {
            let violations = (browser.state(web)["violations"] as? [String]) ?? []
            return violations.contains { $0.hasPrefix("script-src") && $0.hasSuffix("inline") }
                && violations.contains { $0.hasPrefix("script-src-attr") || $0.hasPrefix("script-src") }
        }
        browser.spin(0.15)
        let after = browser.state(web)
        for (name, key) in [("an inline script in a section", "injected"), ("an onerror handler on an image", "handler"), ("an onload handler on an svg", "svg"),
                            ("a script in the page title", "title"), ("a script in a section title", "sectionTitle"), ("a script in a breadcrumb", "crumb")] {
            check(after[key] as? String == "no", "\(name) does not run", "\(after)")
        }
        let violations = (after["violations"] as? [String]) ?? []
        check(violations.contains { $0.hasPrefix("script-src") && $0.hasSuffix("inline") }, "WebKit reports the injected inline script as a policy violation", "\(violations)")
        check(violations.contains { $0.hasPrefix("script-src-attr") || $0.hasPrefix("script-src") }, "the inline handlers are blocked too", "\(violations)")
        let clicked = browser.js(web, """
            document.getElementById('jslink').click();
            await new Promise(r => setTimeout(r, 300));
            return String(typeof window.__link);
            """)
        check(clicked == "undefined", "a javascript: link does not run when it is clicked", clicked)
    }

    @MainActor private func checkOlderPolicyLetsItRun(_ controlId: UUID, in browser: InsightPageBrowser) {
        let control = browser.open(controlId)
        browser.spin(5) {
            let s = browser.state(control)
            return s["injected"] as? String == "1" && s["handler"] as? String == "1" && s["svg"] as? String == "1"
        }
        let older = browser.state(control)
        _ = browser.js(control, "document.getElementById('jslink').click(); for (let i = 0; i < 40 && window.__link !== 1; i++) await new Promise(r => setTimeout(r, 15)); return ''")
        let olderAfterClick = browser.state(control)
        check(older["injected"] as? String == "1" && older["handler"] as? String == "1" && older["svg"] as? String == "1",
              "control: under the older policy the inline script, the onerror handler and the svg onload do run", "\(older)")
        check(olderAfterClick["link"] as? String == "1", "control: under the older policy a javascript: link runs", "\(olderAfterClick)")
        check((older["violations"] as? [String])?.isEmpty == true, "control: the older policy reports no violation", "\(older)")
    }
}
