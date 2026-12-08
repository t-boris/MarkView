import XCTest
@testable import MarkViewCore

final class StaticDependencyTracerTests: XCTestCase {

    // MARK: - Helpers

    private func makeFile(_ path: String, _ text: String) -> RevisionFileContent {
        RevisionFileContent(path: path, text: text)
    }

    private func makeVerifiedRange(
        workflowID: String = "wf-checkout",
        workflowTitle: String = "Checkout Flow",
        stepID: String = "step-submit",
        stepTitle: String = "Submit Order",
        stepSymbol: String? = "CheckoutFlow.submit",
        path: String,
        range: ClosedRange<Int>,
        basePath: String? = nil,
        baseRange: ClosedRange<Int>? = nil,
        headPath: String? = nil,
        headRange: ClosedRange<Int>? = nil,
        verification: WorkflowImpactHit.SourceVerification = .verifiedBoth
    ) -> VerifiedSourceRange {
        VerifiedSourceRange(
            workflowID: workflowID,
            workflowTitle: workflowTitle,
            stepID: stepID,
            stepTitle: stepTitle,
            stepSymbol: stepSymbol,
            citedSource: ProcessGraph.Source(path: path, line: range.lowerBound, endLine: range.upperBound),
            verification: verification,
            isStale: false,
            evidenceNote: nil,
            basePath: basePath ?? path,
            baseRange: baseRange ?? range,
            headPath: headPath ?? path,
            headRange: headRange ?? range
        )
    }

    private func makeModifiedDiffFile(
        path: String,
        deletedBaseLines: ClosedRange<Int>?,
        addedHeadLines: ClosedRange<Int>?,
        prevOldLine: Int,
        nextOldLine: Int,
        prevNewLine: Int,
        nextNewLine: Int,
        hunkHeader: String = "@@ -1,10 +1,10 @@"
    ) -> UnifiedDiffFile {
        let block = UnifiedDiffChangeBlock(
            deletedBaseLines: deletedBaseLines,
            addedHeadLines: addedHeadLines,
            prevOldLine: prevOldLine,
            nextOldLine: nextOldLine,
            prevNewLine: prevNewLine,
            nextNewLine: nextNewLine,
            hunkHeader: hunkHeader
        )
        let hunk = UnifiedDiffHunk(
            oldStart: deletedBaseLines?.lowerBound ?? max(prevOldLine, 1),
            oldCount: deletedBaseLines?.count ?? 0,
            newStart: addedHeadLines?.lowerBound ?? max(prevNewLine, 1),
            newCount: addedHeadLines?.count ?? 0,
            header: hunkHeader,
            lines: [],
            changeBlocks: [block]
        )
        return UnifiedDiffFile(
            oldPath: path,
            newPath: path,
            isDeleted: false,
            isAdded: false,
            isRenamed: false,
            hunks: [hunk]
        )
    }

    // MARK: - 1. Single-hop Indirect Hit (Swift)

    func testSingleHopIndirectHitSwift() {
        let checkoutSource = """
        struct CheckoutFlow {
            func submit(orderAmount: Double) -> Double {
                let tax = TaxCalculator.computeTax(amount: orderAmount)
                return orderAmount + tax
            }
        }
        """
        let baseTaxSource = """
        enum TaxCalculator {
            static func computeTax(amount: Double) -> Double {
                return amount * 0.08
            }
        }
        """
        let headTaxSource = """
        enum TaxCalculator {
            static func computeTax(amount: Double) -> Double {
                return amount * 0.10
            }
        }
        """

        let baseFiles = [
            "Sources/CheckoutFlow.swift": makeFile("Sources/CheckoutFlow.swift", checkoutSource),
            "Sources/TaxCalculator.swift": makeFile("Sources/TaxCalculator.swift", baseTaxSource),
        ]
        let headFiles = [
            "Sources/CheckoutFlow.swift": makeFile("Sources/CheckoutFlow.swift", checkoutSource),
            "Sources/TaxCalculator.swift": makeFile("Sources/TaxCalculator.swift", headTaxSource),
        ]

        let diff = [
            makeModifiedDiffFile(
                path: "Sources/TaxCalculator.swift",
                deletedBaseLines: 3...3,
                addedHeadLines: 3...3,
                prevOldLine: 2,
                nextOldLine: 4,
                prevNewLine: 2,
                nextNewLine: 4,
                hunkHeader: "@@ -1,5 +1,5 @@"
            )
        ]

        let verified = [
            makeVerifiedRange(path: "Sources/CheckoutFlow.swift", range: 2...5)
        ]

        let hits = StaticDependencyTracer.traceIndirectHits(
            verifiedRanges: verified,
            parsedDiff: diff,
            baseFiles: baseFiles,
            headFiles: headFiles,
            directHits: []
        )

        XCTAssertEqual(hits.count, 1)
        let hit = hits[0]
        XCTAssertEqual(hit.kind, .indirect)
        XCTAssertEqual(hit.workflowID, "wf-checkout")
        XCTAssertEqual(hit.stepID, "step-submit")
        XCTAssertEqual(hit.diff.path, "Sources/TaxCalculator.swift")
        XCTAssertEqual(hit.diff.line, 3)
        XCTAssertEqual(hit.diff.endLine, 3)
        XCTAssertEqual(hit.diff.baseLine, 3)
        XCTAssertEqual(hit.diff.baseEndLine, 3)
        XCTAssertEqual(hit.diff.hunkHeader, "@@ -1,5 +1,5 @@")
        XCTAssertFalse(hit.diff.deleted)

        XCTAssertEqual(hit.chain.count, 1)
        let link = hit.chain[0]
        XCTAssertEqual(link.fromSymbol, "CheckoutFlow.submit")
        XCTAssertEqual(link.fromPath, "Sources/CheckoutFlow.swift")
        XCTAssertEqual(link.fromLine, 3)
        XCTAssertEqual(link.toSymbol, "TaxCalculator.computeTax")
        XCTAssertEqual(link.toPath, "Sources/TaxCalculator.swift")
        XCTAssertEqual(link.toLine, 2)
        XCTAssertEqual(link.kind, .call)
        XCTAssertEqual(link.expression, "TaxCalculator.computeTax()")
    }

    // MARK: - 2. Multi-hop Indirect Hit (Swift, 3 Hops)

