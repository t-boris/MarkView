import Foundation

/// A project with one feature, a research note without claims and a requirement.
extension PDFCitationHostTests {
    func makeProjectFixture(root: URL, featureSlug: String = "sample-feature") throws -> (researchNote: URL, requirement: URL) {
        let fm = FileManager.default
        let featureDir = root.appendingPathComponent("docs/features/\(featureSlug)", isDirectory: true)
        let researchDir = featureDir.appendingPathComponent("research", isDirectory: true)
        let reqDir = featureDir.appendingPathComponent("requirements", isDirectory: true)
        try fm.createDirectory(at: researchDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: reqDir, withIntermediateDirectories: true)

        try overviewDocument(featureSlug).write(to: featureDir.appendingPathComponent("overview.md"), atomically: true, encoding: .utf8)

        let researchURL = researchDir.appendingPathComponent("R-001.md")
        // Intentionally zero claims to verify DEC-007 & REQ-001 AC 3 / AC 7.
        try researchDocument(featureSlug).write(to: researchURL, atomically: true, encoding: .utf8)

        let reqURL = reqDir.appendingPathComponent("REQ-001.md")
        try requirementDocument(featureSlug).write(to: reqURL, atomically: true, encoding: .utf8)
        return (researchURL, reqURL)
    }

    private func overviewDocument(_ featureSlug: String) -> String {
        """
        ---
        type: feature
        id: \(featureSlug)
        title: Sample Feature
        status: ready
        created: 2026-12-08
        schema: 1
        ---

        # Sample Feature
        """
    }

    private func researchDocument(_ featureSlug: String) -> String {
        """
        ---
        type: research
        id: R-001
        feature: \(featureSlug)
        title: Evidence note without claims
        topic: Gather primary PDF evidence
        related: []
        claims: []
        created: 2026-12-08
        provenance: Test fixture
        schema: 1
        ---

        ## Topic

        Gather primary PDF evidence

        ## Summary

        Initial research note with no claims yet.
        """
    }

    private func requirementDocument(_ featureSlug: String) -> String {
        """
        ---
        type: requirement
        id: REQ-001
        feature: \(featureSlug)
        title: Primary requirement
        status: approved
        created: 2026-12-08
        schema: 1
        ---

        ## Statement

        The system shall preserve source evidence.
        """
    }
}
