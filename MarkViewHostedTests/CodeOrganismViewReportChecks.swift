import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// What the shipping editor reported about the Organism view it was driven through.
extension EditorHostTests {
    @MainActor func checkViewReport(_ report: [String: Any], jsonText: String, bridge: ArchitectureBridgeRecorder) throws {
        XCTAssertEqual(report["visible"] as? Bool, true, "Organism view container is visible: \(jsonText)")
        XCTAssertEqual(report["hasThree"] as? Bool, true, "Three.js + OrbitControls loaded from local vendor bundle: \(jsonText)")
        XCTAssertEqual(report["hasCanvas"] as? Bool, true, "Organism mounted rendering canvas: \(jsonText)")
        XCTAssertGreaterThanOrEqual(report["langPills"] as? Int ?? 0, 2, "Language precision pills rendered: \(jsonText)")
        XCTAssertGreaterThanOrEqual(report["atlasLayers"] as? Int ?? 0, 7, "Engineering layer buttons rendered: \(jsonText)")

        XCTAssertEqual((report["atlasChecks"] as? [String])?.count, 56, "Both themes and both group sizes")

        // Focus bar, driven in the page as a person would.
        let focus = try XCTUnwrap(report["focus"] as? [String: Any], "focus report: \(jsonText)")
        checkFocusSearch(focus)
        checkFocusModes(focus)
        checkContentSearchRequests(bridge)
        checkLayerFilters(report, jsonText: jsonText)
        checkInsideMode(report, jsonText: jsonText)
        checkToolbarAndInspector(report, jsonText: jsonText)
    }

    private func checkFocusSearch(_ focus: [String: Any]) {
        let focusText = String(describing: focus)
        func shown(_ key: String) -> Int { focus[key] as? Int ?? -1 }
        let total = shown("totalModules")
        XCTAssertEqual(focus["errors"] as? [String], [], "The focus bar runs without a page error")
        XCTAssertGreaterThan(total, 2, focusText)
        XCTAssertEqual(shown("shownAtStart"), total, "Everything is shown before any focus: \(focusText)")
        XCTAssertEqual(focus["bannerHiddenAtStart"] as? Bool, true, focusText)
        XCTAssertTrue((focus["searchBanner"] as? String ?? "").contains("Search \"Charge\""), "The search says what it isolated: \(focusText)")
        XCTAssertEqual(shown("shownWhileSearching"), 1, "Only the module that holds the Charge function stays: \(focusText)")
        XCTAssertGreaterThanOrEqual(shown("searchHits"), 1, focusText)
        XCTAssertEqual(shown("contentHits"), 1, "A file found by its text is listed: \(focusText)")
        XCTAssertTrue((focus["contentBanner"] as? String ?? "").contains("by its text"), focusText)
        XCTAssertEqual(shown("shownWithContentHit"), 2, "The module of the file found by its text joins the result: \(focusText)")
        XCTAssertTrue((focus["bannerAfterOpeningHit"] as? String ?? "").contains("Search"), "Opening a result keeps the search: \(focusText)")
        XCTAssertEqual(focus["backToResults"] as? Bool, true, focusText)
        XCTAssertEqual(focus["searchValueAfterClear"] as? String, "", "Show everything empties the search field: \(focusText)")
        XCTAssertEqual(shown("shownAfterClear"), total, focusText)
    }

    private func checkFocusModes(_ focus: [String: Any]) {
        let focusText = String(describing: focus)
        func shown(_ key: String) -> Int { focus[key] as? Int ?? -1 }
        let total = shown("totalModules")
        XCTAssertEqual(focus["activeOnlyPressed"] as? String, "true", focusText)
        XCTAssertTrue((focus["activeBanner"] as? String ?? "").contains("Active"), focusText)
        XCTAssertEqual(shown("shownActiveOnly"), 1, "Active only shows the one marked element with its module: \(focusText)")
        XCTAssertGreaterThan(shown("shownActiveWithLinked"), 1, "Its linked elements join the Active set: \(focusText)")
        XCTAssertEqual(shown("shownAfterActiveOff"), total, focusText)
        XCTAssertTrue((focus["signalBanner"] as? String ?? "").contains("Signal from"), focusText)
        XCTAssertEqual(shown("shownSignalStart"), 1, "Nothing is reached from the Charge function, so a signal from it leaves only its module: \(focusText)")
        XCTAssertEqual(focus["bannerHiddenAfterSignal"] as? Bool, true, focusText)
        XCTAssertEqual(focus["arrangeModes"] as? [String], ["organs", "systems", "static", "runtime", "events"], focusText)
        for mode in ["organs", "systems", "static", "runtime", "events"] {
            XCTAssertEqual(shown("shownArranged_" + mode), total, "Arranged by \(mode), every module is drawn: \(focusText)")
        }
    }

    private func checkContentSearchRequests(_ bridge: ArchitectureBridgeRecorder) {
        let searchQueries = bridge.messages
            .compactMap { ($0["type"] as? String) == "arch" ? $0["payload"] as? [String: Any] : nil }
            .filter { ($0["action"] as? String) == "organismSearchContent" }
            .compactMap { $0["query"] as? String }
        XCTAssertTrue(searchQueries.contains("Charge"), "The page asked the app to search inside the files: \(bridge.messages)")
        XCTAssertEqual(searchQueries.last, "", "Clearing the search clears the text search too: \(searchQueries)")
    }

