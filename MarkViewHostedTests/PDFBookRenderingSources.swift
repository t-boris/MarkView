import Foundation

/// The two chapters and the picture the book rendering test starts from.
extension PDFExportHostTests {
    func writeBookSources(in root: URL) throws -> (URL, URL, String) {
        let image = """
        <svg xmlns="http://www.w3.org/2000/svg" width="640" height="240" viewBox="0 0 640 240">
        <rect width="640" height="240" rx="18" fill="#e0f1ec"/><circle cx="120" cy="120" r="70" fill="#21746d"/>
        <path d="M220 120H540" stroke="#21746d" stroke-width="12"/><text x="260" y="95" font-family="Arial" font-size="28" fill="#173f3a">Illustration</text></svg>
        """
        try image.write(to: root.appendingPathComponent("illustration.svg"), atomically: true, encoding: .utf8)
        let rows = (1...50).map { "| Row \($0) | \(String(repeating: "Table content stays readable. ", count: 3)) | \($0 * 17) |" }.joined(separator: "\n")
        let first = guideChapter(rows: rows)
        let second = secondChapter()
        let a = root.appendingPathComponent("01-guide.md"), b = root.appendingPathComponent("02-chapter.md")
        try first.write(to: a, atomically: true, encoding: .utf8); try second.write(to: b, atomically: true, encoding: .utf8)
        return (a, b, first)
    }

    private func guideChapter(rows: String) -> String {
        """
        # The Field Guide

        A book needs breathing room, consistent typography and a clear reading order. This opening paragraph must remain complete.

        See [the second chapter](02-chapter.md#details), [the website](https://example.com/reference), and this footnote.[^note]

        ## A real illustration

        ![A vector illustration](illustration.svg)

        ## A table over several pages

        | Item | Explanation | Value |
        | --- | --- | ---: |
        \(rows)

        ## A very long paragraph

        \(String(repeating: "All original sentences survive pagination, including inline **emphasis** and [a link](https://example.com). ", count: 90))

        ## Code and mathematics

        ```swift
        let book = "Keep code exactly as written"
        print(book)
        ```

        The formula is $E = mc^2$.

        A display formula must be checked by its visible typesetting, without counting the hidden accessibility copy as overflow.

        $$
        \\text{Operating result} = \\text{Incoming amount} - \\text{Outgoing amount}
        $$

        ```mermaid
        graph LR
          Source --> Book
          Book --> Reader
        ```

        [^note]: This footnote has a working return link.

        LAST_SENTINEL_FIRST
        """
    }

    private func secondChapter() -> String {
        """
        # Вторая глава

        Кириллица должна читаться правильно, без квадратов и потерянных букв.

        ## Details

        [Return to the first chapter](01-guide.md#a-real-illustration).

        | Name | Long cell |
        | --- | --- |
        | Tall row | \(String(repeating: "An exceptionally tall cell must continue on following pages without losing words. ", count: 85)) |

        LAST_SENTINEL_SECOND
        """
    }
}
