import Foundation

// Playwright Regression Export (feature qa-turn-a-web-finding-into-a-repeatable, REQ-001, DEC-016..DEC-019): the measurable behavioral or approved visual expectation.

extension QARegressionExportModel {
    // MARK: - Measurable expectation editing

    func setExpectationMode(_ mode: ExpectationMode) {
        guard mode != expectationMode else { return }
        switch draft.expectation {
        case .behavioral(let assertion):
            savedBehavioral = assertion
        case .visual(let visual):
            savedVisual = visual
        case .none:
            break
        }
        switch mode {
        case .none:
            draft.expectation = .none
        case .behavioral:
            draft.expectation = .behavioral(savedBehavioral)
        case .visual:
            if savedVisual.referenceImagePNG == nil {
                savedVisual.rendering = draft.rendering
            }
            draft.expectation = .visual(savedVisual)
        }
    }

    func updateBehavioralAssertion(_ mutate: (inout QABehavioralAssertion) -> Void) {
        var assertion: QABehavioralAssertion
        if case .behavioral(let current) = draft.expectation {
            assertion = current
        } else {
            assertion = savedBehavioral
        }
        mutate(&assertion)
        savedBehavioral = assertion
        draft.expectation = .behavioral(assertion)
    }

    func updateVisualExpectation(_ mutate: (inout QAVisualExpectation) -> Void) {
        var visual: QAVisualExpectation
        if case .visual(let current) = draft.expectation {
            visual = current
        } else {
            visual = savedVisual
        }
        mutate(&visual)
        savedVisual = visual
        draft.expectation = .visual(visual)
    }

    func setVisualReferenceImage(_ data: Data, sourcePath: String) {
        guard let normalized = QAVisualDiff.normalizePNG(data) else {
            exportError = "The selected image could not be decoded as a valid PNG or JPEG."
            return
        }
        var visual: QAVisualExpectation
        if case .visual(let current) = draft.expectation {
            visual = current
        } else {
            visual = savedVisual
        }
        visual.referenceImagePNG = normalized
        visual.sourceImagePath = sourcePath
        visual.approved = false
        visual.approvedAt = nil
        savedVisual = visual
        draft.expectation = .visual(visual)
        exportError = nil
    }

    func cropFindingFrameAsReference(x: Int, y: Int, width: Int, height: Int) {
        guard let findingFrameURL else {
            exportError = "No finding screenshot is available to crop."
            return
        }
        guard let data = try? Data(contentsOf: findingFrameURL),
              let cropped = QAVisualDiff.cropPNG(data, x: x, y: y, width: width, height: height) else {
            exportError = "Could not crop the finding screenshot with region (\(x), \(y), \(width)x\(height))."
            return
        }
        var visual: QAVisualExpectation
        if case .visual(let current) = draft.expectation {
            visual = current
        } else {
            visual = savedVisual
        }
        visual.referenceImagePNG = cropped
        visual.sourceImagePath = findingFrameURL.path
        visual.region = .clip(x: x, y: y, width: width, height: height)
        visual.approved = false
        visual.approvedAt = nil
        savedVisual = visual
        draft.expectation = .visual(visual)
        exportError = nil
    }

    func setVisualReferenceApproved(_ approved: Bool) {
        guard case .visual(var visual) = draft.expectation else { return }
        if approved && (visual.referenceImagePNG == nil || visual.referenceImagePNG?.isEmpty == true) {
            visual.approved = false
            visual.approvedAt = nil
        } else {
            visual.approved = approved
            visual.approvedAt = approved ? Date() : nil
        }
        savedVisual = visual
        draft.expectation = .visual(visual)
    }
}
