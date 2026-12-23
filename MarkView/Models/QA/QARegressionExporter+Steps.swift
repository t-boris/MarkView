import Foundation

// The statements inside each `test.step`: one recorded browser action, or the measurable expectation.

extension QARegressionExporter {
    static func renderStepBody(_ step: QARecordedStep, targetURL: String) -> [String] {
        switch step.kind {
        case .navigate:
            return [navigationStatement(to: step.value, targetURL: targetURL)]

        case .click:
            return locatorStatement(step, action: "click") { clickStatement(step, on: $0) }

        case .fill:
            return locatorStatement(step, action: "fill") { fillStatement(step, on: $0) }

        case .select:
            return locatorStatement(step, action: "select") { "    await \($0.playwrightExpression()).selectOption(\(jsString(step.value)));" }

        case .key:
            return ["    await page.keyboard.press(\(jsString(step.value)));"]

        case .scroll:
            return scrollStatements(direction: step.direction)

        case .wait:
            return ["    await page.waitForTimeout(\(max(0, step.amount)));"]

        case .inspect, .http:
            return ["    // Non-browser action (\(step.kind.rawValue)) skipped in Playwright replay."]
        }
    }

    private static func navigationStatement(to value: String, targetURL: String) -> String {
        let navArg = navigationArgument(for: value, targetURL: targetURL)
        if navArg.isEmpty {
            return "    await page.goto(new URL('', baseURL).toString());"
        }
        return "    await page.goto(new URL(\(jsString(navArg)), baseURL).toString());"
    }

    private static func scrollStatements(direction: String) -> [String] {
        let sign = direction.lowercased() == "up" ? "-" : ""
        return [
            "    await page.evaluate(() => {",
            "      window.scrollBy(0, \(sign)Math.round(window.innerHeight * 0.8));",
            "    });"
        ]
    }

    /// The statement for a step that acts on an element, or a TODO line when the step has no target yet.
    private static func locatorStatement(
        _ step: QARecordedStep,
        action: String,
        statement: (QALocatorSpec) -> String
    ) -> [String] {
        guard let locator = step.locator, !locator.isEmpty else {
            return ["    // TODO: Supply target locator for \(action) step before replay."]
        }
        return [statement(locator)]
    }

    private static func uploadStatement(_ expression: String) -> String {
        "    await \(expression).setInputFiles(fileURLToPath(new URL(\(jsString("./\(testImageFileName)")), import.meta.url)));"
    }

    private static func clickStatement(_ step: QARecordedStep, on locator: QALocatorSpec) -> String {
        let expr = locator.playwrightExpression()
        if step.valueKind == .fileUpload {
            return uploadStatement(expr)
        }
        return "    await \(expr).click();"
    }

    private static func fillStatement(_ step: QARecordedStep, on locator: QALocatorSpec) -> String {
        let expr = locator.playwrightExpression()
        switch step.valueKind {
        case .envVar:
                let envName = (step.envVarName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let safeName = envName.isEmpty ? "QA_SECRET" : envName
            return "    await \(expr).fill(requiredEnv(\(jsString(safeName))));"
        case .fileUpload:
            return uploadStatement(expr)
        case .plain:
            return "    await \(expr).fill(\(jsString(step.value)));"
        }
    }

    static func renderExpectationBody(
        _ expectation: QARegressionExpectation,
        targetURL: String,
        referenceFileName: String
    ) -> [String] {
        switch expectation {
        case .none:
            return [
                "    // Define a behavioral assertion or approve a regional visual reference before exporting.",
                "    throw new Error('No measurable expectation has been configured for this regression test.');"
            ]

        case .behavioral(let assertion):
            return behavioralBody(assertion, targetURL: targetURL)

        case .visual(let visual):
            return visualBody(visual, referenceFileName: referenceFileName)
        }
    }

    private static func behavioralBody(_ assertion: QABehavioralAssertion, targetURL: String) -> [String] {
        if assertion.kind == .pageHasURL,
           let statement = pageURLStatement(assertion.expectedValue, targetURL: targetURL) {
            return [statement]
        }
        if assertion.kind.needsLocator && assertion.locator.isEmpty {
            return ["    // TODO: Supply target locator for expected assertion before replay."]
        }
        return ["    \(assertion.playwrightStatement())"]
    }

    /// A URL expectation on the tested origin, or a path, is resolved against the base URL; nil means the value is matched as written.
    private static func pageURLStatement(_ expectedValue: String, targetURL: String) -> String? {
        let raw = expectedValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        let scrubbed = QASecretGuard.scrubURL(raw).url
        if let expectedURL = URL(string: scrubbed),
           let baseURL = URL(string: targetURL),
           expectedURL.scheme != nil,
           expectedURL.host != nil,
           sameOrigin(expectedURL, baseURL) {
            let navArg = navigationArgument(for: scrubbed, targetURL: targetURL)
            return "    await expect(page).toHaveURL(new URL(\(jsString(navArg)), baseURL).toString());"
        }
        if scrubbed.hasPrefix("/") {
            return "    await expect(page).toHaveURL(new URL(\(jsString(scrubbed)), baseURL).toString());"
        }
        return nil
    }

    private static func regionLine(_ region: QACaptureRegion) -> String {
        switch region {
            case .element(let locator):
                let expr = locator.isEmpty ? "page.locator('body')" : locator.playwrightExpression()
                return "      region: { kind: 'element', locator: \(expr) },"
            case .clip(let x, let y, let width, let height):
                return "      region: { kind: 'clip', clip: { x: \(x), y: \(y), width: \(width), height: \(height) } },"
        }
    }

    private static func visualBody(_ visual: QAVisualExpectation, referenceFileName: String) -> [String] {
        let rendering = visual.rendering
        let tolerance = visual.tolerance
        let maxDiffPixelsValue = tolerance.maxDiffPixels.map(String.init) ?? "null"
        return [
            "    await expectVisualRegionMatch(page, testInfo, {",
            "      referencePath: new URL(\(jsString("./\(referenceFileName)")), import.meta.url),",
            regionLine(visual.region),
            "      rendering: {",
            "        viewport: { width: \(rendering.viewportWidth), height: \(rendering.viewportHeight) },",
            "        deviceScaleFactor: \(jsNumber(rendering.deviceScaleFactor)),",
            "        colorScheme: \(jsString(rendering.colorScheme)),",
            "        reducedMotion: \(jsString(rendering.reducedMotion)),",
            "        animations: \(jsString(rendering.animations)),",
            "        locale: \(jsString(rendering.locale)),",
            "        timezoneId: \(jsString(rendering.timezoneId)),",
            "      },",
            "      tolerance: {",
            "        maxDiffPixelRatio: \(jsNumber(tolerance.maxDiffPixelRatio)),",
            "        maxDiffPixels: \(maxDiffPixelsValue),",
            "        threshold: \(jsNumber(tolerance.threshold)),",
            "      },",
            "    });"
        ]
    }
}
