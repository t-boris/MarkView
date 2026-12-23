import CryptoKit
import Foundation
import XCTest
import MarkViewCore
@testable import MarkView

final class PrototypeFilesHostTests: XCTestCase {
    @MainActor func testPrototypeFiles() throws {
        try checkPathsAndSlugs()
        try checkSiteFiles()
        try checkInventory()
        try checkScreensAndPlans()
        checkRequirementsPrompts()
        try checkCodeModePlans()
        try checkLegacyMigration()
        checkScopes()
        try checkComponents()
        checkShellAndComponentPrompts()
        try checkRevisionAndAudit()
        checkRequestTargets()
        print("Prototype files hosted checks: \(checks)")
        XCTAssertEqual(failures, 0)
    }

    var failures = 0
    var checks = 0

    func check(_ ok: Bool, _ name: String) {
        print((ok ? "ok   " : "FAIL ") + name)
        checks += 1
        if !ok { failures += 1 }
    }

    func throwsFailure(_ body: () throws -> Void) -> PrototypeFiles.Failure? {
        do { try body(); return nil } catch let f as PrototypeFiles.Failure { return f } catch { return nil }
    }
}
