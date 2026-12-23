import Foundation
import XCTest
@testable import MarkViewCore

final class OrganismTraceAndComparisonTests: XCTestCase {
    /// The payment service repository a recording is taken from, and its commit.
    typealias PaymentRepo = (repo: URL, commit: String)

    // MARK: - Helpers

    func makeTempGitRepo(name: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mv-organism-trace-\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }

        try runGit(["init", "-b", "main"], in: dir)
        try runGit(["config", "user.name", "Organism Trace Test"], in: dir)
        try runGit(["config", "user.email", "organism-trace@example.com"], in: dir)
        return dir
    }

    func makeTempBundleDir(name: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mv-organism-bundle-\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    @discardableResult
    func runGit(_ args: [String], in dir: URL) throws -> String {
        let res = Subprocess.runBlocking(SubprocessSpec(
            executable: "git",
            arguments: ["-C", dir.path] + args,
            timeout: 20
        ))
        guard res.succeeded else {
            throw XCTSkip("git \(args.joined(separator: " ")) failed: \(res.stderr)")
        }
        return res.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func writeFile(_ relPath: String, content: String, in root: URL) throws {
        try AtomicFile.write(content, to: root.appendingPathComponent(relPath))
    }

    @discardableResult
    func commitAll(_ message: String, in repo: URL) throws -> String {
        try runGit(["add", "-A"], in: repo)
        try runGit(["commit", "-m", message], in: repo)
        return try runGit(["rev-parse", "HEAD"], in: repo)
    }

    func writeJSON(_ object: Any, to url: URL) throws {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        try AtomicFile.write(data, to: url)
    }

    func otlpAttr(_ key: String, string value: String) -> [String: Any] {
        ["key": key, "value": ["stringValue": value]]
    }

    func otlpAttr(_ key: String, intString value: Int64) -> [String: Any] {
        ["key": key, "value": ["intValue": String(value)]]
    }

    func otlpAttr(_ key: String, int value: Int) -> [String: Any] {
        ["key": key, "value": ["intValue": value]]
    }

    func otlpAttr(_ key: String, bool value: Bool) -> [String: Any] {
        ["key": key, "value": ["boolValue": value]]
    }

    func otlpAttr(_ key: String, double value: Double) -> [String: Any] {
        ["key": key, "value": ["doubleValue": value]]
    }

    func makeOTLPPayload(
        serviceName: String,
        extraResourceAttrs: [[String: Any]] = [],
        spans: [[String: Any]]
    ) -> [String: Any] {
        var resAttrs: [[String: Any]] = [otlpAttr("service.name", string: serviceName)]
        resAttrs.append(contentsOf: extraResourceAttrs)
        return [
            "resourceSpans": [
                [
                    "resource": ["attributes": resAttrs],
                    "scopeSpans": [
                        [
                            "scope": ["name": "test-instrumentation", "version": "1.0.0"],
                            "spans": spans,
                        ],
                    ],
                ],
            ],
        ]
    }

    func createPaymentGoRepo(name: String) throws -> PaymentRepo {
        let repo = try makeTempGitRepo(name: name)
        try writeFile("go.mod", content: "module example.com/payments\n\ngo 1.22\n", in: repo)
        for (path, content) in Self.paymentSources {
            try writeFile(path, content: content, in: repo)
        }
        let commit = try commitAll("Initial Go payment service", in: repo)
        return (repo, commit)
    }
}

extension OrganismTraceAndComparisonTests {
    /// The Go sources of the payment service, by path.
    private static let paymentSources: [String: String] = [
        "internal/payment/handler.go": """
        package payment

        import "example.com/payments/internal/storage"

        func CreatePayment(repo *storage.Repo, amount int) error {
            svc := &Service{repo: repo}
            return svc.Authorize(amount)
        }
        """,
        "internal/payment/service.go": """
        package payment

        import (
            "example.com/payments/internal/adapter"
            "example.com/payments/internal/storage"
        )

        type Service struct {
            repo    *storage.Repo
            gateway *adapter.Gateway
        }

        func (s *Service) Authorize(amount int) error {
            if err := s.CheckFraud(amount); err != nil {
                return err
            }
            if err := s.CheckBalance(amount); err != nil {
                return err
            }
            if err := s.gateway.Charge(amount); err != nil {
                return err
            }
            return s.repo.InsertPayment(amount)
        }

        func (s *Service) CheckFraud(amount int) error {
            return nil
        }

        func (s *Service) CheckBalance(amount int) error {
            return nil
        }
        """,
        "internal/adapter/gateway.go": """
        package adapter

        type Gateway struct{}

        func (g *Gateway) Charge(amount int) error {
            return nil
        }
        """,
        "internal/storage/payments_repo.go": """
        package storage

        type Repo struct{}

        func (r *Repo) InsertPayment(amount int) error {
            return nil
        }
        """,
        "internal/audit/logger.go": """
        package audit

        func RecordEvent(event string) {}
        """,
    ]
}
