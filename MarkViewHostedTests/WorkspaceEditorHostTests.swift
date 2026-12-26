import AppKit
import WebKit
import XCTest
@testable import MarkView

extension EditorHostTests {
    @MainActor func testDataViewersWithRealSchemeHandler() throws {
        let editor = try XCTUnwrap(Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Editor"))
            .deletingLastPathComponent().path
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("tools/tests/fixtures/data", isDirectory: true).standardizedFileURL.path
        let handler = DataFileSchemeHandler()
        handler.isAllowed = { $0.standardizedFileURL.path.hasPrefix(fixtures + "/") }
        let bridge = RecordingScriptHandler()
        let page = try HostedEditorPage(editor: editor, bridge: bridge) { $0.setURLSchemeHandler(handler, forURLScheme: "markview-data") }
        defer { page.close() }
        let viewers = DataViewerChecks(page: page, bridge: bridge, fixtures: fixtures)
        viewers.waitForViewers()
        viewers.csvTable()
        viewers.textTables()
        viewers.binaryTables()
        viewers.spreadsheetAndArrowTables()
        viewers.avroTables()
        viewers.mappedAvroAndOpenDocument()
        viewers.logViewer()
        viewers.structuredEditing()
        viewers.explainFromStructuredSources()
        viewers.auditNotes()
        viewers.notesAndUnknownFiles()
        viewers.explainFromViewers()
    }
}

/// The data viewers of the editor page, opened on the fixture files.
@MainActor private struct DataViewerChecks {
    let page: HostedEditorPage
    let bridge: RecordingScriptHandler
    let fixtures: String

    private func check(_ condition: Bool, _ message: String, _ detail: String = "", file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(condition, "\(message): \(detail.prefix(400))", file: file, line: line)
    }

    private func spin(_ seconds: TimeInterval, until done: () -> Bool = { false }) { page.spin(seconds, until: done) }
    private func js(_ body: String) -> String { page.js(body) }

    /// Open a fixture in the data viewer and wait until its grid or log is shown.
    func open(_ name: String, _ kind: String) -> String {
        let src = "markview-data://" + fixtures + "/" + name
        return js("""
        window.setDataContent({ src: \(String(reflecting: src)), kind: '\(kind)', name: '\(name)', reload: false });
        const c = document.getElementById('data-container');
        for (let i = 0; i < 200; i++) {
          if (c.querySelector('.dv-grid tbody tr[data-row], .dv-log .ln[data-pos], .dv-msg.error:not(:empty)')) break;
          await new Promise(r => setTimeout(r, 50));
        }
        return c.innerText;
        """)
    }

    private func structured(_ name: String, _ type: String) {
        let content = try! String(contentsOfFile: fixtures + "/" + name, encoding: .utf8)
        let literal = String(data: try! JSONSerialization.data(withJSONObject: [content]), encoding: .utf8)!
        _ = js("window.setStructuredContent(\(literal)[0], '\(type)'); return 'ok';")
    }

    /// The payload of the last message the page sent about its source view.
    private func lastCodeRequest() -> [String: Any]? {
        bridge.messages.last { $0["type"] as? String == "code" }?["payload"] as? [String: Any]
    }

    func waitForViewers() {
        spin(15) { page.isLoaded }
        check(js("return typeof window.setDataContent") == "function", "the data viewers are on the page")
    }

    func csvTable() {
        var text = open("plants.csv", "table")
        check(text.contains("40 rows") && text.contains("height_cm") && text.contains("Basil"), "CSV: rows and header", text)
        text = js("""
        const c = document.getElementById('data-container');
        c.querySelector('.dv-sqlbtn').click();
        c.querySelector('.dv-sql textarea').value = 'SELECT plant, COUNT(*) AS n FROM data GROUP BY plant ORDER BY plant';
        c.querySelector('.dv-run').click();
        for (let i = 0; i < 60 && !c.querySelector('.dv-grid').innerText.includes('Basil\\t10'); i++) await new Promise(r => setTimeout(r, 15));
        return c.querySelector('.dv-grid').innerText;
        """)
        check(text.contains("Basil\t10") && text.contains("Tomato\t10"), "CSV: SQL with GROUP BY", text)
        _ = open("plants.csv", "table")
        text = js("""
        const c = document.getElementById('data-container');
        const input = c.querySelectorAll('thead input')[2]; input.value = '>45'; input.dispatchEvent(new Event('change'));
        for (let i = 0; i < 60 && !c.querySelector('.dv-count').textContent.startsWith('5 rows'); i++) await new Promise(r => setTimeout(r, 15));
        c.querySelectorAll('thead tr:first-child th[data-col]')[2].click(); await new Promise(r => setTimeout(r, 30));
        c.querySelectorAll('thead tr:first-child th[data-col]')[2].click();
        for (let i = 0; i < 60 && c.querySelector('tbody tr[data-row] td:nth-child(4)').textContent !== '50'; i++) await new Promise(r => setTimeout(r, 15));
        return c.querySelector('.dv-count').textContent + '|' + c.querySelector('tbody tr[data-row] td:nth-child(4)').textContent;
        """)
        check(text.hasPrefix("5 rows") && text.hasSuffix("|50"), "CSV: numeric filter >45 and descending sort", text)
        text = js("""
        const c = document.getElementById('data-container');
        c.querySelectorAll('thead tr:first-child th[data-col]')[2].click();
        await new Promise(r => setTimeout(r, 30));
        c.querySelector('.dv-stats').click();
        return c.querySelector('.dv-side').innerText;
        """)
        check(text.contains("Distinct") && text.contains("Max"), "CSV: column statistics", text)
    }

