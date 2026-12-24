import Foundation
import XCTest
@testable import MarkViewCore

extension OrganismAnatomyTests {
    // MARK: - Test 2: Backend Go Microservice Anatomy, Protocols, Layout & External Exchanges

    func testBackendGoMicroserviceAnatomyProtocolsLayoutAndExchanges() throws {
        let arranged = try arrangeAnatomy(files: Self.paymentsServiceFiles)
        assertBackendProfileAndOrgans(arranged.anatomy)
        assertBackendChannels(arranged.anatomy)
        assertBackendSpatialLayout(arranged.anatomy, layout: arranged.layout)
        assertBackendVitalFlows(arranged.anatomy)
        assertBackendExternalExchanges(arranged.anatomy)
    }

    private func assertBackendProfileAndOrgans(_ anatomy: OrganismAnatomy) {
        // Archetype & Body Profile.
        XCTAssertEqual(anatomy.profile.archetype, .backendService)
        XCTAssertGreaterThan(anatomy.profile.complexityScore, 0)
        XCTAssertLessThanOrEqual(anatomy.profile.complexityScore, 100)
        XCTAssertFalse(anatomy.profile.summary.isEmpty)

        // Organ classifications.
        XCTAssertEqual(anatomy.organs["mod:pkg/httpapi"]?.system, .sensory)
        XCTAssertEqual(anatomy.organs["mod:pkg/billing"]?.system, .nervous)
        XCTAssertEqual(anatomy.organs["mod:pkg/fraudgrpc"]?.system, .circulatory)
        XCTAssertEqual(anatomy.organs["mod:pkg/store"]?.system, .digestive)
        // Shared types are contracts, and a client of an outside API is an adapter: neither is foundation or runtime.
        XCTAssertEqual(anatomy.organs["mod:pkg/types"]?.system, .connective)
        XCTAssertEqual(anatomy.organs["mod:pkg/stripeadapter"]?.system, .respiratory)
    }

    private func assertBackendChannels(_ anatomy: OrganismAnatomy) {
        // Protocols detected across inter-organ channels.
        let primaryProtocols = Set(anatomy.channels.map(\.primaryProtocol))
        XCTAssertTrue(primaryProtocols.contains(.httpRpc), "Expected .httpRpc in \(primaryProtocols)")
        XCTAssertTrue(primaryProtocols.contains(.grpc), "Expected .grpc in \(primaryProtocols)")
        XCTAssertTrue(primaryProtocols.contains(.storage), "Expected .storage in \(primaryProtocols)")
        XCTAssertTrue(primaryProtocols.contains(.inProcess), "Expected .inProcess in \(primaryProtocols)")

        // DEC-018: Distinguish static imports vs runtime calls vs runtime protocol channels and extract flowing elements.
        let chApiToBilling = anatomy.channels.first { $0.sourceModuleId == "mod:pkg/httpapi" && $0.targetModuleId == "mod:pkg/billing" }
        XCTAssertEqual(chApiToBilling?.channelKind, .runtimeCall, "httpapi -> billing calls billing.Charge and must be runtimeCall")
        XCTAssertTrue(chApiToBilling?.flowingElements?.contains(where: { $0.name.contains("billing.Charge") && $0.kind == "call" }) == true)

        let chApiToTypes = anatomy.channels.first { $0.sourceModuleId == "mod:pkg/httpapi" && $0.targetModuleId == "mod:pkg/types" }
        XCTAssertEqual(chApiToTypes?.channelKind, .staticImport, "httpapi -> types only imports a data struct and must be staticImport")
        XCTAssertTrue(chApiToTypes?.payloadLabel.contains("Static Import") == true)

        let chBillingToStripe = anatomy.channels.first { $0.sourceModuleId == "mod:pkg/billing" && $0.targetModuleId == "mod:pkg/stripeadapter" }
        XCTAssertEqual(chBillingToStripe?.channelKind, .runtimeProtocol)
        XCTAssertTrue(chBillingToStripe?.flowingElements?.contains(where: { $0.kind == "http" || $0.name.contains("SendPayment") }) == true)

        let chBillingToStore = anatomy.channels.first { $0.sourceModuleId == "mod:pkg/billing" && $0.targetModuleId == "mod:pkg/store" }
        XCTAssertEqual(chBillingToStore?.channelKind, .runtimeProtocol)
        XCTAssertTrue(chBillingToStore?.flowingElements?.contains(where: { $0.kind == "sql" || $0.name.contains("SaveLedger") }) == true)
    }

    private func assertBackendSpatialLayout(_ anatomy: OrganismAnatomy, layout: OrganismLayoutSnapshot) {
        // Anatomical 3D layout invariants.
        assertNoOrganOverlaps(layout)
        let sensoryPos = try? XCTUnwrap(layout.modulePositions["mod:pkg/httpapi"]?.position)
        let digestivePos = try? XCTUnwrap(layout.modulePositions["mod:pkg/store"]?.position)
        let skeletalPos = try? XCTUnwrap(layout.modulePositions["mod:pkg/types"]?.position)
        XCTAssertNotNil(sensoryPos)
        XCTAssertNotNil(digestivePos)
        XCTAssertNotNil(skeletalPos)
        if let sensoryPos, let digestivePos, let skeletalPos {
            XCTAssertGreaterThan(sensoryPos.y, digestivePos.y, "Sensory crown must sit above visceral digestive chamber")
            XCTAssertLessThan(skeletalPos.z, 0.0, "Skeletal spine organ must sit dorsally at z < 0")
        }
        XCTAssertGreaterThanOrEqual(anatomy.spineAxis.count, 3)
        XCTAssertTrue(anatomy.spineAxis.allSatisfy { $0.z < 0 })
    }