    func testMultiHopIndirectHitSwiftThreeHops() {
        let checkoutSource = """
        struct CheckoutFlow {
            func submit(total: Double) -> Double {
                return OrderValidator.validate(total)
            }
        }
        """
        let validatorSource = """
        enum OrderValidator {
            static func validate(_ total: Double) -> Double {
                return RuleEngine.apply(total)
            }
        }
        """
        let engineSource = """
        enum RuleEngine {
            static func apply(_ total: Double) -> Double {
                return total * (1.0 - DiscountTable.rate)
            }
        }
        """
        let baseDiscountSource = """
        enum DiscountTable {
            static let rate: Double = 0.15
        }
        """
        let headDiscountSource = """
        enum DiscountTable {
            static let rate: Double = 0.25
        }
        """

        let baseFiles = [
            "Sources/CheckoutFlow.swift": makeFile("Sources/CheckoutFlow.swift", checkoutSource),
            "Sources/OrderValidator.swift": makeFile("Sources/OrderValidator.swift", validatorSource),
            "Sources/RuleEngine.swift": makeFile("Sources/RuleEngine.swift", engineSource),
            "Sources/DiscountTable.swift": makeFile("Sources/DiscountTable.swift", baseDiscountSource),
        ]
        let headFiles = [
            "Sources/CheckoutFlow.swift": makeFile("Sources/CheckoutFlow.swift", checkoutSource),
            "Sources/OrderValidator.swift": makeFile("Sources/OrderValidator.swift", validatorSource),
            "Sources/RuleEngine.swift": makeFile("Sources/RuleEngine.swift", engineSource),
            "Sources/DiscountTable.swift": makeFile("Sources/DiscountTable.swift", headDiscountSource),
        ]

        let diff = [
            makeModifiedDiffFile(
                path: "Sources/DiscountTable.swift",
                deletedBaseLines: 2...2,
                addedHeadLines: 2...2,
                prevOldLine: 1,
                nextOldLine: 3,
                prevNewLine: 1,
                nextNewLine: 3,
                hunkHeader: "@@ -1,3 +1,3 @@"
            )
        ]

        let verified = [
            makeVerifiedRange(path: "Sources/CheckoutFlow.swift", range: 2...4)
        ]

        let hits = StaticDependencyTracer.traceIndirectHits(
            verifiedRanges: verified,
            parsedDiff: diff,
            baseFiles: baseFiles,
            headFiles: headFiles,
            directHits: []
        )

        XCTAssertEqual(hits.count, 1)
        let hit = hits[0]
        XCTAssertEqual(hit.diff.path, "Sources/DiscountTable.swift")
        XCTAssertEqual(hit.diff.line, 2)
        XCTAssertEqual(hit.chain.count, 3)

        XCTAssertEqual(hit.chain[0].fromSymbol, "CheckoutFlow.submit")
        XCTAssertEqual(hit.chain[0].toSymbol, "OrderValidator.validate")
        XCTAssertEqual(hit.chain[0].kind, .call)
        XCTAssertEqual(hit.chain[0].fromLine, 3)
        XCTAssertEqual(hit.chain[0].toLine, 2)

        XCTAssertEqual(hit.chain[1].fromSymbol, "OrderValidator.validate")
        XCTAssertEqual(hit.chain[1].toSymbol, "RuleEngine.apply")
        XCTAssertEqual(hit.chain[1].kind, .call)
        XCTAssertEqual(hit.chain[1].fromLine, 3)
        XCTAssertEqual(hit.chain[1].toLine, 2)

        XCTAssertEqual(hit.chain[2].fromSymbol, "RuleEngine.apply")
        XCTAssertEqual(hit.chain[2].toSymbol, "DiscountTable.rate")
        XCTAssertEqual(hit.chain[2].kind, .reference)
        XCTAssertEqual(hit.chain[2].fromLine, 3)
        XCTAssertEqual(hit.chain[2].toLine, 2)
        XCTAssertEqual(hit.chain[2].expression, "DiscountTable.rate")
    }

    // MARK: - 3. File-level Dependency ONLY Produces NO Indirect Hit (Criterion 26)

    func testFileLevelDependencyOnlyProducesNoIndirectHitSwift() {
        let serviceSource = """
        struct Service {
            func stepFunc() -> Int {
                let a = Shared.unchangedHelper()
                let b = a + 1
                let c = b + 2
                let d = c + 3
                let e = d + 4
                return e
            }




            func otherFunc() -> Int {
                let x = Shared.changedHelper()
                let y = x * 2
                let z = y * 3
                let w = z * 4
                let v = w * 5
                let u = v * 6
                let t = u * 7
                return t
            }
        }
        """
        let baseSharedSource = """
        enum Shared {
            static func unchangedHelper() -> Int {
                return 1
            }
            static func changedHelper() -> Int {
                return 10
            }
        }
        """
        let headSharedSource = """
        enum Shared {
            static func unchangedHelper() -> Int {
                return 1
            }
            static func changedHelper() -> Int {
                return 99
            }
        }
        """

        let baseFiles = [
            "Sources/Service.swift": makeFile("Sources/Service.swift", serviceSource),
            "Sources/Shared.swift": makeFile("Sources/Shared.swift", baseSharedSource),
        ]
        let headFiles = [
            "Sources/Service.swift": makeFile("Sources/Service.swift", serviceSource),
            "Sources/Shared.swift": makeFile("Sources/Shared.swift", headSharedSource),
        ]

        let diff = [
            makeModifiedDiffFile(
                path: "Sources/Shared.swift",
                deletedBaseLines: 6...6,
                addedHeadLines: 6...6,
                prevOldLine: 5,
                nextOldLine: 7,
                prevNewLine: 5,
                nextNewLine: 7,
                hunkHeader: "@@ -4,5 +4,5 @@"
            )
        ]

        // Step strictly cites `stepFunc` (lines 2..9); `otherFunc` (lines 14..23) is NOT cited.
        let verified = [
            makeVerifiedRange(
                stepSymbol: "Service.stepFunc",
                path: "Sources/Service.swift",
                range: 2...9
            )
        ]

        let hits = StaticDependencyTracer.traceIndirectHits(
            verifiedRanges: verified,
            parsedDiff: diff,
            baseFiles: baseFiles,
            headFiles: headFiles,
            directHits: []
        )

        XCTAssertTrue(hits.isEmpty, "File-level dependency via sibling function must produce ZERO indirect hits")
    }

