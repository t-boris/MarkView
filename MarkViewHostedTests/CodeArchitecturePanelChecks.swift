import AppKit
import Foundation
import MarkViewCore
import WebKit
import XCTest
@testable import MarkView

/// The details panel: dependencies, status and coverage, sequences, sources and staleness.
extension CodeArchitecturePage {
    func checkDependencyAndToolbar() {
        var text = js("""
        document.querySelector('[data-arch-view="code"]').click();
        const cy = document.getElementById('arch-graph')._cyreg.cy;
        cy.getElementById('code:layer:presentation').emit('tap');
        const edge=cy.edges().filter(e => e.data('evidence').includes('web/app.js:2')).first();
        if (Number(edge.style('opacity')) !== 1) return 'selected dependency is hidden';
        edge.emit('tap');
        return document.getElementById('arch-details').innerText;
        """)
        check(text.contains("source-backed dependency") && text.contains("web/app.js:2"), "component dependency explains its source evidence", text)
        text = js("""
        document.querySelector('[data-arch-view="code"]').click();
        document.getElementById('arch-code-trace').click();
        return String(!document.getElementById('arch-details').hidden && document.activeElement.classList.contains('arch-code-question'));
        """)
        check(text == "true", "Sequence toolbar action opens the composer even when details are hidden", text)
        checkRefresh()
    }

    private func checkRefresh() {
        var text = js("""
        document.getElementById('arch-analyze').click();
        return document.getElementById('arch-analyze').textContent;
        """)
        check(text == "Refresh" && bridge.messages.contains { ($0["payload"] as? [String: Any])?["action"] as? String == "refreshCode" }, "Refresh runs the automatic code pipeline now", text)
        text = js("""
        const folder = JSON.parse(JSON.stringify(window.testPayload)); folder.automaticAnalysis = false;
        window.showArchitecture(folder);
        const folderTitle = document.getElementById('arch-analyze').title;
        window.showArchitecture(window.testPayload);
        return folderTitle + '|' + document.getElementById('arch-analyze').title;
        """)
        check(text.hasPrefix("Analyze the code of this folder again now") && !text.split(separator: "|")[0].contains("automatic")
              && text.hasSuffix("|Analyze the code again now: components and layers (your traced sequences are kept)"),
              "a folder X-Ray's Refresh does not promise the automatic pipeline", text)
    }

    // Automatic Code Architecture, step 5: the status line, "What was understood", the legend and the scenario markers.
    func checkStatusAndCoverage() {
        var text = js("""
        document.querySelector('[data-arch-view="code"]').click();
        document.getElementById('arch-graph')._cyreg.cy.emit('tap');
        const states = [{kind:'analyzing', step:'Mapping capabilities'}, {kind:'done', date:new Date(Date.now() - 5 * 60 * 1000).toISOString()},
            {kind:'off'}, {kind:'unavailable', reason:'Claude Code is signed out'}, {kind:'tooLarge', files:6100}, {kind:'scanning'}];
        return states.map(state => {
            window.testPayload.automaticState = state;
            window.showArchitecture(window.testPayload);
            const line = document.querySelector('.arch-code-status');
            return line ? line.textContent : 'none';
        }).join('|');
        """)
        check(text == "Analyzing code in the background… Mapping capabilities|Analyzed 5 minutes ago|Automatic analysis is off|AI analysis unavailable: Claude Code is signed out|Source index available. Automatic AI analysis was skipped for this 6100-file project.|Analyzing code in the background…",
              "the Code panel's status line covers every automatic state in one line", text)
        text = js("""
        window.testPayload.automaticState = {kind:'done', date:new Date().toISOString()};
        window.testPayload.snapshot.codeCoverage = {version:1, hasModel:true, unassignedFiles:2, computedAt:new Date().toISOString(),
            languages:[{language:'python', level:'full', full:3, partial:0, notAnalyzed:0}, {language:'javascript', level:'partial', full:0, partial:1, notAnalyzed:2}, {language:'toml', level:'notAnalyzed', full:0, partial:0, notAnalyzed:4}],
            skipped:[], reasons:['2 javascript files: larger than the 512 KB parse limit', '4 toml files: configuration, build or plain-text formats without a dependency graph']};
        window.showArchitecture(window.testPayload);
        const details = document.querySelector('.arch-coverage');
        const rows = [...details.querySelectorAll('tbody tr')].map(r => [...r.cells].map(c => c.textContent).join(','));
        return String(details.open) + '|' + details.querySelector('summary').textContent + '|' + rows.join(';') + '|' + details.querySelectorAll('.arch-coverage-reasons li').length + '|' + (details.querySelector('.arch-row').textContent === 'Files outside the components2');
        """)
        check(text == "true|What was understood|python,full,3,0,0;javascript,partial,0,1,2;toml,not analyzed,0,0,4|2|true", "What was understood lists every language with its level, counts, reasons and unassigned files", text)
        checkCollapsedCoverageAndLegend()
    }

