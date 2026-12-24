import Foundation

/// The counted checks of a bridge contract test: every check is printed, and the test asserts that none failed.
final class BridgeChecks {
    private(set) var failures = 0
    private(set) var checks = 0
    private let detailLimit: Int

    init(detailLimit: Int) {
        self.detailLimit = detailLimit
    }

    func callAsFunction(_ ok: Bool, _ message: String, _ detail: String = "") {
        checks += 1
        if !ok { failures += 1 }
        print("\(ok ? "ok  " : "FAIL") \(message) \(ok ? "" : String(detail.prefix(detailLimit)))")
    }
}

/// The lines a bridge logged for what it refused, or the messages its handlers took.
final class BridgeLog {
    var lines: [String] = []
}