    func testFileLevelDependencyOnlyProducesNoIndirectHitJSNamedImportUnusedByStep() {
        let checkoutJS = """
        import { formatCurrency, applyTax } from './billing.js';

        export function renderTotal(amount) {
            return formatCurrency(amount);
        }

        export function computeInvoice(amount) {
            return applyTax(amount);
        }
        """
        let baseBillingJS = """
        export function formatCurrency(amount) {
            return '$' + amount.toFixed(2);
        }

        export function applyTax(amount) {
            return amount * 1.08;
        }
        """
        let headBillingJS = """
        export function formatCurrency(amount) {
            return '$' + amount.toFixed(2);
        }

        export function applyTax(amount) {
            return amount * 1.12;
        }
        """

        let baseFiles = [
            "web/checkout.js": makeFile("web/checkout.js", checkoutJS),
            "web/billing.js": makeFile("web/billing.js", baseBillingJS),
        ]
        let headFiles = [
            "web/checkout.js": makeFile("web/checkout.js", checkoutJS),
            "web/billing.js": makeFile("web/billing.js", headBillingJS),
        ]
        let diff = [
            makeModifiedDiffFile(
                path: "web/billing.js",
                deletedBaseLines: 6...6,
                addedHeadLines: 6...6,
                prevOldLine: 5,
                nextOldLine: 7,
                prevNewLine: 5,
                nextNewLine: 7
            )
        ]

        // Step cites `renderTotal` (even if import line 1 were included, unused import must not emit a hit).
        let verified = [
            makeVerifiedRange(
                stepSymbol: "renderTotal",
                path: "web/checkout.js",
                range: 1...5
            )
        ]

        let hits = StaticDependencyTracer.traceIndirectHits(
            verifiedRanges: verified,
            parsedDiff: diff,
            baseFiles: baseFiles,
            headFiles: headFiles,
            directHits: []
        )

        XCTAssertTrue(hits.isEmpty, "Importing applyTax without calling it in the cited step must produce ZERO hits")
    }

    func testFileLevelSideEffectImportProducesNoIndirectHitJS() {
        let aJS = """
        import './b.js';

        export function startApp() {
            return 42;
        }
        """
        let baseBJS = """
        export function secretHelper() {
            return 1;
        }
        """
        let headBJS = """
        export function secretHelper() {
            return 2;
        }
        """

        let baseFiles = [
            "web/a.js": makeFile("web/a.js", aJS),
            "web/b.js": makeFile("web/b.js", baseBJS),
        ]
        let headFiles = [
            "web/a.js": makeFile("web/a.js", aJS),
            "web/b.js": makeFile("web/b.js", headBJS),
        ]
        let diff = [
            makeModifiedDiffFile(
                path: "web/b.js",
                deletedBaseLines: 2...2,
                addedHeadLines: 2...2,
                prevOldLine: 1,
                nextOldLine: 3,
                prevNewLine: 1,
                nextNewLine: 3
            )
        ]

        let verified = [
            makeVerifiedRange(stepSymbol: "startApp", path: "web/a.js", range: 1...5)
        ]

        let hits = StaticDependencyTracer.traceIndirectHits(
            verifiedRanges: verified,
            parsedDiff: diff,
            baseFiles: baseFiles,
            headFiles: headFiles,
            directHits: []
        )

        XCTAssertTrue(hits.isEmpty, "Side-effect import `import './b.js'` must produce ZERO indirect hits")
    }

    // MARK: - 4. JavaScript / TypeScript Traceable Chain (Including `as` Alias)

    func testJavaScriptAndTypeScriptTraceableChainWithAlias() {
        let checkoutTS = """
        import { computeFee as calcFee } from './helper';

        export const renderCheckout = (subtotal: number): number => {
            return subtotal + calcFee(subtotal);
        };
        """
        let baseHelperTS = """
        import * as rates from './rates';

        export function computeFee(amount: number): number {
            return amount * rates.SERVICE_FEE;
        }
        """
        let headHelperTS = baseHelperTS
        let baseRatesTS = """
        export const SERVICE_FEE = 0.02;
        """
        let headRatesTS = """
        export const SERVICE_FEE = 0.03;
        """

        let baseFiles = [
            "src/checkout.ts": makeFile("src/checkout.ts", checkoutTS),
            "src/helper.ts": makeFile("src/helper.ts", baseHelperTS),
            "src/rates.ts": makeFile("src/rates.ts", baseRatesTS),
        ]
        let headFiles = [
            "src/checkout.ts": makeFile("src/checkout.ts", checkoutTS),
            "src/helper.ts": makeFile("src/helper.ts", headHelperTS),
            "src/rates.ts": makeFile("src/rates.ts", headRatesTS),
        ]
        let diff = [
            makeModifiedDiffFile(
                path: "src/rates.ts",
                deletedBaseLines: 1...1,
                addedHeadLines: 1...1,
                prevOldLine: 0,
                nextOldLine: Int.max,
                prevNewLine: 0,
                nextNewLine: Int.max,
                hunkHeader: "@@ -1 +1 @@"
            )
        ]

        let verified = [
            makeVerifiedRange(stepSymbol: "renderCheckout", path: "src/checkout.ts", range: 3...5)
        ]

        let hits = StaticDependencyTracer.traceIndirectHits(
            verifiedRanges: verified,
            parsedDiff: diff,
            baseFiles: baseFiles,
            headFiles: headFiles,
            directHits: []
        )

        XCTAssertEqual(hits.count, 1)
        let hit = hits[0]
        XCTAssertEqual(hit.diff.path, "src/rates.ts")
        XCTAssertEqual(hit.diff.line, 1)
        XCTAssertEqual(hit.chain.count, 2)

        XCTAssertEqual(hit.chain[0].fromSymbol, "renderCheckout")
        XCTAssertEqual(hit.chain[0].fromPath, "src/checkout.ts")
        XCTAssertEqual(hit.chain[0].fromLine, 4)
        XCTAssertEqual(hit.chain[0].toSymbol, "computeFee")
        XCTAssertEqual(hit.chain[0].toPath, "src/helper.ts")
        XCTAssertEqual(hit.chain[0].toLine, 3)
        XCTAssertEqual(hit.chain[0].kind, .call)

        XCTAssertEqual(hit.chain[1].fromSymbol, "computeFee")
        XCTAssertEqual(hit.chain[1].fromPath, "src/helper.ts")
        XCTAssertEqual(hit.chain[1].fromLine, 4)
        XCTAssertEqual(hit.chain[1].toSymbol, "SERVICE_FEE")
        XCTAssertEqual(hit.chain[1].toPath, "src/rates.ts")
        XCTAssertEqual(hit.chain[1].toLine, 1)
        XCTAssertEqual(hit.chain[1].kind, .reference)
    }

    func testJSUnimportedCrossFileCallProducesNoHit() {
        let callerJS = """
        export function runStep(x) {
            return hiddenHelper(x);
        }
        """
        let baseOtherJS = """
        export function hiddenHelper(x) {
            return x + 1;
        }
        """
        let headOtherJS = """
        export function hiddenHelper(x) {
            return x + 2;
        }
        """

        let baseFiles = [
            "src/caller.js": makeFile("src/caller.js", callerJS),
            "src/other.js": makeFile("src/other.js", baseOtherJS),
        ]
        let headFiles = [
            "src/caller.js": makeFile("src/caller.js", callerJS),
            "src/other.js": makeFile("src/other.js", headOtherJS),
        ]
        let diff = [
            makeModifiedDiffFile(
                path: "src/other.js",
                deletedBaseLines: 2...2,
                addedHeadLines: 2...2,
                prevOldLine: 1,
                nextOldLine: 3,
                prevNewLine: 1,
                nextNewLine: 3
            )
        ]

        let verified = [
            makeVerifiedRange(stepSymbol: "runStep", path: "src/caller.js", range: 1...3)
        ]

        let hits = StaticDependencyTracer.traceIndirectHits(
            verifiedRanges: verified,
            parsedDiff: diff,
            baseFiles: baseFiles,
            headFiles: headFiles,
            directHits: []
        )

        XCTAssertTrue(hits.isEmpty, "JS/TS must NOT resolve unqualified cross-file calls without an explicit import")
    }

