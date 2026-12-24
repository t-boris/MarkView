import Foundation

/// Finds the time no recorded span accounts for (REQ-004, REQ-005).
enum OrganismObservationGapFinder {
    private typealias Interval = (start: Double, end: Double)

    static func gaps(in spans: [OrganismImportedSpan]) -> [OrganismObservationGap] {
        var childrenByParentKey: [String: [OrganismImportedSpan]] = [:]
        for span in spans {
            if let parentId = span.parentSpanId {
                childrenByParentKey["\(span.traceId):\(parentId)", default: []].append(span)
            }
        }

        var gaps = gapsBetweenSpans(spans)
        for parent in spans where parent.endOffsetMs > parent.startOffsetMs {
            guard let children = childrenByParentKey[parent.spanKey], !children.isEmpty else { continue }
            gaps += gapsInside(parent, children: children)
        }

        return gaps.sorted { lhs, rhs in
            if lhs.startOffsetMs != rhs.startOffsetMs { return lhs.startOffsetMs < rhs.startOffsetMs }
            if lhs.endOffsetMs != rhs.endOffsetMs { return lhs.endOffsetMs < rhs.endOffsetMs }
            return lhs.id < rhs.id
        }
    }

    /// A quiet interval between independent spans has no parent.
    private static func gapsBetweenSpans(_ spans: [OrganismImportedSpan]) -> [OrganismObservationGap] {
        var gaps: [OrganismObservationGap] = []
        var coveredUntil = 0.0
        for span in spans.sorted(by: { $0.startOffsetMs < $1.startOffsetMs }) {
            if span.startOffsetMs - coveredUntil >= OrganismTraceConstants.minimumObservationGapMs {
                gaps.append(OrganismObservationGap(
                    id: "gap:recording#\(gaps.count)", startOffsetMs: coveredUntil, endOffsetMs: span.startOffsetMs,
                    reason: "unobserved_interval"
                ))
            }
            coveredUntil = max(coveredUntil, span.endOffsetMs)
        }
        return gaps
    }

    private static func gapsInside(
        _ parent: OrganismImportedSpan,
        children: [OrganismImportedSpan]
    ) -> [OrganismObservationGap] {
        var uncovered: [Interval] = []
        var cursor = parent.startOffsetMs
        for covered in coveredIntervals(of: parent, by: children) {
            uncovered.append((cursor, covered.start))
            cursor = max(cursor, covered.end)
        }
        uncovered.append((cursor, parent.endOffsetMs))

        return uncovered
            .filter { $0.end - $0.start >= OrganismTraceConstants.minimumObservationGapMs }
            .enumerated()
            .map { index, interval in
                OrganismObservationGap(
                    id: "gap:\(parent.spanKey)#\(index + 1)", parentSpanKey: parent.spanKey,
                    startOffsetMs: interval.start, endOffsetMs: interval.end, reason: "unobserved_interval"
                )
            }
    }

    /// The children's time clipped to the parent, with overlapping intervals merged.
    private static func coveredIntervals(
        of parent: OrganismImportedSpan,
        by children: [OrganismImportedSpan]
    ) -> [Interval] {
            let rawIntervals: [(start: Double, end: Double)] = children.compactMap { child in
                let s = max(parent.startOffsetMs, child.startOffsetMs)
                let e = min(parent.endOffsetMs, child.endOffsetMs)
                return e > s ? (s, e) : nil
            }.sorted { $0.start != $1.start ? $0.start < $1.start : $0.end < $1.end }

            var merged: [(start: Double, end: Double)] = []
            for interval in rawIntervals {
                if let last = merged.last, interval.start <= last.end {
                    merged[merged.count - 1].end = max(last.end, interval.end)
                } else {
                    merged.append(interval)
                }
            }
        return merged
    }
}