    func textTables() {
        var text = ""
        text = open("plants.tsv", "table")
        check(text.contains("5 rows") && text.contains("Mint"), "TSV", text)
        text = open("events.jsonl", "table")
        check(text.contains("meta.h") && text.contains("6 rows"), "JSON Lines: nested objects become dotted columns", text)
        text = open("session.har", "table")
        check(text.contains("GET") && text.contains("https://garden.example/api/plants") && text.contains("200"), "HAR: one row per request", text)
    }

    func binaryTables() {
        var text = ""
        text = open("plants.parquet", "parquet")
        check(text.contains("40 rows") && text.contains("Rosemary"), "Parquet (snappy)", text)
        text = open("plants-zstd.parquet", "parquet")
        check(text.contains("40 rows") && text.contains("Rosemary"), "Parquet (zstd)", text)
        text = open("garden.sqlite", "sqlite")
        check(text.contains("40 rows") && text.contains("height_cm"), "SQLite: first table", text)
        text = js("""
        const c = document.getElementById('data-container');
        const s = c.querySelector('.dv-table'); s.value = 'tall'; s.dispatchEvent(new Event('change'));
        for (let i = 0; i < 60 && !c.querySelector('.dv-count').textContent.startsWith('10 rows'); i++) await new Promise(r => setTimeout(r, 15));
        return c.querySelector('.dv-count').textContent;
        """)
        check(text.hasPrefix("10 rows"), "SQLite: a view from the table list", text)
    }

    func spreadsheetAndArrowTables() {
        var text = ""
        text = open("garden.xlsx", "table")
        check(text.contains("2026-03-01") && text.contains("Basil") && text.contains("2 sheets"), "Excel: first sheet, dates read", text)
        text = open("plants.feather", "table")
        check(text.contains("3 rows") && text.contains("Kale") && text.contains("71.2"), "Arrow IPC / Feather", text)
    }

    func avroTables() {
        var text = ""
        text = open("plants.avro", "table")
        check(text.contains("3 rows") && text.contains("Mint") && text.contains("2026-03-02") && text.contains("VEG") && text.contains("-3"),
              "Avro (null codec): records, enum, union, negative long, date", text)
        text = open("plants-deflate.avro", "table")
        check(text.contains("3 rows") && text.contains("spreads") && text.contains("[\"shade\",\"wet\"]"), "Avro (deflate codec): arrays and unions", text)
    }

    func mappedAvroAndOpenDocument() {
        var text = ""
        text = open("readings-snappy.avro", "table")
        check(text.contains("2 rows") && text.contains("labels.bed") && text.contains("north") && text.contains("12.34") && text.contains("-2.5")
              && text.contains("2026-10-05T00:01:00.000Z"), "Avro (snappy codec): map, decimal, timestamp", text)
        text = open("harvest.ods", "table")
        check(text.contains("3 rows") && text.contains("Tomato") && text.contains("2026-08-01") && text.contains("Pepper"),
              "OpenDocument spreadsheet: repeated rows expanded, a million empty rows ignored", text)
    }

    func logViewer() {
        var text = ""
        text = open("app.log", "log")
        check(text.contains("Error3") && text.contains("Warn1"), "Log: levels counted (stack trace and JSON line are errors)", text)
        text = js("""
        const c = document.getElementById('data-container');
        const q = c.querySelector('.dv-q'); q.value = 'water'; q.dispatchEvent(new Event('input'));
        for (let i = 0; i < 60 && !c.querySelector('.dv-mcount').textContent.trim(); i++) await new Promise(r => setTimeout(r, 15));
        c.querySelector('.dv-only').click();
        for (let i = 0; i < 40 && c.querySelector('.dv-log').innerText.includes('slow disk'); i++) await new Promise(r => setTimeout(r, 15));
        return c.querySelector('.dv-mcount').textContent + '|' + c.querySelector('.dv-log').innerText;
        """)
        check(text.contains("failed to water") && !text.contains("slow disk"), "Log: search with only matching lines", text)
    }

