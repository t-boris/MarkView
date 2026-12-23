// Source fixtures for StaticDependencyTracerExclusionTests.

enum SiblingFunctionSwiftFixture {
    static let service = """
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
    static let baseShared = """
        enum Shared {
            static func unchangedHelper() -> Int {
                return 1
            }
            static func changedHelper() -> Int {
                return 10
            }
        }
        """
    static let headShared = """
        enum Shared {
            static func unchangedHelper() -> Int {
                return 1
            }
            static func changedHelper() -> Int {
                return 99
            }
        }
        """
    static let sources = TraceSources(
        base: [
            "Sources/Service.swift": service,
            "Sources/Shared.swift": baseShared,
        ],
        changes: [
            "Sources/Shared.swift": headShared,
        ]
    )
}

enum UnusedNamedImportFixture {
    static let checkout = """
        import { formatCurrency, applyTax } from './billing.js';

        export function renderTotal(amount) {
            return formatCurrency(amount);
        }

        export function computeInvoice(amount) {
            return applyTax(amount);
        }
        """
    static let baseBilling = """
        export function formatCurrency(amount) {
            return '$' + amount.toFixed(2);
        }

        export function applyTax(amount) {
            return amount * 1.08;
        }
        """
    static let headBilling = """
        export function formatCurrency(amount) {
            return '$' + amount.toFixed(2);
        }

        export function applyTax(amount) {
            return amount * 1.12;
        }
        """
    static let sources = TraceSources(
        base: [
            "web/checkout.js": checkout,
            "web/billing.js": baseBilling,
        ],
        changes: [
            "web/billing.js": headBilling,
        ]
    )
}

enum SideEffectImportFixture {
    static let app = """
        import './b.js';

        export function startApp() {
            return 42;
        }
        """
    static let baseImported = """
        export function secretHelper() {
            return 1;
        }
        """
    static let headImported = """
        export function secretHelper() {
            return 2;
        }
        """
    static let sources = TraceSources(
        base: [
            "web/a.js": app,
            "web/b.js": baseImported,
        ],
        changes: [
            "web/b.js": headImported,
        ]
    )
}

enum UnimportedCallFixture {
    static let caller = """
        export function runStep(x) {
            return hiddenHelper(x);
        }
        """
    static let baseOther = """
        export function hiddenHelper(x) {
            return x + 1;
        }
        """
    static let headOther = """
        export function hiddenHelper(x) {
            return x + 2;
        }
        """
    static let sources = TraceSources(
        base: [
            "src/caller.js": caller,
            "src/other.js": baseOther,
        ],
        changes: [
            "src/other.js": headOther,
        ]
    )
}

enum CommentedCallFixture {
    static let checkout = """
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
    static let baseTax = """
        enum TaxCalculator {
            static func computeTax() -> Double {
                return 0.08
            }
        }
        """
    static let headTax = """
        enum TaxCalculator {
            static func computeTax() -> Double {
                return 0.12
            }
        }
        """
    static let sources = TraceSources(
        base: [
            "Sources/CheckoutFlow.swift": checkout,
            "Sources/TaxCalculator.swift": baseTax,
        ],
        changes: [
            "Sources/TaxCalculator.swift": headTax,
        ]
    )
}

enum UnrelatedSiblingMethodFixture {
    static let caller = """
        struct Workflow {
            func step() -> Int {
                let svc = AccountService()
                return svc.unchangedAction()
            }
        }
        """
    static let baseService = """
        struct AccountService {
            func unchangedAction() -> Int {
                return 1
            }
            func unrelatedMutatingAction() -> Int {
                return 2
            }
        }
        """
    static let headService = """
        struct AccountService {
            func unchangedAction() -> Int {
                return 1
            }
            func unrelatedMutatingAction() -> Int {
                return 999
            }
        }
        """
    static let sources = TraceSources(
        base: [
            "Sources/Workflow.swift": caller,
            "Sources/AccountService.swift": baseService,
        ],
        changes: [
            "Sources/AccountService.swift": headService,
        ]
    )
}

enum DirectHitFixture {
    static let checkout = """
        struct CheckoutFlow {
            func submit() -> Double {
                return TaxCalculator.computeTax()
            }
        }
        """
    static let baseTax = """
        enum TaxCalculator {
            static func computeTax() -> Double {
                return 0.08
            }
        }
        """
    static let headTax = """
        enum TaxCalculator {
            static func computeTax() -> Double {
                return 0.10
            }
        }
        """
    static let sources = TraceSources(
        base: [
            "Sources/CheckoutFlow.swift": checkout,
            "Sources/TaxCalculator.swift": baseTax,
        ],
        changes: [
            "Sources/TaxCalculator.swift": headTax,
        ]
    )
}

enum CommentStrippingFixture {
    static let swiftSample = """
        // line 1 comment func fake()
        let a = "escaped \\" quote \\\\" /* not a comment */
        /* outer
           /* nested */
           still comment */ let real = `default`()
        let block = \"\"\"
        func insideString() {}
        \"\"\"
        """
}
