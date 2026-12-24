// Source fixtures for StaticDependencyTracerChainTests.

enum SingleHopSwiftFixture {
    static let checkout = """
        struct CheckoutFlow {
            func submit(orderAmount: Double) -> Double {
                let tax = TaxCalculator.computeTax(amount: orderAmount)
                return orderAmount + tax
            }
        }
        """
    static let baseTax = """
        enum TaxCalculator {
            static func computeTax(amount: Double) -> Double {
                return amount * 0.08
            }
        }
        """
    static let headTax = """
        enum TaxCalculator {
            static func computeTax(amount: Double) -> Double {
                return amount * 0.10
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

enum ThreeHopSwiftFixture {
    static let checkout = """
        struct CheckoutFlow {
            func submit(total: Double) -> Double {
                return OrderValidator.validate(total)
            }
        }
        """
    static let validator = """
        enum OrderValidator {
            static func validate(_ total: Double) -> Double {
                return RuleEngine.apply(total)
            }
        }
        """
    static let engine = """
        enum RuleEngine {
            static func apply(_ total: Double) -> Double {
                return total * (1.0 - DiscountTable.rate)
            }
        }
        """
    static let baseDiscount = """
        enum DiscountTable {
            static let rate: Double = 0.15
        }
        """
    static let headDiscount = """
        enum DiscountTable {
            static let rate: Double = 0.25
        }
        """
    static let sources = TraceSources(
        base: [
            "Sources/CheckoutFlow.swift": checkout,
            "Sources/OrderValidator.swift": validator,
            "Sources/RuleEngine.swift": engine,
            "Sources/DiscountTable.swift": baseDiscount,
        ],
        changes: [
            "Sources/DiscountTable.swift": headDiscount,
        ]
    )
}

enum TypeScriptAliasFixture {
    static let checkout = """
        import { computeFee as calcFee } from './helper';

        export const renderCheckout = (subtotal: number): number => {
            return subtotal + calcFee(subtotal);
        };
        """
    static let helper = """
        import * as rates from './rates';

        export function computeFee(amount: number): number {
            return amount * rates.SERVICE_FEE;
        }
        """
    static let baseRates = """
        export const SERVICE_FEE = 0.02;
        """
    static let headRates = """
        export const SERVICE_FEE = 0.03;
        """
    static let sources = TraceSources(
        base: [
            "src/checkout.ts": checkout,
            "src/helper.ts": helper,
            "src/rates.ts": baseRates,
        ],
        changes: [
            "src/rates.ts": headRates,
        ]
    )
}

enum PythonFromImportFixture {
    static let checkout = """
        from utils import compute_fee

        def process_order(amount):
            fee = compute_fee(amount)
            return amount + fee
        """
    static let baseUtils = """
        def compute_fee(amount):
            return amount * 0.05

        def unused_helper():
            return 0
        """
    static let headUtils = """
        def compute_fee(amount):
            return amount * 0.07

        def unused_helper():
            return 0
        """
    static let sources = TraceSources(
        base: [
            "app/checkout.py": checkout,
            "app/utils.py": baseUtils,
        ],
        changes: [
            "app/utils.py": headUtils,
        ]
    )
}

enum CyclicSwiftFixture {
    static let baseCycle = """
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
    static let headCycle = """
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
    static let sources = TraceSources(
        base: [
            "Sources/Cycle.swift": baseCycle,
        ],
        changes: [
            "Sources/Cycle.swift": headCycle,
        ]
    )
}

/// The head revision no longer has the helper the base revision called.
enum DeletedHelperFixture {
    static let baseCheckout = """
        struct CheckoutFlow {
            func submit() -> Int {
                return LegacyHelper.run()
            }
        }
        """
    static let headCheckout = """
        struct CheckoutFlow {
            func submit() -> Int {
                return 0
            }
        }
        """
    static let baseLegacy = """
        enum LegacyHelper {
            static func run() -> Int {
                return 42
            }
        }
        """
    static let sources = TraceSources(
        base: [
            "Sources/CheckoutFlow.swift": baseCheckout,
            "Sources/LegacyHelper.swift": baseLegacy,
        ],
        head: [
            "Sources/CheckoutFlow.swift": headCheckout,
        ]
    )
}
