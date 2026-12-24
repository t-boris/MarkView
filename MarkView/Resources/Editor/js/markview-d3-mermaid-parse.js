        // ============================================================================
        // MERMAID SOURCE → {nodes, links, groups, direction} for the diagram canvas
        // (flowchart, ER and C4 syntax).
        // ============================================================================

        // Parse mermaid code into {nodes, links, groups}
        function parseMermaid(code) {
            const graph = {nodes: [], links: [], groups: [], nodeMap: {}, currentGroup: null, direction: 'LR',
                           meta: {src: {}, note: {}, evidence: []}};
            for (const line of code.split('\n')) parseMermaidLine(graph, line.trim());
            applyMermaidMeta(graph);
            const {nodes, links, groups, direction} = graph;
            return {nodes, links, groups, direction};
        }

        function parseMermaidLine(graph, trimmed) {
            // Each parser answers true when the line was its own.
            if (parseMermaidMeta(graph, trimmed) || isMermaidNoise(trimmed)) return;
            MERMAID_STATEMENT_PARSERS.some(parse => parse(graph, trimmed));
        }

        // Metadata comments written by the diagram generator
        function parseMermaidMeta(graph, trimmed) {
            let m = trimmed.match(/^%%\s+src\s+(\w+)\s+(\S+)/);
            if (m) { graph.meta.src[m[1]] = m[2]; return true; }
            m = trimmed.match(/^%%\s+note\s+(\w+)\s+(.+)/);
            if (m) { graph.meta.note[m[1]] = m[2]; return true; }
            m = trimmed.match(/^%%\s+evidence\s+(\w+)\s+(\w+)\s+(\S+)/);
            if (m) { graph.meta.evidence.push({from: m[1], to: m[2], ref: m[3]}); return true; }
            return false;
        }

        function isMermaidNoise(trimmed) {
            return !trimmed || ['%%', 'classDef', 'class ', 'pie'].some(prefix => trimmed.startsWith(prefix));
        }

        // Declares a node from `id`, an optional label (quotes stripped) and an optional :::class
        function declareMermaidNode(graph, id, label, kind) {
            if (label) label = label.replace(/^"(.*)"$/, '$1');
            let n = graph.nodeMap[id];
            if (n) updateMermaidNode(graph, n, label);
            else { n = graph.nodeMap[id] = {id, label: label || id, group: graph.currentGroup}; graph.nodes.push(n); }
            if (kind) n.kind = kind;
            return n;
        }

        function updateMermaidNode(graph, n, label) {
            if (label) n.label = label;
            if (graph.currentGroup && !n.group) n.group = graph.currentGroup;
        }

        function enterMermaidGroup(graph, name) {
            graph.currentGroup = name;
            graph.groups.push(name);
        }

        // Track subgroups: subgraph g1["Name"], subgraph "Name", subgraph Name
        function parseMermaidSubgraph(graph, trimmed) {
            const sgMatch = trimmed.match(/^subgraph\s+(?:\w+\s*\[\s*"([^"]+)"\s*\]|"([^"]+)"|(\S+))/);
            if (sgMatch) { enterMermaidGroup(graph, sgMatch[1] || sgMatch[2] || sgMatch[3]); return true; }
            if (trimmed !== 'end') return false;
            graph.currentGroup = null;
            return true;
        }

        // The direction of a flowchart; the other diagram headers carry nothing.
        function parseMermaidHeader(graph, trimmed) {
            const dirMatch = trimmed.match(/^(?:graph|flowchart)\s+(TB|TD|BT|LR|RL)/);
            if (dirMatch) { graph.direction = (dirMatch[1] === 'LR' || dirMatch[1] === 'RL') ? 'LR' : 'TB'; return true; }
            return ['graph', 'flowchart', 'erDiagram', 'sequenceDiagram'].some(prefix => trimmed.startsWith(prefix));
        }

        // Match edges: A --> B, A -->|label| B (labels in [...] / ["..."] optional, :::class optional)
        function parseMermaidEdge(graph, trimmed) {
            const edgeMatch = trimmed.match(/^(\w+)(?:\[("[^"]*"|[^\]]*)\])?(?::::(\w+))?\s*(-+->|-->|==>|-.->|--)\s*(?:\|([^|]*)\|)?\s*(\w+)(?:\[("[^"]*"|[^\]]*)\])?(?::::(\w+))?/);
            if (!edgeMatch) return false;
            const [, srcId, srcLabel, srcKind, , edgeLabel, tgtId, tgtLabel, tgtKind] = edgeMatch;
            declareMermaidNode(graph, srcId, srcLabel, srcKind);
            declareMermaidNode(graph, tgtId, tgtLabel, tgtKind);
            graph.links.push({source:srcId, target:tgtId, label:(edgeLabel||'').replace(/^"(.*)"$/, '$1').trim()});
            return true;
        }

        // Match standalone nodes: A["Label"]:::kind, A[Label], A{Label}, A(Label), A((Label))
        function parseMermaidNode(graph, trimmed) {
            const nodeMatch = trimmed.match(/^(\w+)[\[({]+(\x22[^\x22]*\x22|[^\]})]+)[\]})]+(?::::(\w+))?/);
            if (!nodeMatch) return false;
            declareMermaidNode(graph, nodeMatch[1], nodeMatch[2], nodeMatch[3]);
            return true;
        }

        // ER diagram: Entity ||--o{ Other : relation
        function parseMermaidRelationship(graph, trimmed) {
            const erMatch = trimmed.match(/^(\w+)\s+(\|[|o{}<>-]+)\s+(\w+)\s*:\s*(.+)/);
            if (!erMatch) return false;
            const [, src, , tgt, label] = erMatch;
            declareMermaidNode(graph, src); declareMermaidNode(graph, tgt);
            graph.links.push({source:src, target:tgt, label:label.trim()});
            return true;
        }

        // C4 syntax: Component(id, "Label", "Tech", "Description")
        function parseMermaidC4Element(graph, trimmed) {
            const c4Match = trimmed.match(/^(?:Component|Container|System|Person|ComponentDb|ContainerDb|SystemDb|System_Ext|Container_Ext|Component_Ext)\((\w+),\s*"([^"]+)"(?:,\s*"([^"]*)")?(?:,\s*"([^"]*)")?\)/);
            if (!c4Match) return false;
            const [, id, label, tech, desc] = c4Match;
            if (!graph.nodeMap[id]) {
                graph.nodeMap[id] = {id, label: label + (tech ? ' ['+tech+']' : ''), group:graph.currentGroup, description:desc||''};
                graph.nodes.push(graph.nodeMap[id]);
            }
            return true;
        }

        // C4 Container_Boundary / Boundary
        function parseMermaidC4Boundary(graph, trimmed) {
            const boundaryMatch = trimmed.match(/^(?:Container_Boundary|Boundary|Enterprise_Boundary|System_Boundary)\((\w+),\s*"([^"]+)"\)/);
            if (!boundaryMatch) return false;
            enterMermaidGroup(graph, boundaryMatch[2]);
            return true;
        }

        // C4 Relations: Rel(from, to, "label"), BiRel, Rel_D, Rel_U, Rel_L, Rel_R
        function parseMermaidC4Relation(graph, trimmed) {
            const relMatch = trimmed.match(/^(?:Rel|BiRel|Rel_D|Rel_U|Rel_L|Rel_R|Rel_Back)\((\w+),\s*(\w+),\s*"([^"]+)"(?:,\s*"([^"]*)")?\)/);
            if (!relMatch) return false;
            const [, src, tgt, label] = relMatch;
            if (graph.nodeMap[src] && graph.nodeMap[tgt]) graph.links.push({source:src, target:tgt, label:label});
            return true;
        }

        // Tried in this order.
        const MERMAID_STATEMENT_PARSERS = [parseMermaidSubgraph, parseMermaidHeader, parseMermaidEdge, parseMermaidNode,
            parseMermaidRelationship, parseMermaidC4Element, parseMermaidC4Boundary, parseMermaidC4Relation];

        function applyMermaidMeta({nodes, links, meta}) {
            nodes.forEach(n => { if (meta.src[n.id]) n.source = meta.src[n.id]; if (meta.note[n.id]) n.note = meta.note[n.id]; });
            meta.evidence.forEach(e => { const l = links.find(x => x.source === e.from && x.target === e.to && !x.evidence); if (l) l.evidence = e.ref; });
        }
