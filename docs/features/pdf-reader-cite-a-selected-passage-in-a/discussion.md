# Discussion — PDF reader: cite a selected passage in a requirement or research note

### AI updated the requirements · 2026-12-07

DEC-005 written into REQ-001.

### AI updated the requirements · 2026-12-07

DEC-006 written into REQ-001.

### AI updated the requirements · 2026-12-07

DEC-007 written into REQ-001.

### Agent · 2026-12-08

Implemented PDF passage citations (I-1, I-2, I-3) across PDFCitation.swift, PDFReader.swift, PDFReaderView.swift, PDFCitationCoordinator.swift, WindowComposition.swift, WindowCommands.swift, WorkspaceManager.swift, EditorView.swift, ContentView.swift, and FrontMatter.swift. Citations persist in YAML front matter (`citations:`) and a `## Citations` Markdown section with project-relative PDF references, original page, exact quote, surrounding prefix/suffix, and unchanged-document fingerprint/ranges. Unchanged PDFs reopen the exact originally selected occurrence (including duplicate wording on the original page); revised PDFs search document-wide by quote only (DEC-005), relocating unique matches and flagging zero or duplicate matches as needing review in both the PDF reader banner and the note Markdown. Verified all 10 REQ-001 acceptance criteria in PDFCitationHostTests (7 tests including real WKWebView Markdown link clicks and simulated app restart), PDFReaderHostTests (70 checks), MarkViewCoreTests (203 tests), pure tier (10 suites), architecture-lint, build-warnings (0), and SwiftLint ratchet.
