import Foundation

extension GraphRAG {
    /// Per-content-type addendum appended to `skeletonSystemPrompt`. Keeps the
    /// generic structural rules but biases the chosen sections + deep-dive
    /// topics toward what makes sense for THIS kind of source material.
    static func contentTypeAddendum(for type: InsightContentType) -> String {
        let header = "DETECTED CONTENT TYPE: \(type.rawValue) (\(type.displayLabel)). Tailor the skeleton structure to this type:"
        let body = contentTypeGuidance[type] ?? contentTypeGuidance[.general] ?? ""
        return header + "\n" + body
    }

    /// What each content type asks of the skeleton. A new `InsightContentType` needs an entry here; without one it is
    /// treated as general.
    private static let contentTypeGuidance: [InsightContentType: String] = [
        .software: """
        - Hero: project name, one-line purpose, current build/release status badge.
        - Diagram(s): system architecture, trust boundaries, data flow, sequence of a key request.
        - Chart: readiness scorecard by domain, risk register severity, test coverage.
        - Tables: comparison of options/components, decision register, dependency matrix.
        - Cards: subsystems / services / modules.
        - Callout: most critical risk or contradiction.
        - Deep-dive topics: unresolved architecture questions, contradictions across docs, security gaps.
        """,
        .educational: """
        - Hero: course / module title, instructor, format, learning outcomes summary.
        - Diagram(s): concept map of how lessons connect, prerequisite graph, taxonomy of ideas.
        - Chart: weight of topics by lesson count / page count / assessment weight.
        - Tables: glossary, key formulas/definitions, comparison of frameworks, schedule.
        - Timeline: course schedule, week-by-week.
        - Cards: per-module summaries with key takeaways.
        - Callout: most important concept or common misconception.
        - Deep-dive topics: each module/chapter, hard concepts, exam-relevant areas, applications.
        """,
        .philosophy: """
        - Hero: thesis / central question / philosopher / school.
        - Diagram(s): argument structure (premises → conclusion), influence graph between thinkers, dialectic.
        - Chart: positions on a spectrum (e.g. realism vs anti-realism), historical periods.
        - Tables: comparison of positions, objections + replies, key arguments.
        - Timeline: development of the idea, key works.
        - Cards: core concepts / terms / thinkers.
        - Callout: most provocative claim or strongest counter-argument.
        - Deep-dive topics: each major argument, key counter-arguments, applications, related thinkers.
        """,
        .business: """
        - Hero: company / initiative, market position, key metric.
        - Diagram(s): value chain, org chart, market structure, customer journey.
        - Chart: revenue/cost trends, market share, KPI comparison, SWOT quadrants.
        - Tables: competitor comparison, segment analysis, financials.
        - Timeline: milestones, roadmap.
        - Cards: products / segments / strategic initiatives.
        - Callout: biggest risk or biggest opportunity.
        - Deep-dive topics: each strategic option, market segments, competitive threats.
        """,
        .history: """
        - Hero: era / event / region / central thesis.
        - Diagram(s): cause-and-effect chain, actor relationships, geographic spread.
        - Chart: events per period, casualties / population / economic figures over time.
        - Tables: comparison of factions / regimes / treaties.
        - Timeline: events in chronological order — primary structural element.
        - Cards: key figures, key battles, key documents.
        - Callout: contested interpretation or most under-appreciated fact.
        - Deep-dive topics: each major actor, key turning points, alternative interpretations.
        """,
        .scientific: """
        - Hero: research question, key finding, field.
        - Diagram(s): experimental setup, data flow, causal model.
        - Chart: results, comparisons across conditions, error bars, distributions.
        - Tables: methods comparison, results, prior work.
        - Cards: hypotheses / experiments / results.
        - Callout: limitation or surprising finding.
        - Deep-dive topics: methodology critique, related work, future research directions.
        """,
        .fiction: """
        - Hero: title, author, genre, one-paragraph premise.
        - Diagram(s): character relationship map, plot arc, narrative structure (acts/turning points).
        - Chart: character screen-time / chapter focus / sentiment arc.
        - Tables: character comparison, theme occurrences, locations.
        - Timeline: plot events.
        - Cards: characters, locations, themes.
        - Callout: central conflict or thematic claim.
        - Deep-dive topics: each major character, themes, symbolism, narrative devices, alternate readings.
        """,
        .journal: """
        - Hero: time range, dominant emotion / theme, count of entries.
        - Diagram(s): mood / topic over time, person-mention graph, place graph.
        - Chart: entry length per day/week, mood scores, topic frequencies.
        - Tables: recurring themes with example dates, people mentioned with frequency.
        - Timeline: notable events.
        - Cards: dominant themes, recurring people, places.
        - Callout: pattern or insight worth attention.
        - Deep-dive topics: each major theme, key people, periods of change.
        """,
        .news: """
        - Hero: event / story headline, when, where, parties involved.
        - Diagram(s): actor relationships, sequence of developments.
        - Chart: timeline of incidents, frequency of mentions, polling/sentiment if present.
        - Tables: claims vs counter-claims, key sources cited.
        - Timeline: how the story unfolded.
        - Cards: actors / organisations / locations.
        - Callout: most disputed fact or under-reported angle.
        - Deep-dive topics: each major actor, contested claims, related background, predicted next steps.
        """,
        .legal: """
        - Hero: matter / contract / case name, jurisdiction, status.
        - Diagram(s): party relationships, timeline of obligations, decision tree of clauses.
        - Chart: clause counts by category, deadlines, monetary figures.
        - Tables: rights vs obligations, comparison with prior versions, definitions.
        - Cards: key clauses, key parties, key dates.
        - Callout: highest-risk clause or open obligation.
        - Deep-dive topics: each material clause, indemnification, termination, liability, definitions.
        """,
        .recipe: """
        - Hero: dish / procedure name, yield, total time, difficulty.
        - Diagram(s): process flow, ingredient grouping, equipment needed.
        - Chart: ingredient ratios, step durations.
        - Tables: ingredient list with quantities, substitutions, nutritional info.
        - Timeline: steps in order.
        - Cards: technique notes, variations, troubleshooting.
        - Callout: most common failure mode or critical step.
        - Deep-dive topics: each technique, ingredient deep-dives, variations.
        """,
        .psychology: """
        - Hero: condition / framework / case, key claim.
        - Diagram(s): conceptual model, behaviour cycle, treatment pathway.
        - Chart: prevalence stats, outcome comparisons, symptom severity over time.
        - Tables: criteria, comparison of approaches, before/after.
        - Cards: symptoms, mechanisms, interventions.
        - Callout: most common misconception or critical safety note.
        - Deep-dive topics: each intervention, theoretical model, case examples.
        """,
        .general: """
        - Hero: best one-line characterisation of the corpus.
        - Mix structured types liberally — choose what fits the actual content.
        - Deep-dive topics: themes that warrant deeper investigation, contradictions, expandable sub-areas.
        """
    ]
}