    private func assertBackendVitalFlows(_ anatomy: OrganismAnatomy) {
        // Vital flows from HTTP handler/server through billing to store & external adapters.
        XCTAssertFalse(anatomy.vitalFlows.isEmpty)
        let allFlowModules = Set(anatomy.vitalFlows.flatMap(\.involvedModuleIds))
        XCTAssertTrue(allFlowModules.contains("mod:pkg/billing"))
        XCTAssertTrue(
            allFlowModules.contains("mod:pkg/store") || allFlowModules.contains("mod:pkg/fraudgrpc") || allFlowModules.contains("mod:pkg/stripeadapter"),
            "Vital flows should traverse downstream organs"
        )
        for flow in anatomy.vitalFlows {
            XCTAssertFalse(flow.steps.isEmpty)
            XCTAssertEqual(flow.steps.first?.startPhase ?? -1, 0.0, accuracy: 1e-3)
            XCTAssertEqual(flow.steps.last?.endPhase ?? -1, 1.0, accuracy: 1e-3)
        }
    }

    private func assertBackendExternalExchanges(_ anatomy: OrganismAnatomy) {
        // External boundary exchanges (HTTP JSON in -> gRPC Protobuf, SQL Rows, HTTPS JSON out).
        let exchanges = anatomy.externalExchanges
        XCTAssertTrue(exchanges.contains(where: { $0.peerKind == .networkClient && $0.transport == .httpRpc && $0.dataFormat.contains("JSON") }))
        XCTAssertTrue(exchanges.contains(where: { $0.transport == .grpc && $0.dataFormat.contains("Protobuf") }))
        XCTAssertTrue(exchanges.contains(where: { $0.peerKind == .database && $0.transport == .storage && $0.dataFormat.contains("SQL") }))
        XCTAssertTrue(exchanges.contains(where: { $0.peerKind == .externalApi && $0.transport == .httpRpc }))

        for ex in exchanges {
            XCTAssertFalse(ex.evidence.isEmpty, "Exchange \(ex.id) must cite source evidence lines")
            let norm = ellipsoidNorm(ex.position, envelope: anatomy.bodyBounds)
            XCTAssertGreaterThan(norm, 1.05, "External exchange \(ex.id) must sit strictly outside bodyBounds (norm=\(norm))")
        }

        // Vital flow should link to inbound HTTP trigger and outbound sinks.
        XCTAssertTrue(anatomy.vitalFlows.contains(where: { $0.inboundExchangeId == "ext:http-clients" }))
        XCTAssertTrue(anatomy.vitalFlows.contains(where: { !$0.outboundExchangeIds.isEmpty }))
    }
}

extension OrganismAnatomyTests {
    /// A Go payments service: HTTP in, fraud check over gRPC, a ledger in SQL and an outside payment API.
    private static let paymentsServiceFiles: [String: String] = [
        "go.mod": """
        module example.com/payments

        go 1.22
        """,
        "cmd/server/main.go": """
        package main

        import (
            "net/http"
            "example.com/payments/pkg/httpapi"
        )

        func main() {
            mux := http.NewServeMux()
            mux.HandleFunc("/charge", httpapi.HandleCharge)
            _ = http.ListenAndServe(":8080", mux)
        }
        """,
        "pkg/httpapi/handler.go": """
        package httpapi

        import (
            "net/http"
            "example.com/payments/pkg/billing"
            "example.com/payments/pkg/types"
        )

        func HandleCharge(w http.ResponseWriter, r *http.Request) {
            req := types.Money{Cents: 2500, Currency: "USD"}
            _ = billing.Charge(req)
            w.WriteHeader(http.StatusOK)
        }
        """,
        "pkg/billing/engine.go": """
        package billing

        import (
            "example.com/payments/pkg/fraudgrpc"
            "example.com/payments/pkg/store"
            "example.com/payments/pkg/stripeadapter"
            "example.com/payments/pkg/types"
        )

        func Charge(amount types.Money) error {
            if err := fraudgrpc.CheckFraud(amount); err != nil {
                return err
            }
            if err := stripeadapter.SendPayment(amount); err != nil {
                return err
            }
            return store.SaveLedger(amount)
        }
        """,
        "pkg/fraudgrpc/client.go": """
        package fraudgrpc

        import (
            "google.golang.org/grpc"
            "example.com/payments/pkg/types"
        )

        func CheckFraud(amount types.Money) error {
            conn, err := grpc.Dial("fraud.internal:50051")
            if err != nil {
                return err
            }
            _ = conn
            return nil
        }
        """,
        "pkg/store/postgres.go": """
        package store

        import (
            "database/sql"
            "example.com/payments/pkg/types"
        )

        func SaveLedger(amount types.Money) error {
            var db *sql.DB
            _, err := db.Exec("INSERT INTO payments (cents) VALUES ($1)", amount.Cents)
            return err
        }
        """,
        "pkg/stripeadapter/adapter.go": """
        package stripeadapter

        import (
            "net/http"
            "example.com/payments/pkg/types"
        )

        func SendPayment(amount types.Money) error {
            resp, err := http.Post("https://api.stripe.com/v1/charges", "application/json", nil)
            if err != nil {
                return err
            }
            _ = resp
            return nil
        }
        """,
        "pkg/types/money.go": """
        package types

        type Money struct {
            Cents int64
            Currency string
        }
        """,
    ]
}
