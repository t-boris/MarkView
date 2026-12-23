import Foundation

// MARK: - Comparison Engine

/// Pure same-snapshot two-trace comparison engine (REQ-006, DEC-010).
public enum OrganismComparisonEngine {
    fileprivate struct CompositeKey: Hashable, Sendable {
        let stepKey: String
        let attemptNumber: Int
    }

    /// The spans of both runs that carry valid comparison fields `(non-empty stepKey, attemptNumber >= 1)`.
    fileprivate struct SpanIndex {
        let byKeyA: [CompositeKey: [OrganismImportedSpan]]
        let byKeyB: [CompositeKey: [OrganismImportedSpan]]

        /// Nil when the key names exactly one span in each run.
        func unpairedReason(for key: CompositeKey?) -> OrganismUnpairedReason? {
            guard let key else { return .missingFields }
            let countA = byKeyA[key]?.count ?? 0
            let countB = byKeyB[key]?.count ?? 0
            if countA == 1 && countB == 1 { return nil }
            return countA > 1 || countB > 1 ? .ambiguousKey : .noCounterpart
        }
    }

    /// Compares `recordingA` and `recordingB` on a shared elapsed-time axis (`t = 0` at each recording's start).
    /// Throws `OrganismTraceImportError.incompatibleSnapshotsForComparison` if `snapshotId` differs,
    /// even when both recordings share the same base `gitRevision`.
    public static func compare(
        _ recordingA: OrganismImportedRecording,
        _ recordingB: OrganismImportedRecording
    ) throws -> OrganismTraceComparison {
        guard recordingA.snapshotId == recordingB.snapshotId else {
            throw OrganismTraceImportError.incompatibleSnapshotsForComparison(
                snapshotA: recordingA.snapshotId,
                snapshotB: recordingB.snapshotId
            )
        }

        let index = SpanIndex(byKeyA: indexed(recordingA.spans), byKeyB: indexed(recordingB.spans))
        let pairs = pairedSpans(recordingA.spans, index: index)
        let onlyInA = unpairedSpans(recordingA.spans, run: "A", index: index)
        let onlyInB = unpairedSpans(recordingB.spans, run: "B", index: index)
        return OrganismTraceComparison(
            recordingA, recordingB,
            pairs: pairs,
            unpaired: (onlyInA, onlyInB),
            divergences: divergences(pairs: pairs, unpaired: onlyInA + onlyInB)
        )
    }

    // MARK: - Pairing

    private static func indexed(_ spans: [OrganismImportedSpan]) -> [CompositeKey: [OrganismImportedSpan]] {
        var result: [CompositeKey: [OrganismImportedSpan]] = [:]
        for span in spans {
            if let key = compositeKey(for: span) {
                result[key, default: []].append(span)
            }
        }
        return result
    }

    private static func pairedSpans(_ spansA: [OrganismImportedSpan], index: SpanIndex) -> [OrganismSpanComparisonPair] {
        let pairs = spansA.compactMap { span -> OrganismSpanComparisonPair? in
            guard let key = compositeKey(for: span), index.unpairedReason(for: key) == nil,
                  let counterpart = index.byKeyB[key]?.first else { return nil }
            return OrganismSpanComparisonPair(
                stepKey: key.stepKey, attemptNumber: key.attemptNumber,
                a: span, b: counterpart, messages: compareMessages(span, counterpart)
            )
        }
        return pairs.sorted { lhs, rhs in
            let lStart = min(lhs.startOffsetMsA, lhs.startOffsetMsB)
            let rStart = min(rhs.startOffsetMsA, rhs.startOffsetMsB)
            if lStart != rStart { return lStart < rStart }
            if lhs.stepKey != rhs.stepKey { return lhs.stepKey < rhs.stepKey }
            return lhs.attemptNumber < rhs.attemptNumber
        }
    }

    private static func unpairedSpans(
        _ spans: [OrganismImportedSpan], run: String, index: SpanIndex
    ) -> [OrganismUnpairedSpan] {
        let unpaired = spans.compactMap { span in
            index.unpairedReason(for: compositeKey(for: span)).map { OrganismUnpairedSpan(span, run: run, reason: $0) }
        }
        return unpaired.sorted { lhs, rhs in
            if lhs.startOffsetMs != rhs.startOffsetMs { return lhs.startOffsetMs < rhs.startOffsetMs }
            return lhs.spanKey < rhs.spanKey
        }
    }

    private static func compositeKey(for span: OrganismImportedSpan) -> CompositeKey? {
        guard let stepKey = span.stepKey?.trimmingCharacters(in: .whitespacesAndNewlines),
              !stepKey.isEmpty,
              let attempt = span.attemptNumber,
              attempt >= 1 else {
            return nil
        }
        return CompositeKey(stepKey: stepKey, attemptNumber: attempt)
    }
}