    private func checkCollapsedCoverageAndLegend() {
        var text = js("""
        window.testPayload.snapshot.codeCoverage.languages = [{language:'python', level:'full', full:3, partial:0, notAnalyzed:0}];
        window.testPayload.snapshot.codeCoverage.reasons = []; window.testPayload.snapshot.codeCoverage.unassignedFiles = 0;
        window.showArchitecture(window.testPayload);
        return String(document.querySelector('.arch-coverage').open);
        """)
        check(text == "false", "the coverage section starts collapsed when every language was fully understood", text)
        text = js("""
        const panel = document.querySelector('.arch-fact-legend');
        const cy = document.getElementById('arch-graph')._cyreg.cy;
        cy.getElementById('code:layer:presentation').emit('tap');
        const inferred = cy.edges('.inference').filter(e => e.data('evidence').length).length;
        const facts = cy.edges().not('.inference').filter(e => e.data('evidence').length).length;
        const dashed = cy.edges('.inference').every(e => e.style('line-style') === 'dashed');
        cy.emit('tap');
        return [panel ? panel.innerText.replace(/\\s+/g, ' ') : 'none', document.getElementById('arch-legend').innerText.replace(/\\s+/g, ' '), inferred > 0, facts === 0, dashed, cy.nodes('.draft').length === 0].join('|');
        """)
        check(text.contains("Fact") && text.contains("Inference") && text.contains("Draft") && text.contains("Solid arrow = fact (scanner) · dashed = inference (AI, cited)") && text.hasSuffix("|true|true|true|true"),
              "the panel and legend bar tell facts from inferences, and cited dependencies are drawn dashed", text)
    }

    func checkSequencesAndDraft() {
        var text = js("""
        window.testPayload.codeSequenceInfo = [{title:'Place an order', scope:'code:', stale:false, createdAt:new Date().toISOString()},
            {title:'Cancel an order', scope:'code:', stale:true, createdAt:new Date().toISOString()}];
        window.showArchitecture(window.testPayload);
        const rows = [...document.querySelectorAll('.arch-sequence')].map(r => r.querySelector('button').textContent + ':' + [...r.querySelectorAll('.arch-badges span')].map(s => s.textContent).join(','));
        rows[0] && document.querySelectorAll('.arch-sequence button')[0].click();
        await new Promise(r => setTimeout(r, 200));
        const opened = !document.getElementById('arch-code-sequence').hidden && document.getElementById('arch-code-sequence-title').textContent;
        document.getElementById('arch-code-sequence-close').click();
        return rows.join(';') + '|' + opened;
        """)
        check(text == "Place an order:;Cancel an order:stale|Place an order", "the traced questions mark stale sequences and open the sequence panel", text)
        checkEntryScenarios()
        text = js("""
        const cy = document.getElementById('arch-graph')._cyreg.cy;
        const draftPayload = JSON.parse(JSON.stringify(window.testPayload));
        delete draftPayload.snapshot.codeModel; delete draftPayload.automaticState; delete draftPayload.codeSequenceInfo; delete draftPayload.snapshot.codeCoverage;
        draftPayload.snapshot.views.find(v => v.id === 'code').edges = [];
        window.showArchitecture(draftPayload);
        await new Promise(r => setTimeout(r, 400));
        const drafted = cy.nodes('.draft').length > 0 && cy.nodes('.draft').every(n => n.style('border-style') === 'dotted');
        const text = document.getElementById('arch-details').innerText;
        const plain = [text.toLowerCase().includes('trace a question'), !text.includes('What was understood'), !document.querySelector('.arch-code-status')].join(',');
        window.showArchitecture(window.testPayload);
        await new Promise(r => setTimeout(r, 400));
        return String(drafted) + '|' + String(cy.nodes('.draft').length === 0) + '|' + plain + '|' + text.slice(0, 400);
        """)
        check(text.hasPrefix("true|true|true,true,true|"), "without a code model the layers are drawn as a dotted draft and a payload without the new fields still renders", text)
        text = js("""
        delete window.testPayload.automaticState; delete window.testPayload.codeSequenceInfo;
        window.showArchitecture(window.testPayload);
        const rows = [...document.querySelectorAll('.arch-sequence')].map(r => [...r.querySelectorAll('.arch-badges span')].map(s => s.textContent).join(','));
        return document.querySelector('.arch-code-status').textContent.replace(/\\d+/, 'N') + '|' + rows.join(';');
        """)
        check(text.hasPrefix("Analyzed ") && text.hasSuffix("|;"), "an older payload falls back to the model's date and the snapshot's own sequences", text)
    }