    /// Makes the same three edits to the structure tree and returns the source that results.
    private static let treeEdits = """
        const nodes = () => [...DOM.rendered.querySelectorAll('.struct-node[data-path]')];
        const at = (p) => nodes().find(n => n.dataset.path === JSON.stringify(p));
        const wait = async (fn) => { for (let i = 0; i < 80 && !fn(); i++) await new Promise(r => setTimeout(r, 15)); };
        at(['version']).querySelector('.struct-value').dispatchEvent(new MouseEvent('dblclick', { bubbles: true }));
        let input = DOM.rendered.querySelector('.struct-inline-input'); input.value = '2';
        input.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true }));
        await wait(() => !DOM.rendered.querySelector('.struct-inline-input') && at(['name']));
        at(['name']).querySelector('.struct-key').dispatchEvent(new MouseEvent('dblclick', { bubbles: true }));
        input = DOM.rendered.querySelector('.struct-inline-input'); input.value = 'title';
        input.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true }));
        await wait(() => !DOM.rendered.querySelector('.struct-inline-input') && at(['plants', 0]));
        const beforeDel = DOM.editor.value;
        at(['plants', 0]).querySelector('.struct-act[data-act=delete]').click();
        await wait(() => DOM.editor.value !== beforeDel);
        return DOM.editor.value;
        """

    func structuredEditing() {
        let edit = Self.treeEdits
        var text = ""
        structured("config.json", "json")
        text = js(edit)
        check(text == "{\n    \"title\": \"garden\",\n    \"version\": 2,\n    \"plants\": [\n        \"mint\"\n    ]\n}\n",
              "JSON: edit a value, rename a key, delete an item; indentation kept", text)
        structured("config.yaml", "yaml")
        text = js(edit)
        check(text.hasPrefix("# Garden config\ntitle: garden") && text.contains("# the project") && text.contains("version: 2") && !text.contains("basil"),
              "YAML: the same edits keep the comments", text)
        structured("config.json", "json")
        text = js("""
        toggleStructMode();
        const ok = document.getElementById('struct-source-status').textContent;
        DOM.editor.value = '{ "broken": '; DOM.editor.dispatchEvent(new Event('input'));
        for (let i = 0; i < 60 && !document.getElementById('struct-source-status').className.includes('bad'); i++) await new Promise(r => setTimeout(r, 15));
        return ok + '|' + document.getElementById('struct-source-status').className;
        """)
        check(text == "Valid JSON|struct-source-status bad", "JSON: the source view checks the syntax as you type", text)
    }

    func explainFromStructuredSources() {
        // All text-file viewers use the same Explain request and line-aligned notes.
        bridge.messages.removeAll()
        structured("config.yaml", "yaml")
        _ = js("document.querySelector('.doc-explain-btn').click(); return 'ok';")
        spin(0.2)
        let request = lastCodeRequest()
        check(request?["action"] as? String == "notesView" && request?["show"] as? Bool == true && request?["explain"] as? Bool == true,
              "YAML: Explain requests its own source notes and starts AI")
        checkYAMLSectionNotes()
    }

    private func checkYAMLSectionNotes() {
        var text = ""
        text = js("""
        window.setCodeContent('server:\\n  port: 8080\\ndatabase:\\n  pool: 5', 'yaml', 'config.yaml', 'Viewer');
        for (let i = 0; i < 100 && !document.querySelector('.code-main .cm-content'); i++) await new Promise(r => setTimeout(r, 30));
        window.setCodeNotes({ explanation: { summary: 'Service settings', sections: [
          { startLine: 1, endLine: 2, title: 'HTTP listener', explanation: 'Sets the server port.', importance: 'high' },
          { startLine: 3, endLine: 4, title: 'Database pool', explanation: 'Sets the connection pool size.', importance: 'normal' }
        ] }, filters: [] });
        await new Promise(r => setTimeout(r, 150));
        return [document.getElementById('status-mode').textContent, document.querySelector('.code-document-btn').textContent,
                document.querySelector('.code-edit-btn').hidden, document.querySelector('.code-notes-track').textContent,
                document.querySelectorAll('.code-main .cm-line').length].join('|');
        """)
        check(text.contains("YAML|← Viewer|true") && text.contains("HTTP listener") && text.contains("Database pool") && text.hasSuffix("|4"),
              "YAML: highlighted source, line-aligned section notes and return to viewer", text)
        text = js("""
        document.querySelector('.code-notes-close').click();
        const hiddenBefore = document.querySelector('.code-notes').hidden;
        window.explainCurrentFile();
        window.setCodeContent('server: 8080', 'yaml', 'reopened.yaml', 'Viewer');
        window.setCodeNotes({ explanation: { summary: 'Server settings', sections: [
          { startLine: 1, endLine: 1, title: 'Server', explanation: 'Port setting.', importance: 'normal' }
        ] }, filters: [] });
        return hiddenBefore + '|' + document.querySelector('.code-notes').hidden;
        """)
        check(text == "true|false", "Explain from source/data reopens notes after they were hidden", text)
    }

