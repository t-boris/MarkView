@testable import MarkViewCore

/// The revisions and diffs the impact analyzer tests run over.
enum PRImpactFixtures {
    static let baseCheckout = RevisionFileContent(
        path: "Sources/CheckoutController.swift",
        text: """
        import Foundation

        enum CheckoutController {
            static func submitOrder(total: Int) -> Int {
                let verified = validateAmount(total)
                return PricingEngine.computeFinalTotal(verified)
            }

            static func validateAmount(_ total: Int) -> Int {
                return max(0, total)
            }

            static func formatReceiptBanner(title: String) -> String {
                let label = ReceiptFormatter.header(title)
                return label
            }

            static func debugSummary() -> String {
                return "ok"
            }
        }
        """
    )

    static let headCheckout = RevisionFileContent(
        path: "Sources/CheckoutController.swift",
        text: """
        import Foundation

        enum CheckoutController {
            static func submitOrder(total: Int) -> Int {
                let verified = validateAmount(total)
                return PricingEngine.computeFinalTotal(verified)
            }

            static func validateAmount(_ total: Int) -> Int {
                return max(1, total)
            }

            static func formatReceiptBanner(title: String) -> String {
                let label = ReceiptFormatter.header(title)
                return label
            }

            static func debugSummary() -> String {
                return "updated-debug-only"
            }
        }
        """
    )

    static let basePricing = RevisionFileContent(
        path: "Sources/PricingEngine.swift",
        text: """
        import Foundation

        enum PricingEngine {
            static func computeFinalTotal(_ amount: Int) -> Int {
                return amount + TaxCalculator.computeTax(amount)
            }
        }
        """
    )

    static let baseTax = RevisionFileContent(
        path: "Sources/TaxCalculator.swift",
        text: """
        import Foundation

        enum TaxCalculator {
            static func computeTax(_ amount: Int) -> Int {
                return amount / 10
            }
        }
        """
    )

    static let headTax = RevisionFileContent(
        path: "Sources/TaxCalculator.swift",
        text: """
        import Foundation

        enum TaxCalculator {
            static func computeTax(_ amount: Int) -> Int {
                return amount / 8
            }
        }
        """
    )

    // ReceiptFormatter lives in the same file as an unrelated changed helper;
    // formatReceiptBanner calls ReceiptFormatter.header (unchanged), NOT ReceiptFormatter.footer (changed).
    static let baseReceipt = RevisionFileContent(
        path: "Sources/ReceiptFormatter.swift",
        text: """
        import Foundation

        enum ReceiptFormatter {
            static func header(_ title: String) -> String {
                return "=== " + title + " ==="
            }

            static func footer(_ note: String) -> String {
                return "--- " + note
            }
        }
        """
    )

    static let headReceipt = RevisionFileContent(
        path: "Sources/ReceiptFormatter.swift",
        text: """
        import Foundation

        enum ReceiptFormatter {
            static func header(_ title: String) -> String {
                return "=== " + title + " ==="
            }

            static func footer(_ note: String) -> String {
                return "*** " + note
            }
        }
        """
    )

    static let regressionDiff = """
    diff --git a/Sources/CheckoutController.swift b/Sources/CheckoutController.swift
    --- a/Sources/CheckoutController.swift
    +++ b/Sources/CheckoutController.swift
    @@ -8,7 +8,7 @@

         static func validateAmount(_ total: Int) -> Int {
    -        return max(0, total)
    +        return max(1, total)
         }

         static func formatReceiptBanner(title: String) -> String {
    @@ -16,6 +16,6 @@
         }

         static func debugSummary() -> String {
    -        return "ok"
    +        return "updated-debug-only"
         }
     }
    diff --git a/Sources/TaxCalculator.swift b/Sources/TaxCalculator.swift
    --- a/Sources/TaxCalculator.swift
    +++ b/Sources/TaxCalculator.swift
    @@ -2,6 +2,6 @@

     enum TaxCalculator {
         static func computeTax(_ amount: Int) -> Int {
    -        return amount / 10
    +        return amount / 8
         }
     }
    diff --git a/Sources/ReceiptFormatter.swift b/Sources/ReceiptFormatter.swift
    --- a/Sources/ReceiptFormatter.swift
    +++ b/Sources/ReceiptFormatter.swift
    @@ -6,6 +6,6 @@
         }

         static func footer(_ note: String) -> String {
    -        return "--- " + note
    +        return "*** " + note
         }
     }
    """

    static let baseAuth = RevisionFileContent(
        path: "Sources/Auth.swift",
        text: """
        enum Auth {
            static func signIn() -> Bool {
                return true
            }
        }
        """
    )

    static let headAuth = RevisionFileContent(
        path: "Sources/Auth.swift",
        text: """
        enum Auth {
            static func signIn() -> Bool {
                return false
            }
        }
        """
    )

    static let authDiff = """
    diff --git a/Sources/Auth.swift b/Sources/Auth.swift
    --- a/Sources/Auth.swift
    +++ b/Sources/Auth.swift
    @@ -1,5 +1,5 @@
     enum Auth {
         static func signIn() -> Bool {
    -        return true
    +        return false
         }
     }
    """
}
