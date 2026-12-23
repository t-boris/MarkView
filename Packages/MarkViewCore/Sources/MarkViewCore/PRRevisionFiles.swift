import Foundation

/// The file contents a pull request's saved citations are checked against.
public struct PRRevisionFiles: Sendable {
    /// Contents at the PR base, by path.
    public var base: [String: RevisionFileContent]
    /// Contents at the PR head, by path.
    public var head: [String: RevisionFileContent]
    /// Contents of the revisions the citations were saved from, by path and then by content hash.
    public var originByPathAndHash: [String: [String: RevisionFileContent]]
    /// False when only a patch is known, so no citation can be verified.
    public var available: Bool

    /// The revisions of one analysis; the default is available and holds no files.
    public init(
        base: [String: RevisionFileContent] = [:],
        head: [String: RevisionFileContent] = [:],
        originByPathAndHash: [String: [String: RevisionFileContent]] = [:],
        available: Bool = true
    ) {
        self.base = base
        self.head = head
        self.originByPathAndHash = originByPathAndHash
        self.available = available
    }
}