    // MARK: - 5. Python Traceable Chain

    func testPythonTraceableChainAcrossFromImport() {
        let checkoutPy = """
        from utils import compute_fee

        def process_order(amount):
            fee = compute_fee(amount)
            return amount + fee
        """
        let baseUtilsPy = """
        def compute_fee(amount):
            return amount * 0.05

        def unused_helper():
            return 0
        """
        let headUtilsPy = """
        def compute_fee(amount):
            return amount * 0.07

        def unused_helper():
            return 0
        """

        let baseFiles = [
            "app/checkout.py": makeFile("app/checkout.py", checkoutPy),
            "app/utils.py": makeFile("app/utils.py", baseUtilsPy),
        ]
        let headFiles = [
            "app/checkout.py": makeFile("app/checkout.py", checkoutPy),
            "app/utils.py": makeFile("app/utils.py", headUtilsPy),
        ]
        let diff = [
            makeModifiedDiffFile(
                path: "app/utils.py",
                deletedBaseLines: 2...2,
                addedHeadLines: 2...2,
                prevOldLine: 1,
                nextOldLine: 3,
                prevNewLine: 1,
                nextNewLine: 3,
                hunkHeader: "@@ -1,3 +1,3 @@"
            )
        ]

        let verified = [
            makeVerifiedRange(stepSymbol: "process_order", path: "app/checkout.py", range: 3...5)
        ]

        let hits = StaticDependencyTracer.traceIndirectHits(
            verifiedRanges: verified,
            parsedDiff: diff,
            baseFiles: baseFiles,
            headFiles: headFiles,
            directHits: []
        )

        XCTAssertEqual(hits.count, 1)
        let hit = hits[0]
        XCTAssertEqual(hit.diff.path, "app/utils.py")
        XCTAssertEqual(hit.diff.line, 2)
        XCTAssertEqual(hit.chain.count, 1)
        XCTAssertEqual(hit.chain[0].fromSymbol, "process_order")
        XCTAssertEqual(hit.chain[0].fromPath, "app/checkout.py")
        XCTAssertEqual(hit.chain[0].fromLine, 4)
        XCTAssertEqual(hit.chain[0].toSymbol, "compute_fee")
        XCTAssertEqual(hit.chain[0].toPath, "app/utils.py")
        XCTAssertEqual(hit.chain[0].toLine, 1)
        XCTAssertEqual(hit.chain[0].kind, .call)
    }

    // MARK: - 6. Comments and String Literals Produce ZERO Indirect Hits

    func testCommentsAndStringLiteralsProduceZeroIndirectHits() {
        let checkoutSource = """
        struct CheckoutFlow {
            func submit() -> String {
                // calls TaxCalculator.computeTax()
                /* outer /* nested TaxCalculator.computeTax() */ TaxCalculator.computeTax() */
                let message = "TaxCalculator.computeTax() \\"TaxCalculator.computeTax()\\""
                let multi = \"\"\"
                TaxCalculator.computeTax()
                \"\"\"
                return message + multi
            }
        }
        """
        let baseTaxSource = """
        enum TaxCalculator {
            static func computeTax() -> Double {
                return 0.08
            }
        }
        """
        let headTaxSource = """
        enum TaxCalculator {
            static func computeTax() -> Double {
                return 0.12
            }
        }
        """

        let baseFiles = [
            "Sources/CheckoutFlow.swift": makeFile("Sources/CheckoutFlow.swift", checkoutSource),
            "Sources/TaxCalculator.swift": makeFile("Sources/TaxCalculator.swift", baseTaxSource),
        ]
        let headFiles = [
            "Sources/CheckoutFlow.swift": makeFile("Sources/CheckoutFlow.swift", checkoutSource),
            "Sources/TaxCalculator.swift": makeFile("Sources/TaxCalculator.swift", headTaxSource),
        ]
        let diff = [
            makeModifiedDiffFile(
                path: "Sources/TaxCalculator.swift",
                deletedBaseLines: 3...3,
                addedHeadLines: 3...3,
                prevOldLine: 2,
                nextOldLine: 4,
                prevNewLine: 2,
                nextNewLine: 4
            )
        ]

        let verified = [
            makeVerifiedRange(path: "Sources/CheckoutFlow.swift", range: 2...10)
        ]

        let hits = StaticDependencyTracer.traceIndirectHits(
            verifiedRanges: verified,
            parsedDiff: diff,
            baseFiles: baseFiles,
            headFiles: headFiles,
            directHits: []
        )

        XCTAssertTrue(hits.isEmpty, "Comments and string literals must NEVER produce indirect hits")
    }

    func testStripCommentsAndStringsPreservesLineAlignmentAndEscapes() {
        let swiftSample = """
        // line 1 comment func fake()
        let a = "escaped \\" quote \\\\" /* not a comment */
        /* outer
           /* nested */
           still comment */ let real = `default`()
        let block = \"\"\"
        func insideString() {}
        \"\"\"
        """
        let stripped = StaticDependencyTracer.stripCommentsAndStrings(swiftSample, language: .swift)
        XCTAssertEqual(stripped.count, RevisionFileContent.normalizedLines(swiftSample).count)
        XCTAssertTrue(stripped[0].trimmingCharacters(in: .whitespaces).isEmpty)
        XCTAssertFalse(stripped[1].contains("escaped"))
        XCTAssertTrue(stripped[1].contains("let a ="))
        XCTAssertFalse(stripped[1].contains("not a comment"))
        XCTAssertTrue(stripped[4].contains("let real = `default`()"))
        XCTAssertFalse(stripped[6].contains("insideString"))
    }

    // MARK: - 7. Cyclic Calls Terminate Cleanly