    private func checkEntryScenarios() {
        let text = js("""
        window.testPayload.entryScenarios = [{kind:'ui', title:'Button “Place”', path:'web/app.js', line:2, omitted:0,
            steps:[{from:'User', to:'OrderService', call:'place', path:'service.py', line:9}],
            touches:[{resource:'database', sign:'INSERT INTO orders', path:'repository.py', line:8}]}];
        window.showArchitecture(window.testPayload);
        const group = document.querySelector('.arch-scenario-group'); group.open = true;
        const badges = [...group.querySelectorAll('.arch-badges span')].map(s => s.textContent).join(',');
        group.querySelector('button.arch-action').click();
        for (let i = 0; i < 200; i++) {
            if (document.querySelector('#arch-code-sequence-svg svg')) break;
            await new Promise(r => setTimeout(r, 50));
        }
        const drawn = String(!!document.querySelector('#arch-code-sequence-svg svg'));
        const sources = document.getElementById('arch-code-sequence-sources').innerText.includes('service.py:9');
        document.getElementById('arch-code-sequence-close').click();
        delete window.testPayload.entryScenarios; window.showArchitecture(window.testPayload);
        return group.querySelector('summary').textContent + '|' + badges + '|' + drawn + '|' + sources;
        """)
        check(text == "User actions (1)|1 step,database|true|true", "an entry point is listed under its kind and draws its cited path", text)
    }

    func checkDrillDownToSource() {
        var text = js("""
        window.architectureFocus('code:f:service.py');
        await new Promise(r => setTimeout(r, 200));
        return document.getElementById('arch-details').innerText;
        """)
        check(text.contains("service.py") && text.contains("Hide file outline"), "the expanded file exposes its outline control", text)
        text = js("""
        const buttons = [...document.getElementById('arch-details').querySelectorAll('button')];
        buttons.find(b => b.textContent === 'Hide file outline').click();
        await new Promise(r => setTimeout(r, 300));
        window.architectureFocus('code:s:symbol:method');
        await new Promise(r => setTimeout(r, 100));
        return document.getElementById('arch-details').innerText;
        """)
        check(text.contains("place_order"), "drill-down reaches a symbol", text)
        text = js("""
        const buttons = [...document.getElementById('arch-details').querySelectorAll('button')];
        const open = buttons.find(b => b.classList.contains('arch-path') && b.textContent === 'service.py:5');
        if (open) open.click();
        return buttons.map(b => b.textContent).join('|');
        """)
        check(bridge.messages.contains { let p = $0["payload"] as? [String: Any]; return p?["action"] as? String == "openFile" && p?["path"] as? String == "service.py" && p?["line"] as? Int == 5 }, "symbol opens the source at its line", text)
    }