    func auditNotes() {
        var text = ""
        // Project Audit, REQ-014: the Audit's problems in a file are offered in the code viewer and shown on their lines.
        text = js("""
        window.setCodeContent('struct Loader {\\n    func load() {\\n        do { try read() } catch {}\\n    }\\n}', 'swift', 'Loader.swift', '');
        for (let i = 0; i < 100 && !document.querySelector('.code-main .cm-content'); i++) await new Promise(r => setTimeout(r, 30));
        const button = document.querySelector('.code-audit-btn');
        const without = button.hidden;
        window.setCodeAudit({ places: [{ start: 3, end: 3, title: 'Error swallowed in Loader.load', why: 'A failure disappears here.',
                                         kind: 'Safety', level: 'critical' }] });
        const offered = button.hidden + ':' + button.textContent + ':' + button.classList.contains('serious');
        // The line is tinted before the button is pressed, with the notes still hidden.
        const bands = () => Array.from(document.querySelectorAll('.code-band')).map(b => b.dataset.start).join(',')
            + ':' + document.querySelector('.code-bands').hidden;
        const tinted = document.querySelector('.code-notes').hidden + ':' + bands();
        button.click();
        await new Promise(r => setTimeout(r, 150));
        const shown = document.querySelector('.code-notes-track').textContent + ':' + document.querySelector('.code-notes').hidden + ':' + button.hidden
            + ':' + bands();
        window.setCodeAudit({ places: [] });
        await new Promise(r => setTimeout(r, 50));
        return [without, offered, tinted, shown,
                button.hidden + ':' + document.querySelector('.code-notes-track').textContent.includes('Error swallowed') + ':' + bands()].join('|');
        """)
        check(text == "true|false:⚠ Audit · 1:true|true:3:false|Error swallowed in Loader.loadL3 · SafetyA failure disappears here.:false:true:3:false"
              + "|true:false::true",
              "Audit: the lines are tinted at once, the problems are offered by a button, shown as notes on their lines, and gone when fixed", text)
    }

    func notesAndUnknownFiles() {
        bridge.messages.removeAll()
        _ = js("document.querySelector('.code-document-btn').click(); return 'ok';")
        spin(0.1)
        var request = lastCodeRequest()
        check(request?["action"] as? String == "notesView" && request?["show"] as? Bool == false, "notes return to the dedicated viewer")
        var text = ""
        text = js("""
        window.setCodeContent('# just text\\nkey=value', '', 'anything.mystery');
        await new Promise(r => setTimeout(r, 150));
        return [document.getElementById('status-mode').textContent, document.querySelector('.code-main .cm-content').textContent,
                document.querySelector('.code-edit-btn').hidden, document.querySelector('.code-document-btn').hidden].join('|');
        """)
        check(text.hasPrefix("TEXT|# just textkey=value|false|true"), "unknown files are plain editable text with Explain", text)
        bridge.messages.removeAll()
        _ = js("document.querySelector('.code-main .code-explain-btn').click(); return 'ok';")
        spin(0.1)
        request = lastCodeRequest()
        check(request?["action"] as? String == "explain", "plain text Explain reaches the shared AI action")
    }

    func explainFromViewers() {
        structured("config.json", "json")
        _ = js("toggleStructMode(); document.querySelector('#editor-pane .code-explain-btn').click(); return 'ok';")
        spin(0.1)
        var request = lastCodeRequest()
        check(request?["action"] as? String == "notesView" && request?["explain"] as? Bool == true, "structured source mode also exposes Explain")
        _ = open("plants.csv", "table")
        bridge.messages.removeAll()
        var text = ""
        text = js("const b = document.querySelector('.dv-explain'); if (b) b.click(); return String(!!b);")
        spin(0.1)
        request = lastCodeRequest()
        check(text == "true" && request?["explain"] as? Bool == true, "CSV: Explain opens the original textual source")
        _ = open("app.log", "log")
        check(js("return String(!!document.querySelector('.dv-explain'))") == "true", "logs expose Explain")
        _ = open("plants.parquet", "parquet")
        check(js("return String(!!document.querySelector('.dv-explain'))") == "false", "binary data is not offered as textual source")
    }
}