    private func checkLayerFilters(_ report: [String: Any], jsonText: String) {
        let atlasLabels = (report["atlasLabels"] as? [String]) ?? []
        XCTAssertTrue(atlasLabels.contains("Interface") && atlasLabels.contains("Transport") && atlasLabels.contains("Data") && atlasLabels.contains("Security"), "Engineering & Security layer labels present: \(atlasLabels)")
        XCTAssertEqual(report["atlasAllPressedInitially"] as? Bool, true, "All top-bar layer filters start enabled alongside All (DEC-022): \(jsonText)")
        XCTAssertEqual(report["atlasDistinctColors"] as? Int, report["atlasLayers"] as? Int, "Every top-bar layer filter has a distinct color (DEC-022): \(jsonText)")
        XCTAssertEqual(report["foundationAfterToggleOff"] as? String, "false", "Clicking one layer filter turns it off independently: \(jsonText)")
        XCTAssertEqual(report["allAfterFoundationOff"] as? String, "false", "Disabling a single layer switches All filter off: \(jsonText)")
        XCTAssertEqual(report["securityHeading"] as? String, "Security & Trust Boundaries", "Soloing Security renders Security Inspector overview: \(jsonText)")
        XCTAssertEqual(report["transportWhileSecuritySolo"] as? String, "false", "Soloing Security disables other layer filters: \(jsonText)")
        XCTAssertFalse(atlasLabels.contains("Circulatory") || atlasLabels.contains("Lymphatic") || atlasLabels.contains("Nutrient") || atlasLabels.contains("Skeleton"), "Biological layer jargon removed: \(atlasLabels)")
    }

    private func checkInsideMode(_ report: [String: Any], jsonText: String) {
        XCTAssertEqual(report["insideAfterToggle"] as? String, "true", "Inside Only mode toggle updated aria-pressed: \(jsonText)")
        XCTAssertEqual(report["insideBannerVisible"] as? Bool, true, "Inside Only floating banner shown when entering module interior: \(jsonText)")
        XCTAssertTrue((report["insideBannerTitle"] as? String ?? "").contains("Inside:"), "Inside banner names focused module: \(jsonText)")
        XCTAssertGreaterThanOrEqual(report["breadcrumbCount"] as? Int ?? 0, 2, "Breadcrumbs show System -> Module hierarchy: \(jsonText)")
        XCTAssertGreaterThanOrEqual(report["fileBreadcrumbCount"] as? Int ?? 0, 3, "Drilling into File updates breadcrumbs to System -> Module -> File: \(jsonText)")
        XCTAssertGreaterThanOrEqual(report["fnBreadcrumbCount"] as? Int ?? 0, 4, "Drilling into Function updates breadcrumbs to System -> Module -> File -> Function: \(jsonText)")
        XCTAssertEqual(report["soloShellInitial"] as? String, "true", "Shell Outline with interfaces defaults ON when entering Inside mode: \(jsonText)")
        XCTAssertEqual(report["soloShellAfterToggle"] as? String, "false", "Shell Outline toggle inside Inside mode switches cleanly: \(jsonText)")
        XCTAssertEqual(report["insideBannerHiddenAfterExit"] as? Bool, true, "Exiting Inside Only hides floating banner: \(jsonText)")
        XCTAssertEqual(report["shellAfterExit"] as? String, "true", "Exiting Inside Only restores Shell mode: \(jsonText)")
    }

    private func checkToolbarAndInspector(_ report: [String: Any], jsonText: String) {
        XCTAssertEqual(report["hasNavHud"] as? Bool, true, "Pan/orbit/zoom navigation HUD rendered: \(jsonText)")
        XCTAssertEqual(report["hasRevisionSelect"] as? Bool, true, "Revision/branch selector rendered in primary toolbar: \(jsonText)")
        XCTAssertEqual(report["hasCompareSelect"] as? Bool, true, "Compare vs branch/commit selector rendered in primary toolbar: \(jsonText)")
        XCTAssertEqual(report["panAfterToggle"] as? String, "true", "Move/Pan mode toggle updated aria-pressed: \(jsonText)")
        XCTAssertEqual(report["peelAfterToggle"] as? String, "true", "Peel shell mode toggle updated aria-pressed: \(jsonText)")
        XCTAssertEqual(report["importsAfterToggle"] as? String, "false", "Static Imports toggle updated aria-pressed: \(jsonText)")
        XCTAssertEqual(report["backboneAfterToggle"] as? String, "false", "Backbone toggle updated aria-pressed: \(jsonText)")
        XCTAssertEqual(report["hasSearchInput"] as? Bool, true, "Quick search input rendered inside System Inspector: \(jsonText)")
        XCTAssertEqual(report["inspectorHeading"] as? String, "System Inspector", "System Inspector heading rendered: \(jsonText)")
        XCTAssertGreaterThanOrEqual(report["kpiTiles"] as? Int ?? 0, 4, "KPI metric tiles rendered in System Inspector: \(jsonText)")
        XCTAssertEqual(report["clippedSections"] as? Int, 0, "Collapsible sections must not be flex-shrunk or clipped: \(jsonText)")
        XCTAssertEqual(report["inspectorScrollable"] as? Bool, true, "System Inspector body must scroll vertically when content overflows: \(jsonText)")
        XCTAssertEqual(report["archLegendHidden"] as? Bool, true, "2D graph legend hidden in Organism mode: \(jsonText)")
        XCTAssertEqual(report["identityVisible"] as? Bool, true, "System identity card rendered: \(jsonText)")
        XCTAssertEqual(report["labelsAfterToggle"] as? String, "false", "Labels toggle updated aria-pressed: \(jsonText)")
        XCTAssertEqual(report["sentOpen"] as? Bool, true, "organismOpenSource passed mvBridge contract: \(jsonText)")
    }

}