    func testCyclicCallsTerminateCleanly() {
        let cycleSource = """
        struct Cycle {
            func entry() -> Int {
                return a()
            }
            func a() -> Int {
                return b()
            }
            func b() -> Int {
                return a() + leaf()
            }
            func leaf() -> Int {
                return 1
            }
        }
        """
        let headCycleSource = """
        struct Cycle {
            func entry() -> Int {
                return a()
            }
            func a() -> Int {
                return b()
            }
            func b() -> Int {
                return a() + leaf()
            }
            func leaf() -> Int {
                return 2
            }
        }
        """

        let baseFiles = ["Sources/Cycle.swift": makeFile("Sources/Cycle.swift", cycleSource)]
        let headFiles = ["Sources/Cycle.swift": makeFile("Sources/Cycle.swift", headCycleSource)]
        let diff = [
            makeModifiedDiffFile(
                path: "Sources/Cycle.swift",
                deletedBaseLines: 12...12,
                addedHeadLines: 12...12,
                prevOldLine: 11,
                nextOldLine: 13,
                prevNewLine: 11,
                nextNewLine: 13
            )
        ]

        let verified = [
            makeVerifiedRange(stepSymbol: "Cycle.entry", path: "Sources/Cycle.swift", range: 2...4)
        ]

        let hits = StaticDependencyTracer.traceIndirectHits(
            verifiedRanges: verified,
            parsedDiff: diff,
            baseFiles: baseFiles,
            headFiles: headFiles,
            directHits: []
        )

        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits[0].chain.map(\.toSymbol), ["Cycle.a", "Cycle.b", "Cycle.leaf"])
    }

    // MARK: - 8. Deletions on Base Revision

    func testDeletionOnBaseRevisionFindsIndirectHit() {
        let baseCheckout = """
        struct CheckoutFlow {
            func submit() -> Int {
                return LegacyHelper.run()
            }
        }
        """
        let headCheckout = """
        struct CheckoutFlow {
            func submit() -> Int {
                return 0
            }
        }
        """
        let baseLegacy = """
        enum LegacyHelper {
            static func run() -> Int {
                return 42
            }
        }
        """

        let baseFiles = [
            "Sources/CheckoutFlow.swift": makeFile("Sources/CheckoutFlow.swift", baseCheckout),
            "Sources/LegacyHelper.swift": makeFile("Sources/LegacyHelper.swift", baseLegacy),
        ]
        let headFiles = [
            "Sources/CheckoutFlow.swift": makeFile("Sources/CheckoutFlow.swift", headCheckout),
        ]

        let deletedDiffFile = UnifiedDiffFile(
            oldPath: "Sources/LegacyHelper.swift",
            newPath: nil,
            isDeleted: true,
            isAdded: false,
            isRenamed: false,
            hunks: [
                UnifiedDiffHunk(
                    oldStart: 1,
                    oldCount: 5,
                    newStart: 0,
                    newCount: 0,
                    header: "@@ -1,5 +0,0 @@",
                    lines: [],
                    changeBlocks: [
                        UnifiedDiffChangeBlock(
                            deletedBaseLines: 1...5,
                            addedHeadLines: nil,
                            prevOldLine: 0,
                            nextOldLine: Int.max,
                            prevNewLine: 0,
                            nextNewLine: Int.max,
                            hunkHeader: "@@ -1,5 +0,0 @@"
                        )
                    ]
                )
            ]
        )

        let verified = [
            makeVerifiedRange(
                path: "Sources/CheckoutFlow.swift",
                range: 2...4,
                verification: .verifiedBase
            )
        ]

        let hits = StaticDependencyTracer.traceIndirectHits(
            verifiedRanges: verified,
            parsedDiff: [deletedDiffFile],
            baseFiles: baseFiles,
            headFiles: headFiles,
            directHits: []
        )

        XCTAssertEqual(hits.count, 1)
        let hit = hits[0]
        XCTAssertEqual(hit.diff.path, "Sources/LegacyHelper.swift")
        XCTAssertEqual(hit.diff.line, 2)
        XCTAssertEqual(hit.diff.endLine, 4)
        XCTAssertEqual(hit.diff.baseLine, 2)
        XCTAssertEqual(hit.diff.baseEndLine, 4)
        XCTAssertTrue(hit.diff.deleted)
        XCTAssertEqual(hit.chain.count, 1)
        XCTAssertEqual(hit.chain[0].fromSymbol, "CheckoutFlow.submit")
        XCTAssertEqual(hit.chain[0].toSymbol, "LegacyHelper.run")
        XCTAssertEqual(hit.chain[0].toPath, "Sources/LegacyHelper.swift")
        XCTAssertEqual(hit.chain[0].toLine, 2)
    }

    // MARK: - 9. Direct Hit Deduplication

    func testDirectHitDeduplicationPreventsDuplicateIndirectHit() {
        let checkoutSource = """
        struct CheckoutFlow {
            func submit() -> Double {
                return TaxCalculator.computeTax()
            }
        }
        """
        let baseTaxSource = """
        enum TaxCalculator {
            static func computeTax() -> Double {
                return 0.08
            }
        }
        """
        let headTaxSource = """
        enum TaxCalculator {
            static func computeTax() -> Double {
                return 0.10
            }
        }
        """

        let baseFiles = [
            "Sources/CheckoutFlow.swift": makeFile("Sources/CheckoutFlow.swift", checkoutSource),
            "Sources/TaxCalculator.swift": makeFile("Sources/TaxCalculator.swift", baseTaxSource),
        ]
        let headFiles = [
            "Sources/CheckoutFlow.swift": makeFile("Sources/CheckoutFlow.swift", checkoutSource),
            "Sources/TaxCalculator.swift": makeFile("Sources/TaxCalculator.swift", headTaxSource),
        ]
        let diff = [
            makeModifiedDiffFile(
                path: "Sources/TaxCalculator.swift",
                deletedBaseLines: 3...3,
                addedHeadLines: 3...3,
                prevOldLine: 2,
                nextOldLine: 4,
                prevNewLine: 2,
                nextNewLine: 4,
                hunkHeader: "@@ -1,5 +1,5 @@"
            )
        ]
        let verified = [
            makeVerifiedRange(path: "Sources/CheckoutFlow.swift", range: 2...4)
        ]

        let existingDirect = WorkflowImpactHit(
            id: "direct|wf-checkout|step-submit|Sources/TaxCalculator.swift|3|3",
            kind: .direct,
            workflowID: "wf-checkout",
            workflowTitle: "Checkout Flow",
            stepID: "step-submit",
            stepTitle: "Submit Order",
            stepSymbol: "CheckoutFlow.submit",
            citedPath: "Sources/TaxCalculator.swift",
            citedLine: 2,
            citedEndLine: 4,
            verification: .verifiedBoth,
            isStale: false,
            diff: WorkflowImpactHit.DiffLocation(
                path: "Sources/TaxCalculator.swift",
                line: 3,
                endLine: 3,
                baseLine: 3,
                baseEndLine: 3,
                hunkHeader: "@@ -1,5 +1,5 @@",
                deleted: false
            )
        )

        let hits = StaticDependencyTracer.traceIndirectHits(
            verifiedRanges: verified,
            parsedDiff: diff,
            baseFiles: baseFiles,
            headFiles: headFiles,
            directHits: [existingDirect]
        )

        XCTAssertTrue(hits.isEmpty, "Indirect hit matching an existing direct hit at the same diff location must be deduplicated")
    }

    // MARK: - 10. Additional Precision Checks (Local/Property Types, Container vs Member, Bare References)

    func testLocalAndPropertyTypeBindingsDisambiguateMethods() {
        let callerSource = """
        struct CheckoutController {
            private let pricing: PricingEngine

            func run(amount: Double) -> Double {
                let helper = TaxHelper()
                return pricing.compute(amount) + helper.compute(amount)
            }
        }
        """
        let pricingSource = """
        struct PricingEngine {
            func compute(_ amount: Double) -> Double {
                return amount * 1.0
            }
        }
        """
        let baseTaxHelper = """
        struct TaxHelper {
            func compute(_ amount: Double) -> Double {
                return amount * 0.05
            }
        }
        """
        let headTaxHelper = """
        struct TaxHelper {
            func compute(_ amount: Double) -> Double {
                return amount * 0.09
            }
        }
        """

        let baseFiles = [
            "Sources/CheckoutController.swift": makeFile("Sources/CheckoutController.swift", callerSource),
            "Sources/PricingEngine.swift": makeFile("Sources/PricingEngine.swift", pricingSource),
            "Sources/TaxHelper.swift": makeFile("Sources/TaxHelper.swift", baseTaxHelper),
        ]
        let headFiles = [
            "Sources/CheckoutController.swift": makeFile("Sources/CheckoutController.swift", callerSource),
            "Sources/PricingEngine.swift": makeFile("Sources/PricingEngine.swift", pricingSource),
            "Sources/TaxHelper.swift": makeFile("Sources/TaxHelper.swift", headTaxHelper),
        ]
        let diff = [
            makeModifiedDiffFile(
                path: "Sources/TaxHelper.swift",
                deletedBaseLines: 3...3,
                addedHeadLines: 3...3,
                prevOldLine: 2,
                nextOldLine: 4,
                prevNewLine: 2,
                nextNewLine: 4
            )
        ]

        let verified = [
            makeVerifiedRange(
                stepSymbol: "CheckoutController.run",
                path: "Sources/CheckoutController.swift",
                range: 4...7
            )
        ]

        let hits = StaticDependencyTracer.traceIndirectHits(
            verifiedRanges: verified,
            parsedDiff: diff,
            baseFiles: baseFiles,
            headFiles: headFiles,
            directHits: []
        )

        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits[0].chain.count, 1)
        XCTAssertEqual(hits[0].chain[0].toSymbol, "TaxHelper.compute")
        XCTAssertEqual(hits[0].chain[0].expression, "helper.compute()")
    }

    func testContainerNotMarkedChangedWhenOnlyUnrelatedSiblingMethodChanges() {
        let callerSource = """
        struct Workflow {
            func step() -> Int {
                let svc = AccountService()
                return svc.unchangedAction()
            }
        }
        """
        let baseService = """
        struct AccountService {
            func unchangedAction() -> Int {
                return 1
            }
            func unrelatedMutatingAction() -> Int {
                return 2
            }
        }
        """
        let headService = """
        struct AccountService {
            func unchangedAction() -> Int {
                return 1
            }
            func unrelatedMutatingAction() -> Int {
                return 999
            }
        }
        """

        let baseFiles = [
            "Sources/Workflow.swift": makeFile("Sources/Workflow.swift", callerSource),
            "Sources/AccountService.swift": makeFile("Sources/AccountService.swift", baseService),
        ]
        let headFiles = [
            "Sources/Workflow.swift": makeFile("Sources/Workflow.swift", callerSource),
            "Sources/AccountService.swift": makeFile("Sources/AccountService.swift", headService),
        ]
        let diff = [
            makeModifiedDiffFile(
                path: "Sources/AccountService.swift",
                deletedBaseLines: 6...6,
                addedHeadLines: 6...6,
                prevOldLine: 5,
                nextOldLine: 7,
                prevNewLine: 5,
                nextNewLine: 7
            )
        ]

        let verified = [
            makeVerifiedRange(stepSymbol: "Workflow.step", path: "Sources/Workflow.swift", range: 2...5)
        ]

        let hits = StaticDependencyTracer.traceIndirectHits(
            verifiedRanges: verified,
            parsedDiff: diff,
            baseFiles: baseFiles,
            headFiles: headFiles,
            directHits: []
        )

        XCTAssertTrue(hits.isEmpty, "Constructing AccountService and calling unchangedAction() must NOT hit when only unrelatedMutatingAction() changed")
    }

    func testBareFunctionReferenceAndShadowedParameterExclusion() {
        let callerSource = """
        struct Processor {
            func run(items: [Double], defaultRate: Double) -> [Double] {
                let adjusted = items.map(computeFee)
                return adjusted.map { $0 * defaultRate }
            }
        }
        """
        let baseFees = """
        let defaultRate: Double = 0.05

        func computeFee(_ value: Double) -> Double {
            return value * 0.1
        }
        """
        let headFees = """
        let defaultRate: Double = 0.99

        func computeFee(_ value: Double) -> Double {
            return value * 0.2
        }
        """

        let baseFiles = [
            "Sources/Processor.swift": makeFile("Sources/Processor.swift", callerSource),
            "Sources/Fees.swift": makeFile("Sources/Fees.swift", baseFees),
        ]
        let headFiles = [
            "Sources/Processor.swift": makeFile("Sources/Processor.swift", callerSource),
            "Sources/Fees.swift": makeFile("Sources/Fees.swift", headFees),
        ]
        // Both `defaultRate` (line 1) and `computeFee` (line 4) change.
        // Because `defaultRate` is shadowed by the parameter name, ONLY `computeFee` should produce a hit!
        let diff = [
            UnifiedDiffFile(
                oldPath: "Sources/Fees.swift",
                newPath: "Sources/Fees.swift",
                isDeleted: false,
                isAdded: false,
                isRenamed: false,
                hunks: [
                    UnifiedDiffHunk(
                        oldStart: 1,
                        oldCount: 5,
                        newStart: 1,
                        newCount: 5,
                        header: "@@ -1,5 +1,5 @@",
                        lines: [],
                        changeBlocks: [
                            UnifiedDiffChangeBlock(
                                deletedBaseLines: 1...1,
                                addedHeadLines: 1...1,
                                prevOldLine: 0,
                                nextOldLine: 2,
                                prevNewLine: 0,
                                nextNewLine: 2,
                                hunkHeader: "@@ -1,5 +1,5 @@"
                            ),
                            UnifiedDiffChangeBlock(
                                deletedBaseLines: 4...4,
                                addedHeadLines: 4...4,
                                prevOldLine: 3,
                                nextOldLine: 5,
                                prevNewLine: 3,
                                nextNewLine: 5,
                                hunkHeader: "@@ -1,5 +1,5 @@"
                            ),
                        ]
                    )
                ]
            )
        ]

        let verified = [
            makeVerifiedRange(stepSymbol: "Processor.run", path: "Sources/Processor.swift", range: 2...5)
        ]

        let hits = StaticDependencyTracer.traceIndirectHits(
            verifiedRanges: verified,
            parsedDiff: diff,
            baseFiles: baseFiles,
            headFiles: headFiles,
            directHits: []
        )

        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits[0].chain.count, 1)
        XCTAssertEqual(hits[0].chain[0].toSymbol, "computeFee")
        XCTAssertEqual(hits[0].chain[0].kind, .reference)
        XCTAssertEqual(hits[0].diff.line, 4)
    }

    func testMultiLineSignaturesAndCrossFileSwiftExtension() {
        let flowSource = """
        struct CheckoutFlow {
            func submit(
                amount: Double,
                tax: TaxCalculator
            ) -> Double {
                return self.applyExtra(tax.computeTax(amount))
            }
        }
        """
        let baseExtSource = """
        extension CheckoutFlow {
            func applyExtra(_ value: Double) -> Double {
                return value + 1.0
            }
        }
        """
        let headExtSource = """
        extension CheckoutFlow {
            func applyExtra(_ value: Double) -> Double {
                return value + 5.0
            }
        }
        """
        let taxSource = """
        struct TaxCalculator {
            func computeTax(_ amount: Double) -> Double {
                return amount * 0.1
            }
        }
        """

        let baseFiles = [
            "Sources/CheckoutFlow.swift": makeFile("Sources/CheckoutFlow.swift", flowSource),
            "Sources/CheckoutFlow+Extra.swift": makeFile("Sources/CheckoutFlow+Extra.swift", baseExtSource),
            "Sources/TaxCalculator.swift": makeFile("Sources/TaxCalculator.swift", taxSource),
        ]
        let headFiles = [
            "Sources/CheckoutFlow.swift": makeFile("Sources/CheckoutFlow.swift", flowSource),
            "Sources/CheckoutFlow+Extra.swift": makeFile("Sources/CheckoutFlow+Extra.swift", headExtSource),
            "Sources/TaxCalculator.swift": makeFile("Sources/TaxCalculator.swift", taxSource),
        ]
        let diff = [
            makeModifiedDiffFile(
                path: "Sources/CheckoutFlow+Extra.swift",
                deletedBaseLines: 3...3,
                addedHeadLines: 3...3,
                prevOldLine: 2,
                nextOldLine: 4,
                prevNewLine: 2,
                nextNewLine: 4
            )
        ]

        let verified = [
            makeVerifiedRange(path: "Sources/CheckoutFlow.swift", range: 2...7)
        ]

        let hits = StaticDependencyTracer.traceIndirectHits(
            verifiedRanges: verified,
            parsedDiff: diff,
            baseFiles: baseFiles,
            headFiles: headFiles,
            directHits: []
        )

        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits[0].chain.count, 1)
        XCTAssertEqual(hits[0].chain[0].fromSymbol, "CheckoutFlow.submit")
        XCTAssertEqual(hits[0].chain[0].toSymbol, "CheckoutFlow.applyExtra")
        XCTAssertEqual(hits[0].chain[0].toPath, "Sources/CheckoutFlow+Extra.swift")
    }

    func testTypeScriptMultiLineClassMethodAndCommonJSRequire() {
        let tsCaller = """
        import { TaxService } from './tax';

        export class CheckoutController {
            submit(
                amount: number,
                svc: TaxService
            ): number {
                return svc.computeRegionalTax(amount);
            }
        }
        """
        let baseTaxTS = """
        export class TaxService {
            computeRegionalTax(amount: number): number {
                return amount * 0.05;
            }
        }
        """
        let headTaxTS = """
        export class TaxService {
            computeRegionalTax(amount: number): number {
                return amount * 0.08;
            }
        }
        """

        let baseFiles = [
            "web/controller.ts": makeFile("web/controller.ts", tsCaller),
            "web/tax.ts": makeFile("web/tax.ts", baseTaxTS),
        ]
        let headFiles = [
            "web/controller.ts": makeFile("web/controller.ts", tsCaller),
            "web/tax.ts": makeFile("web/tax.ts", headTaxTS),
        ]
        let diff = [
            makeModifiedDiffFile(
                path: "web/tax.ts",
                deletedBaseLines: 3...3,
                addedHeadLines: 3...3,
                prevOldLine: 2,
                nextOldLine: 4,
                prevNewLine: 2,
                nextNewLine: 4
            )
        ]

        let verified = [
            makeVerifiedRange(stepSymbol: "CheckoutController.submit", path: "web/controller.ts", range: 4...9)
        ]

        let hits = StaticDependencyTracer.traceIndirectHits(
            verifiedRanges: verified,
            parsedDiff: diff,
            baseFiles: baseFiles,
            headFiles: headFiles,
            directHits: []
        )

        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits[0].chain.count, 1)
        XCTAssertEqual(hits[0].chain[0].fromSymbol, "CheckoutController.submit")
        XCTAssertEqual(hits[0].chain[0].toSymbol, "TaxService.computeRegionalTax")

        // CommonJS destructured require with alias: `const { computeFee: calcFee } = require('./helper')`
        let cjsCaller = """
        const { computeFee: calcFee } = require('./helper');

        function runOrder(total) {
            return calcFee(total);
        }
        """
        let baseCjsHelper = """
        function computeFee(total) {
            return total * 0.02;
        }
        module.exports = { computeFee };
        """
        let headCjsHelper = """
        function computeFee(total) {
            return total * 0.04;
        }
        module.exports = { computeFee };
        """
        let cjsHits = StaticDependencyTracer.traceIndirectHits(
            verifiedRanges: [makeVerifiedRange(stepSymbol: "runOrder", path: "cjs/order.js", range: 3...5)],
            parsedDiff: [
                makeModifiedDiffFile(
                    path: "cjs/helper.js",
                    deletedBaseLines: 2...2,
                    addedHeadLines: 2...2,
                    prevOldLine: 1,
                    nextOldLine: 3,
                    prevNewLine: 1,
                    nextNewLine: 3
                )
            ],
            baseFiles: [
                "cjs/order.js": makeFile("cjs/order.js", cjsCaller),
                "cjs/helper.js": makeFile("cjs/helper.js", baseCjsHelper),
            ],
            headFiles: [
                "cjs/order.js": makeFile("cjs/order.js", cjsCaller),
                "cjs/helper.js": makeFile("cjs/helper.js", headCjsHelper),
            ],
            directHits: []
        )
        XCTAssertEqual(cjsHits.count, 1)
        XCTAssertEqual(cjsHits[0].chain.count, 1)
        XCTAssertEqual(cjsHits[0].chain[0].fromSymbol, "runOrder")
        XCTAssertEqual(cjsHits[0].chain[0].toSymbol, "computeFee")
        XCTAssertEqual(cjsHits[0].chain[0].toPath, "cjs/helper.js")
    }

    func testGoAndRustTraceableChains() {
        let goCaller = """
        package billing

        func Submit(calc *TaxCalc, amount float64) float64 {
            return calc.ComputeTax(amount)
        }
        """
        let baseGoTax = """
        package billing

        type TaxCalc struct{}

        func (t *TaxCalc) ComputeTax(amount float64) float64 {
            return amount * 0.1
        }
        """
        let headGoTax = """
        package billing

        type TaxCalc struct{}

        func (t *TaxCalc) ComputeTax(amount float64) float64 {
            return amount * 0.2
        }
        """

        let goHits = StaticDependencyTracer.traceIndirectHits(
            verifiedRanges: [makeVerifiedRange(stepSymbol: "Submit", path: "pkg/checkout.go", range: 3...5)],
            parsedDiff: [
                makeModifiedDiffFile(
                    path: "pkg/tax.go",
                    deletedBaseLines: 6...6,
                    addedHeadLines: 6...6,
                    prevOldLine: 5,
                    nextOldLine: 7,
                    prevNewLine: 5,
                    nextNewLine: 7
                )
            ],
            baseFiles: [
                "pkg/checkout.go": makeFile("pkg/checkout.go", goCaller),
                "pkg/tax.go": makeFile("pkg/tax.go", baseGoTax),
            ],
            headFiles: [
                "pkg/checkout.go": makeFile("pkg/checkout.go", goCaller),
                "pkg/tax.go": makeFile("pkg/tax.go", headGoTax),
            ],
            directHits: []
        )
        XCTAssertEqual(goHits.count, 1)
        XCTAssertEqual(goHits[0].chain[0].toSymbol, "TaxCalc.ComputeTax")

        let rustCaller = """
        pub fn submit(amount: f64) -> f64 {
            TaxCalc::compute_tax(amount)
        }
        """
        let baseRustTax = """
        pub struct TaxCalc;

        impl TaxCalc {
            pub fn compute_tax(amount: f64) -> f64 {
                amount * 0.1
            }
        }
        """
        let headRustTax = """
        pub struct TaxCalc;

        impl TaxCalc {
            pub fn compute_tax(amount: f64) -> f64 {
                amount * 0.25
            }
        }
        """

        let rustHits = StaticDependencyTracer.traceIndirectHits(
            verifiedRanges: [makeVerifiedRange(stepSymbol: "submit", path: "src/checkout.rs", range: 1...3)],
            parsedDiff: [
                makeModifiedDiffFile(
                    path: "src/tax.rs",
                    deletedBaseLines: 5...5,
                    addedHeadLines: 5...5,
                    prevOldLine: 4,
                    nextOldLine: 6,
                    prevNewLine: 4,
                    nextNewLine: 6
                )
            ],
            baseFiles: [
                "src/checkout.rs": makeFile("src/checkout.rs", rustCaller),
                "src/tax.rs": makeFile("src/tax.rs", baseRustTax),
            ],
            headFiles: [
                "src/checkout.rs": makeFile("src/checkout.rs", rustCaller),
                "src/tax.rs": makeFile("src/tax.rs", headRustTax),
            ],
            directHits: []
        )
        XCTAssertEqual(rustHits.count, 1)
        XCTAssertEqual(rustHits[0].chain[0].toSymbol, "TaxCalc.compute_tax")
    }

    func testTier3AmbiguousUnknownReceiverMethodProducesNoHitWhileUniqueResolves() {
        let caller = """
        struct Flow {
            func run(obj: Any) -> Int {
                let a = obj.ambiguousCalc()
                let b = obj.uniqueRegionalCalc()
                return a + b
            }
        }
        """
        let baseTargets = """
        struct Alpha {
            func ambiguousCalc() -> Int {
                return 1
            }
            func uniqueRegionalCalc() -> Int {
                return 10
            }
        }
        struct Beta {
            func ambiguousCalc() -> Int {
                return 2
            }
        }
        """
        let headTargets = """
        struct Alpha {
            func ambiguousCalc() -> Int {
                return 99
            }
            func uniqueRegionalCalc() -> Int {
                return 20
            }
        }
        struct Beta {
            func ambiguousCalc() -> Int {
                return 2
            }
        }
        """

        let diff = [
            UnifiedDiffFile(
                oldPath: "Sources/Targets.swift",
                newPath: "Sources/Targets.swift",
                isDeleted: false,
                isAdded: false,
                isRenamed: false,
                hunks: [
                    UnifiedDiffHunk(
                        oldStart: 1,
                        oldCount: 13,
                        newStart: 1,
                        newCount: 13,
                        header: "@@ -1,13 +1,13 @@",
                        lines: [],
                        changeBlocks: [
                            UnifiedDiffChangeBlock(
                                deletedBaseLines: 3...3,
                                addedHeadLines: 3...3,
                                prevOldLine: 2,
                                nextOldLine: 4,
                                prevNewLine: 2,
                                nextNewLine: 4,
                                hunkHeader: "@@ -1,13 +1,13 @@"
                            ),
                            UnifiedDiffChangeBlock(
                                deletedBaseLines: 6...6,
                                addedHeadLines: 6...6,
                                prevOldLine: 5,
                                nextOldLine: 7,
                                prevNewLine: 5,
                                nextNewLine: 7,
                                hunkHeader: "@@ -1,13 +1,13 @@"
                            ),
                        ]
                    )
                ]
            )
        ]

        let hits = StaticDependencyTracer.traceIndirectHits(
            verifiedRanges: [makeVerifiedRange(stepSymbol: "Flow.run", path: "Sources/Flow.swift", range: 2...6)],
            parsedDiff: diff,
            baseFiles: [
                "Sources/Flow.swift": makeFile("Sources/Flow.swift", caller),
                "Sources/Targets.swift": makeFile("Sources/Targets.swift", baseTargets),
            ],
            headFiles: [
                "Sources/Flow.swift": makeFile("Sources/Flow.swift", caller),
                "Sources/Targets.swift": makeFile("Sources/Targets.swift", headTargets),
            ],
            directHits: []
        )

        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits[0].chain[0].toSymbol, "Alpha.uniqueRegionalCalc")
    }
}
