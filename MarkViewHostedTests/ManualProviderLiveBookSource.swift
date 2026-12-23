import Foundation

extension ManualProviderLiveHostTests {
    /// The document of the manual Book PDF check: facts, a link, a table and code that must survive the rewrite.
    static let bookSource = """
        # Reliable publishing

        ## Readable books

        A good book gives readers a clear route through the material. Its contents page lists chapters in reading order and gives the actual page number for each destination. Clicking a contents entry takes the reader to that chapter. Consistent headings also make the document easier to scan when a reader returns to it later.

        A reliable export preserves every original paragraph unless the reader explicitly requests a shorter edition. It also preserves links, photographs, tables and code samples. When the export translates the prose, the facts must stay the same. The team has 42 members and retains records for 27 days. These numbers are contractual requirements and cannot change.

        ## Careful production

        Tables need repeated column headings when they span several pages. A long cell needs to continue naturally onto the following page. A large picture must fit inside the page margins with its aspect ratio intact. Headers and footers provide context without competing with the text, and page numbers help readers orient themselves in the printed edition.

        Source documents remain unchanged throughout the export. A finished book is a separate PDF, saved only when rendering has succeeded. If the user stops the operation, unfinished output should not replace an existing document. A clear progress message should name the current chapter or rendering stage so the reader knows what is happening.

        See [publishing reference](https://example.com/publishing).

        | Requirement | Value |
        | --- | --- |
        | Team members | 42 |
        | Retention days | 27 |

        ```python
        untouched = "This code must not be translated"
        print(untouched)
        ```
        """
}