    func checkScenarioSequence() {
        var text = js("""
        document.querySelector('[data-arch-view="code"]').click();
        await new Promise(r => setTimeout(r, 200));
        const input = document.querySelector('.arch-code-question');
        input.value = 'How is an order saved?'; input.dispatchEvent(new Event('input'));
        [...document.querySelectorAll('.arch-code-traces button')].find(b => b.textContent === 'Draw sequence').click();
        return input.value;
        """)
        check(bridge.messages.contains { let p = $0["payload"] as? [String: Any]; return p?["action"] as? String == "traceCode" && p?["scope"] as? String == "code:" && p?["question"] as? String == "How is an order saved?" }, "scenario action contains the exact question and scope", text)
        text = js("""
        [...document.querySelectorAll('.arch-code-traces button')].find(b => b.textContent.includes('Place an order')).click();
        for (let i = 0; i < 200; i++) {
            if (document.querySelector('#arch-code-sequence-svg svg')) break;
            await new Promise(r => setTimeout(r, 50));
        }
        return String(!!document.querySelector('#arch-code-sequence-svg svg')) + '|' + document.getElementById('arch-code-sequence').innerText;
        """)
        check(text.hasPrefix("true|") && text.contains("OrderService") && text.contains("1. place order"), "sequence renders with the bundled Mermaid library", text)
        text = js("""
        document.querySelector('#arch-code-sequence-sources button').click();
        document.getElementById('arch-code-sequence-close').click();
        return String(document.getElementById('arch-code-sequence').hidden);
        """)
        check(text == "true" && bridge.messages.contains { let p = $0["payload"] as? [String: Any]; return p?["action"] as? String == "openFile" && p?["path"] as? String == "api.py" && p?["line"] as? Int == 16 }, "sequence evidence opens the source and Back returns to layers", text)
    }

    func checkStaleAndEmptyStates() {
        var text = js("""
        window.testPayload.snapshot.views.find(v => v.id === 'modules').nodes.find(n => n.id === 'm:').signature = 'changed';
        window.showArchitecture(window.testPayload);
        return document.getElementById('arch-details').innerText;
        """)
        check(text.contains("Source changed") && text.contains("stale"), "changed source marks both architecture and sequences stale", text)
        text = js("""
        document.querySelector('[data-arch-view="docs"]').click();
        await new Promise(r => setTimeout(r, 100));
        return String(document.getElementById('arch-code-sequence').hidden) + '|' + document.getElementById('arch-analyze').textContent;
        """)
        check(text == "true|Analyze", "switching views restores existing analysis action and hides sequence", text)
        text = js("""
        window.showArchitecture({root:'/docs-only', snapshot:{views:[{id:'modules',nodes:[{id:'m:',kind:'root',name:'Docs'}],edges:[]},{id:'code',nodes:[{id:'code:',kind:'root',name:'Code'}],edges:[]}],components:[],assignments:{},coverage:{},metrics:{},scannedAt:'2026-10-31T00:00:00Z'}, busy:false,filters:[],prSources:[]});
        document.querySelector('[data-arch-view="code"]').click();
        await new Promise(r => setTimeout(r, 200));
        return document.getElementById('arch-empty').textContent + '|' + String(document.getElementById('arch-code-sequence').hidden);
        """)
        check(text.contains("No source code was found") && text.hasSuffix("|true"), "documents-only folders show an honest empty state", text)
        checkHiddenSourceStates()
    }

    private func checkHiddenSourceStates() {
        var text = js("""
        window.testPayload.root='/tests-only';
        const view=window.testPayload.snapshot.views.find(v=>v.id==='code');
        view.nodes=[{id:'code:',kind:'root',name:'Tests'},{id:'code:layer:tests',parent:'code:',kind:'layer',name:'Tests',role:'tests'},
            {id:'code:f:test.py',parent:'code:layer:tests',kind:'file',name:'test.py',path:'test.py',language:'python',tags:['tests']}];
        window.showArchitecture(window.testPayload);
        document.querySelector('[data-arch-view="code"]').click();
        await new Promise(r=>setTimeout(r,400));
        return document.getElementById('arch-hide').value+'|'+String(document.getElementById('arch-graph')._cyreg.cy.getElementById('code:layer:tests').length);
        """)
        check(text == "|1", "a tests-only folder starts with its code visible", text)
        text=js("""
        const picker=document.getElementById('arch-hide');picker.value='tests';picker.dispatchEvent(new Event('change'));
        return document.getElementById('arch-empty').textContent;
        """)
        check(text.contains("All source code is hidden"), "an explicit filter hiding every source file explains how to restore the map", text)
    }

}
