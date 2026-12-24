// Source fixtures for StaticDependencyTracerResolutionTests.

enum TypeBindingSwiftFixture {
    static let caller = """
        struct CheckoutController {
            private let pricing: PricingEngine

            func run(amount: Double) -> Double {
                let helper = TaxHelper()
                return pricing.compute(amount) + helper.compute(amount)
            }
        }
        """
    static let pricing = """
        struct PricingEngine {
            func compute(_ amount: Double) -> Double {
                return amount * 1.0
            }
        }
        """
    static let baseTaxHelper = """
        struct TaxHelper {
            func compute(_ amount: Double) -> Double {
                return amount * 0.05
            }
        }
        """
    static let headTaxHelper = """
        struct TaxHelper {
            func compute(_ amount: Double) -> Double {
                return amount * 0.09
            }
        }
        """
    static let sources = TraceSources(
        base: [
            "Sources/CheckoutController.swift": caller,
            "Sources/PricingEngine.swift": pricing,
            "Sources/TaxHelper.swift": baseTaxHelper,
        ],
        changes: [
            "Sources/TaxHelper.swift": headTaxHelper,
        ]
    )
}

enum ShadowedParameterFixture {
    static let caller = """
        struct Processor {
            func run(items: [Double], defaultRate: Double) -> [Double] {
                let adjusted = items.map(computeFee)
                return adjusted.map { $0 * defaultRate }
            }
        }
        """
    static let baseFees = """
        let defaultRate: Double = 0.05

        func computeFee(_ value: Double) -> Double {
            return value * 0.1
        }
        """
    static let headFees = """
        let defaultRate: Double = 0.99

        func computeFee(_ value: Double) -> Double {
            return value * 0.2
        }
        """
    static let sources = TraceSources(
        base: [
            "Sources/Processor.swift": caller,
            "Sources/Fees.swift": baseFees,
        ],
        changes: [
            "Sources/Fees.swift": headFees,
        ]
    )
}

enum SwiftExtensionFixture {
    static let flow = """
        struct CheckoutFlow {
            func submit(
                amount: Double,
                tax: TaxCalculator
            ) -> Double {
                return self.applyExtra(tax.computeTax(amount))
            }
        }
        """
    static let baseExtension = """
        extension CheckoutFlow {
            func applyExtra(_ value: Double) -> Double {
                return value + 1.0
            }
        }
        """
    static let headExtension = """
        extension CheckoutFlow {
            func applyExtra(_ value: Double) -> Double {
                return value + 5.0
            }
        }
        """
    static let tax = """
        struct TaxCalculator {
            func computeTax(_ amount: Double) -> Double {
                return amount * 0.1
            }
        }
        """
    static let sources = TraceSources(
        base: [
            "Sources/CheckoutFlow.swift": flow,
            "Sources/CheckoutFlow+Extra.swift": baseExtension,
            "Sources/TaxCalculator.swift": tax,
        ],
        changes: [
            "Sources/CheckoutFlow+Extra.swift": headExtension,
        ]
    )
}

enum TypeScriptClassMethodFixture {
    static let caller = """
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
    static let baseTax = """
        export class TaxService {
            computeRegionalTax(amount: number): number {
                return amount * 0.05;
            }
        }
        """
    static let headTax = """
        export class TaxService {
            computeRegionalTax(amount: number): number {
                return amount * 0.08;
            }
        }
        """
    static let sources = TraceSources(
        base: [
            "web/controller.ts": caller,
            "web/tax.ts": baseTax,
        ],
        changes: [
            "web/tax.ts": headTax,
        ]
    )
}

/// CommonJS destructured require with alias: `const { computeFee: calcFee } = require('./helper')`.
enum CommonJSRequireFixture {
    static let caller = """
        const { computeFee: calcFee } = require('./helper');

        function runOrder(total) {
            return calcFee(total);
        }
        """
    static let baseHelper = """
        function computeFee(total) {
            return total * 0.02;
        }
        module.exports = { computeFee };
        """
    static let headHelper = """
        function computeFee(total) {
            return total * 0.04;
        }
        module.exports = { computeFee };
        """
    static let sources = TraceSources(
        base: [
            "cjs/order.js": caller,
            "cjs/helper.js": baseHelper,
        ],
        changes: [
            "cjs/helper.js": headHelper,
        ]
    )
}

enum GoMethodFixture {
    static let caller = """
        package billing

        func Submit(calc *TaxCalc, amount float64) float64 {
            return calc.ComputeTax(amount)
        }
        """
    static let baseTax = """
        package billing

        type TaxCalc struct{}

        func (t *TaxCalc) ComputeTax(amount float64) float64 {
            return amount * 0.1
        }
        """
    static let headTax = """
        package billing

        type TaxCalc struct{}

        func (t *TaxCalc) ComputeTax(amount float64) float64 {
            return amount * 0.2
        }
        """
    static let sources = TraceSources(
        base: [
            "pkg/checkout.go": caller,
            "pkg/tax.go": baseTax,
        ],
        changes: [
            "pkg/tax.go": headTax,
        ]
    )
}

enum RustAssociatedFunctionFixture {
    static let caller = """
        pub fn submit(amount: f64) -> f64 {
            TaxCalc::compute_tax(amount)
        }
        """
    static let baseTax = """
        pub struct TaxCalc;

        impl TaxCalc {
            pub fn compute_tax(amount: f64) -> f64 {
                amount * 0.1
            }
        }
        """
    static let headTax = """
        pub struct TaxCalc;

        impl TaxCalc {
            pub fn compute_tax(amount: f64) -> f64 {
                amount * 0.25
            }
        }
        """
    static let sources = TraceSources(
        base: [
            "src/checkout.rs": caller,
            "src/tax.rs": baseTax,
        ],
        changes: [
            "src/tax.rs": headTax,
        ]
    )
}

enum AmbiguousReceiverFixture {
    static let caller = """
        struct Flow {
            func run(obj: Any) -> Int {
                let a = obj.ambiguousCalc()
                let b = obj.uniqueRegionalCalc()
                return a + b
            }
        }
        """
    static let baseTargets = """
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
    static let headTargets = """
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
    static let sources = TraceSources(
        base: [
            "Sources/Flow.swift": caller,
            "Sources/Targets.swift": baseTargets,
        ],
        changes: [
            "Sources/Targets.swift": headTargets,
        ]
    )
}
