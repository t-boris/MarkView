import CoreGraphics
import Foundation

// End-to-End QA (feature end-to-end-qa, REQ-008): what Accessibility can measure of a native window, for the review. Foundation only;
// checked by tools/tests/qa-native-tests.sh.

// MARK: - Evidence for the review

enum QANativeEvidence {
    /// A control smaller than this on both sides is a small target (points).
    static let smallTarget: CGFloat = 24

    /// What the window shows by measure, in the vocabulary of the page evidence. Only what Accessibility can tell is measured; the rest
    /// stays zero. A target is small when both of its sides are under 24 pt (an ordinary push button is 22 pt high and wide enough to hit).
    /// When something reaches past the window's right edge, `horizontalScrollPixels` carries how far, so the summary reports it.
    static func make(from elements: [QANativeElement], windowFrame: CGRect) -> QAPageEvidence {
        let (nodes, _) = QANativeTree.flatten(elements, maxDepth: Int.max)
        var measurement = Measurement(windowFrame: windowFrame)
        for index in nodes.indices { measurement.measure(nodes[index], at: index) }
        var evidence = measurement.evidence
        if evidence.beyondRightEdge.count > 0 { evidence.horizontalScrollPixels = Int(measurement.overshoot.rounded(.up)) }
        return evidence
    }

    /// The measures of one window, taken node by node in reading order.
    private struct Measurement {
        let windowFrame: CGRect
        var evidence = QAPageEvidence()
        /// Nodes past the right edge: what is inside them is not listed again.
        var beyond = Set<Int>()
        var overshoot: CGFloat = 0

        mutating func measure(_ node: QANativeNode, at index: Int) {
            noteUnlabeled(node)
            guard let frame = node.element.frame, frame.width > 0, frame.height > 0 else { return }
            noteSmallTarget(node, frame: frame)
            noteBeyondRightEdge(node, at: index, frame: frame)
        }

        private mutating func noteUnlabeled(_ node: QANativeNode) {
            let element = node.element
            guard node.interactive, node.name.isEmpty,
                  QANativeRoles.targets.contains(element.role) || element.hasPress || element.role == "AXRow" else { return }
            note(&evidence.unlabeledControls, describe(node, size: false))
        }

        private mutating func noteSmallTarget(_ node: QANativeNode, frame: CGRect) {
            let element = node.element
            guard QANativeRoles.targets.contains(element.role), QANativeRoles.windowControls[element.subrole] == nil, element.enabled,
                  frame.width < smallTarget, frame.height < smallTarget else { return }
            note(&evidence.smallTargets, describe(node, size: true))
        }

        /// The outermost elements past the edge; what a scroll area holds is meant to be scrolled to.
        private mutating func noteBeyondRightEdge(_ node: QANativeNode, at index: Int, frame: CGRect) {
            guard !node.insideScrollArea, node.element.role != "AXWindow", frame.maxX > windowFrame.maxX + 1 else { return }
            beyond.insert(index)
            if let parent = node.parent, beyond.contains(parent) { return }
            note(&evidence.beyondRightEdge, describe(node, size: false) + " right edge at \(Int((frame.maxX - windowFrame.minX).rounded()))pt")
            overshoot = max(overshoot, frame.maxX - windowFrame.maxX)
        }

        private func note(_ tally: inout QAPageEvidence.Tally, _ sample: String) {
            tally.count += 1
            if tally.samples.count < QAPageEvidence.maxSamples { tally.samples.append(QANativeTree.clip(sample, QAPageEvidence.sampleLimit)) }
        }

        private func describe(_ node: QANativeNode, size: Bool) -> String {
            var text = node.name.isEmpty ? node.kind : "\(node.kind) \"\(QANativeTree.clip(node.name, 40))\""
            if let frame = node.element.frame {
                if size { text += " \(Int(frame.width.rounded()))x\(Int(frame.height.rounded()))pt" }
                text += " @\(Int((frame.minX - windowFrame.minX).rounded())),\(Int((frame.minY - windowFrame.minY).rounded()))"
            }
            return text
        }
    }
}
