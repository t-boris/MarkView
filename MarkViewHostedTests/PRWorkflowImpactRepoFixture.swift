import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// The temporary git repository of the workflow impact regression: the traced origin, the shifted PR base and the PR head.
enum PRImpactRepoFixture {
    static let originCheckout = """
    import Foundation

    enum CheckoutFlow {
        static func submitOrder(amount: Int) -> Int {
            let checked = validateOrder(amount)
            return PricingService.computeTotal(checked)
        }

        static func validateOrder(_ amount: Int) -> Int {
            return max(0, amount)
        }

        static func renderReceipt(title: String) -> String {
            return ReceiptRenderer.header(title)
        }

        static func debugNotice() -> String {
            return "v1"
        }
    }
    """

    static let originPricing = """
    import Foundation

    enum PricingService {
        static func computeTotal(_ amount: Int) -> Int {
            return amount + TaxRules.calculateTax(amount)
        }
    }
    """

    static let originTax = """
    import Foundation

    enum TaxRules {
        static func calculateTax(_ amount: Int) -> Int {
            return amount / 10
        }
    }
    """

    static let originReceipt = """
    import Foundation

    enum ReceiptRenderer {
        static func header(_ title: String) -> String {
            return "[ " + title + " ]"
        }

        static func footer(_ note: String) -> String {
            return "-- " + note
        }
    }
    """

    static let originLegacy = """
    import Foundation

    enum LegacyPromo {
        static func applyLegacyCode() -> Int {
            return 5
        }
    }
    """

    static let allowedPaths: Set<String> = [
        "Sources/CheckoutFlow.swift",
        "Sources/PricingService.swift",
        "Sources/TaxRules.swift",
        "Sources/ReceiptRenderer.swift",
        "Sources/LegacyPromo.swift",
    ]

    /// Prepends 10 lines to CheckoutFlow.swift.
    static let banner = (1...10).map { "// Header comment line \($0)" }.joined(separator: "\n") + "\n"

    static func runGit(_ args: [String], in root: URL) throws -> String {
        let result = Subprocess.runBlocking(SubprocessSpec(
            executable: "/usr/bin/env",
            arguments: ["git", "-C", root.path] + args,
            timeout: 15,
            maxOutputBytes: SubprocessSpec.unboundedOutput
        ))
        XCTAssertTrue(result.succeeded, "git \(args.joined(separator: " ")) failed: \(result.stderr)")
        return result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func write(_ text: String, to root: URL, path: String) throws {
        let file = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try AtomicFile.write(text, to: file)
    }

    static func makeGitRepo() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mv-wf-impact-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        _ = try runGit(["init", "-b", "main"], in: root)
        _ = try runGit(["config", "user.email", "test@example.com"], in: root)
        _ = try runGit(["config", "user.name", "Test User"], in: root)
        return root
    }

    static func commitOrigin(in root: URL) throws {
        try write(originCheckout, to: root, path: "Sources/CheckoutFlow.swift")
        try write(originPricing, to: root, path: "Sources/PricingService.swift")
        try write(originTax, to: root, path: "Sources/TaxRules.swift")
        try write(originReceipt, to: root, path: "Sources/ReceiptRenderer.swift")
        try write(originLegacy, to: root, path: "Sources/LegacyPromo.swift")
        _ = try runGit(["add", "."], in: root)
        _ = try runGit(["commit", "-m", "origin: initial checkout workflow"], in: root)
    }

    /// Commit 2 (PR base): the prepended lines shift the saved Commit 1 coordinates.
    static func commitShiftedBase(in root: URL) throws -> String {
        try write(banner + originCheckout, to: root, path: "Sources/CheckoutFlow.swift")
        _ = try runGit(["add", "."], in: root)
        _ = try runGit(["commit", "-m", "base: prepend header comments shifting lines by +10"], in: root)
        return try runGit(["rev-parse", "HEAD"], in: root)
    }

    /// Commit 3 (PR head):
    /// - Edits shifted validateOrder (direct hit on validate!)
    /// - Edits debugNotice in the same file (unrelated change -> NO direct hit!)
    /// - Edits TaxRules.calculateTax (shared helper outside saved range -> 2-hop indirect hit on submit!)
    /// - Edits ReceiptRenderer.footer (file-level dep only for renderReceipt -> NO indirect hit on receipt!)
    /// - Deletes LegacyPromo.swift (deleted file direct hit on promo-entry!)
    static func commitHead(in root: URL, baseCommit: String) throws -> (commit: String, diffText: String) {
        let headCheckout = (banner + originCheckout)
            .replacingOccurrences(of: "return max(0, amount)", with: "return max(1, amount)")
            .replacingOccurrences(of: "return \"v1\"", with: "return \"v2-debug\"")
        let headTax = originTax.replacingOccurrences(of: "return amount / 10", with: "return amount / 8")
        let headReceipt = originReceipt.replacingOccurrences(of: "return \"-- \" + note", with: "return \"** \" + note")
        try write(headCheckout, to: root, path: "Sources/CheckoutFlow.swift")
        try write(headTax, to: root, path: "Sources/TaxRules.swift")
        try write(headReceipt, to: root, path: "Sources/ReceiptRenderer.swift")
        try FileManager.default.removeItem(at: root.appendingPathComponent("Sources/LegacyPromo.swift"))
        _ = try runGit(["add", "-A"], in: root)
        _ = try runGit(["commit", "-m", "head: change validation, tax helper, receipt footer, debug notice, remove legacy promo"], in: root)
        let headCommit = try runGit(["rev-parse", "HEAD"], in: root)
        let diffText = try runGit(["diff", baseCommit, headCommit, "--no-color", "-U3"], in: root)
        return (headCommit, diffText)
    }
}
