import AppKit
import WebKit
import XCTest
@testable import MarkView

private func check(_ name: String, _ condition: Bool, _ detail: @autoclosure () -> String = "", line: UInt = #line) {
    XCTAssertTrue(condition, name + " " + detail(), line: line)
}

private let uploadFixtureHTML = """
<!doctype html><title>Upload fixture</title>
<p>Avatar</p><input type="file" id="direct" name="avatar">
<label for="hidden" id="pick">Upload photo</label><input type="file" id="hidden" style="display:none">
<p id="result">nothing chosen</p>
<script>
async function report(input) {
  const file = input.files[0];
  if (!file) { document.getElementById('result').textContent = 'empty'; return; }
  const bitmap = await createImageBitmap(file);
  document.getElementById('result').textContent = JSON.stringify({id: input.id, name: file.name, type: file.type, size: file.size, w: bitmap.width, h: bitmap.height});
}
for (const input of document.querySelectorAll('input[type=file]')) input.addEventListener('change', () => report(input));
</script>
"""

@MainActor final class FileUploadFixturePrompts: UserPrompts {
    var answer: [URL]?
    var calls = 0
    func ask(_ prompt: UserPrompt) -> Int? { nil }
    func chooseFiles(allowsMultiple: Bool, allowsDirectories: Bool) -> [URL]? { calls += 1; return answer }
}

/// The upload page in a window outside every screen, driven through the browser tools as the QA runner drives it.
@MainActor private final class UploadFixturePage {
    let prompts = FileUploadFixturePrompts()
    let session: BrowserSession
    let window = QAWebWindow(contentRect: NSRect(x: -30000, y: -30000, width: 1280, height: 800), styleMask: [.borderless], backing: .buffered, defer: false)

    init() {
        session = BrowserSession(url: nil, dataStore: .nonPersistent(), prompts: prompts)
        window.isReleasedWhenClosed = false
    }

    func load() {
        session.webView.frame = NSRect(x: 0, y: 0, width: 1280, height: 800)
        window.contentView = session.webView
        window.orderBack(nil)
        session.webView.loadHTMLString(uploadFixtureHTML, baseURL: URL(string: "https://example.com/upload/")!)
        spin { !session.webView.isLoading && session.title == "Upload fixture" }
        check("the fixture page loads", session.title == "Upload fixture")
    }

    func close() { session.close(); window.contentView = nil; window.close() }

    func spin(_ seconds: Double = 10, until done: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while !done() && Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
    }

    func tool(_ name: String, _ args: [String: Any]) -> BrowserAgentTools.Reply {
        var reply = BrowserAgentTools.Reply(text: "", pngBase64: nil)
        var done = false
        Task { @MainActor in reply = await BrowserAgentExecutor.run(name, args, in: session); done = true }
        spin { done }
        return reply
    }
    func pageText(_ script: String) -> String {
        var value = ""
        var done = false
        session.webView.evaluateJavaScript(script) { result, _ in value = result as? String ?? ""; done = true }
        spin { done }
        return value
    }
    func result() -> String { pageText("document.getElementById('result').textContent") }
    func reset() { _ = pageText("document.getElementById('result').textContent='nothing chosen'; for (const i of document.querySelectorAll('input[type=file]')) i.value=''; 'ok'") }
    func ref(_ line: String, in snapshot: String) -> String? {
        snapshot.split(separator: "\n").first { $0.contains(line) }.flatMap { text in
            text.range(of: "\\[(e[0-9]+)\\]", options: .regularExpression).map { String(text[$0]).trimmingCharacters(in: CharacterSet(charactersIn: "[]")) }
        }
    }
    func decoded() -> [String: Any]? { (try? JSONSerialization.jsonObject(with: Data(result().utf8))) as? [String: Any] }

    // What the assistant is shown: the visible field, and the label that opens the hidden one (the hidden field itself is not shown).
    func shownFields() -> (direct: String?, label: String?) {
        let snapshot = tool("browser_snapshot", [:]).text
        let direct = ref("input:file", in: snapshot)
        let label = ref("label \"Upload photo\"", in: snapshot)
        check("the snapshot shows the visible file field", direct != nil, snapshot)
        check("the snapshot shows the label of the hidden file field", label != nil, snapshot)
        check("the hidden file field itself is not listed", snapshot.components(separatedBy: "input:file").count - 1 == 1, snapshot)
        return (direct, label)
    }

    // A click on the visible field: the page gets the picture, byte for byte, and decodes it at its own size.
    func checkClickOnVisibleField(_ direct: String, png: Data) {
        let clicked = tool("browser_click", ["ref": direct])
        check("the click on the file field succeeds", !clicked.isError, clicked.text)
        spin { result() != "nothing chosen" }
        let file = decoded()
        check("the page receives the built-in picture named as the prompt says", file?["name"] as? String == QATestImage.fileName, result())
        check("the page sees a PNG of the size of the built-in picture", file?["type"] as? String == "image/png" && file?["size"] as? Int == png.count, result())
        check("the page decodes it at \(QATestImage.width) by \(QATestImage.height)", file?["w"] as? Int == QATestImage.width && file?["h"] as? Int == QATestImage.height, result())
        check("the chooser was asked exactly once", prompts.calls == 1, "\(prompts.calls)")
        check("the next snapshot shows the file name in the field's value", tool("browser_snapshot", [:]).text.contains(QATestImage.fileName))
    }

    // A click on the label: the hidden field gets the same picture.
    func checkClickOnLabel(_ label: String) {
        let clicked = tool("browser_click", ["ref": label])
        check("the click on the label succeeds", !clicked.isError, clicked.text)
        spin { result() != "nothing chosen" }
        check("the hidden field received the picture through its label", decoded()?["id"] as? String == "hidden" && decoded()?["name"] as? String == QATestImage.fileName, result())
        check("the chooser was asked a second time", prompts.calls == 2, "\(prompts.calls)")
    }

    // No answer is a cancelled chooser, as a person closing the panel: the page gets nothing and nothing hangs.
    func checkRefusedChooser(_ direct: String) {
        _ = tool("browser_click", ["ref": direct])
        spin(2) { false }
        check("a refused chooser leaves the field empty", result() == "nothing chosen", result())
        check("and the chooser was still asked", prompts.calls == 3, "\(prompts.calls)")
    }
}

extension BrowserFrameHostTests {
    @MainActor func testQAFileUploadInFixtureWindow() {
        let page = UploadFixturePage()
        defer { page.close() }
        page.load()

        // The picture the production runner hands out, as a file (the actor writes it with AtomicFile; here the bytes are the same).
        guard let png = QATestImage.pngData() else { check("the built-in picture is drawn", false); return }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("qa-file-upload-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let pictureURL = folder.appendingPathComponent(QATestImage.fileName)
        try? png.write(to: pictureURL)
        page.prompts.answer = [pictureURL]

        let (direct, label) = page.shownFields()
        if let direct { page.checkClickOnVisibleField(direct, png: png) }
        page.reset()
        if let label { page.checkClickOnLabel(label) }
        page.reset()
        page.prompts.answer = nil
        if let direct { page.checkRefusedChooser(direct) }
    }
}
