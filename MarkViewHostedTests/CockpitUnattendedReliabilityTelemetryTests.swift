import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension CockpitUnattendedReliabilityHostTests {
    func testTelemetryClassifiesWorkCategoriesAggregatesTokensRequestsCostAndPersistsPerStep() throws {
        let steps = checkWorkCategories()
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        var run = try makeTelemetryRun(steps: steps, startedAt: t0)
        let liveTelemetry = try checkLiveTelemetry(run, startedAt: t0)

        // Persisting step telemetry keeps historical numbers even when live logs are no longer passed.
        for stepTelemetry in liveTelemetry.byStep.values {
            run.recordStepTelemetry(stepTelemetry)
        }
        let encoded = try JSONEncoder().encode(run)
        let decoded = try JSONDecoder().decode(CockpitRun.self, from: encoded)
        let historical = CockpitRunTelemetry.build(run: decoded, live: false, now: t0.addingTimeInterval(900), eventsByAgent: [:])
        XCTAssertEqual(historical.modelRequests, 5)
        XCTAssertEqual(historical.totalTokens, 110_000)
        XCTAssertEqual(CockpitRunTelemetry.formatTokens(1_420_000), "1.42M")
        XCTAssertEqual(CockpitRunTelemetry.formatTokens(48_500), "48.5K")
        XCTAssertEqual(CockpitRunTelemetry.formatCost(0.3), "$0.30")
    }

    func testAStepNobodyStatedACategoryForIsCountedUnderNoneWhateverItsTitleSays() throws {
        // A step added by hand, with a title full of telling words, beside a step the planner named a category for.
        let byHand = step("Fix the review findings, test and deploy the release", detail: StepDetail(agent: "Claude Code"))
        var planned = step("Implement checkout service", detail: StepDetail(agent: "Codex"))
        planned.category = .coding
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let run = try makeTelemetryRun(steps: [byHand, planned, step("Run automated tests", kind: .tests)], startedAt: t0)
        let telemetry = CockpitRunTelemetry.build(run: run, live: true, now: t0.addingTimeInterval(480),
                                                  eventsByAgent: telemetryEvents(startedAt: t0), logSupportedAgents: ["Claude Code", "Codex"])

        XCTAssertNil(telemetry.byStep[byHand.id]?.category)
        XCTAssertEqual(telemetry.byStep[planned.id]?.category, .coding)
        XCTAssertEqual(telemetry.byCategory.map(\.category), [.coding, .testing, nil], "the steps with no category are a row of their own, last")
        let unstated = try XCTUnwrap(telemetry.byCategory.last)
        XCTAssertEqual(unstated.category.label, "Not stated")
        XCTAssertEqual([unstated.stepCount, unstated.tokens, unstated.requests], [1, 20_000, 2])

        // What a run measured is kept as it was: it reads back the same, with and without a category.
        var kept = run
        for measured in telemetry.byStep.values { kept.recordStepTelemetry(measured) }
        let read = try JSONDecoder().decode(CockpitRun.self, from: JSONEncoder().encode(kept))
        let later = CockpitRunTelemetry.build(run: read, live: false, now: t0.addingTimeInterval(900), eventsByAgent: [:])
        XCTAssertNil(later.byStep[byHand.id]?.category)
        XCTAssertEqual(later.byStep[planned.id]?.category, .coding)
    }

    private func checkWorkCategories() -> [CockpitStep] {
        // What a step is for is stated: by the planner for its own steps, by the kind for MarkView's.
        var designStep = step("Architecture & spec design", detail: StepDetail(agent: "Claude Code"))
        designStep.category = .design
        var codingStep = step("Implement checkout service", detail: StepDetail(agent: "Codex"))
        codingStep.category = .coding
        let testStep = step("Run automated tests", kind: .tests, detail: StepDetail(agent: "Codex"))
        let reviewStep = step("Independent review", kind: .review, detail: StepDetail(agent: "Claude Code"))
        let fixStep = step("Fix review findings", kind: .fix, detail: StepDetail(agent: "Codex"))
        let deployStep = step("Release and deploy", kind: .release, detail: StepDetail(agent: "Codex"))

        XCTAssertEqual(CockpitWorkCategory.stated(for: designStep), .design)
        XCTAssertEqual(CockpitWorkCategory.stated(for: codingStep), .coding)
        XCTAssertEqual(CockpitWorkCategory.stated(for: testStep), .testing)
        XCTAssertEqual(CockpitWorkCategory.stated(for: reviewStep), .review)
        XCTAssertEqual(CockpitWorkCategory.stated(for: fixStep), .fixing)
        XCTAssertEqual(CockpitWorkCategory.stated(for: deployStep), .delivery)
        // The words of a title state nothing: such a step has no category, whatever it is called.
        XCTAssertNil(CockpitWorkCategory.stated(for: step("Fix the review findings, test and deploy the release")))
        return [designStep, codingStep, testStep, reviewStep, fixStep, deployStep]
    }

    /// A run with its design and coding steps done and the test step running.
    private func makeTelemetryRun(steps: [CockpitStep], startedAt t0: Date) throws -> CockpitRun {
        let plan = makePlan(steps: steps)
        let approval = try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false))
        var run = CockpitRun(plan: plan)
        XCTAssertTrue(run.start(approval: approval, at: 0, now: t0))
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Designed", build: "b1"), now: t0.addingTimeInterval(120)))
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Coded", build: "b2"), now: t0.addingTimeInterval(420)))
        return run
    }

    private func telemetryEvents(startedAt t0: Date) -> [String: [UsageEvent]] {
        return [
            "Claude Code": [
                UsageEvent(date: t0.addingTimeInterval(30), tokens: 12_000, costUSD: 0.18, split: .init(input: 8_000, output: 2_000, cached: 2_000)),
                UsageEvent(date: t0.addingTimeInterval(90), tokens: 8_000, costUSD: 0.12, split: .init(input: 5_000, output: 1_500, cached: 1_500))
            ],
            "Codex": [
                UsageEvent(date: t0.addingTimeInterval(200), tokens: 50_000, costUSD: nil, split: .init(input: 30_000, output: 10_000, cached: 10_000)),
                UsageEvent(date: t0.addingTimeInterval(350), tokens: 30_000, costUSD: nil, split: .init(input: 20_000, output: 5_000, cached: 5_000)),
                // Live running step (step 3: testStep, running at t0+420..t0+480)
                UsageEvent(date: t0.addingTimeInterval(450), tokens: 10_000, costUSD: nil, split: .init(input: 7_000, output: 2_000, cached: 1_000))
            ]
        ]
    }

    private func checkLiveTelemetry(_ run: CockpitRun, startedAt t0: Date) throws -> CockpitRunTelemetry {
        let eventsByAgent = telemetryEvents(startedAt: t0)
        let liveTelemetry = CockpitRunTelemetry.build(
            run: run,
            live: true,
            now: t0.addingTimeInterval(480),
            eventsByAgent: eventsByAgent,
            logSupportedAgents: ["Claude Code", "Codex"]
        )

        XCTAssertEqual(liveTelemetry.modelRequests, 5)
        XCTAssertEqual(liveTelemetry.totalTokens, 110_000)
        XCTAssertEqual(liveTelemetry.inputTokens, 70_000)
        XCTAssertEqual(liveTelemetry.outputTokens, 20_500)
        XCTAssertEqual(liveTelemetry.cachedTokens, 19_500)
        XCTAssertEqual(liveTelemetry.totalCostUSD ?? 0, 0.30, accuracy: 0.0001)
        XCTAssertTrue(liveTelemetry.untrackedAgents.isEmpty)

        let codingRow = try XCTUnwrap(liveTelemetry.byCategory.first { $0.category == .coding })
        XCTAssertEqual(codingRow.tokens, 80_000)
        XCTAssertEqual(codingRow.requests, 2)
        XCTAssertEqual(codingRow.durationSeconds, 300, accuracy: 0.1)

        let designRow = try XCTUnwrap(liveTelemetry.byCategory.first { $0.category == .design })
        XCTAssertEqual(designRow.tokens, 20_000)
        XCTAssertEqual(designRow.requests, 2)
        return liveTelemetry
    }
}
