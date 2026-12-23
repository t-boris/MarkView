// Channels, security, revision diffs, breadcrumbs and multi-layer selection (DEC-018 to DEC-022).
import { O, check } from './harness.mjs';
import { anatomyModel } from './anatomy-layers.mjs';

// ---------------------------------------------------------------------------
// 12. DEC-018: Static Import vs Runtime Channel classification, live channel packets & backbone isolation
// ---------------------------------------------------------------------------
const staticVessel = {
    id: 'v:static-test',
    sourceModuleId: 'mod:ui',
    targetModuleId: 'mod:spine',
    confidence: 'confirmed',
    distinctLineCount: 4,
    evidence: [
        { sourceFilePath: 'app/ui/View.swift', targetFilePath: 'app/shared/Types.swift', line: 1, snippet: 'import SharedCore', confidence: 'confirmed' }
    ]
};
const staticInfo = O.classifyChannelInfo(staticVessel, { primaryProtocol: 'inProcess', channelKind: 'staticImport', flowingElements: [{ name: 'import SharedCore', kind: 'import', sourceFilePath: 'app/ui/View.swift', targetFilePath: 'app/shared/Types.swift', line: 1, snippet: 'import SharedCore' }] }, true);
check(staticInfo.isStaticImport === true && staticInfo.isRuntime === false && staticInfo.badgeLabel === 'Static Import',
    'classifyChannelInfo identifies pure compile-time static imports distinctly from runtime calls');
const staticSpotlight = O.buildSelectedChannelPackets(staticVessel, { primaryProtocol: 'inProcess', channelKind: 'staticImport' }, 1.2, true);
check(staticSpotlight.isStaticImport === true && staticSpotlight.packets.length === 0 && staticSpotlight.midpointLabel.includes('Static Import'),
    'Selected static import emits zero runtime packets and displays a compile-time midpoint label');

const httpVessel = anatomyModel.moduleVessels[1]; // bridge -> brain (httpRpc)
const httpCh = Object.assign({}, anatomyModel.anatomy.channels[1], {
    channelKind: 'runtimeProtocol',
    flowingElements: [
        { name: 'POST /charge', kind: 'http', sourceFilePath: 'app/bridge/WebBridge.ts', targetFilePath: 'app/core/Store.swift', line: 28, snippet: 'fetch("/charge")' },
        { name: 'Store.dispatch()', kind: 'call', sourceFilePath: 'app/bridge/WebBridge.ts', targetFilePath: 'app/core/Store.swift', line: 34, snippet: 'Store.dispatch(cmd)' }
    ]
});
const httpSpotlight = O.buildSelectedChannelPackets(httpVessel, httpCh, 0.8, true);
check(httpSpotlight.isStaticImport === false &&
      httpSpotlight.packets.length >= 3 &&
      httpSpotlight.packets.every(p => p.vesselId === httpVessel.id && p.isChannelSpotlight === true) &&
      httpSpotlight.packets.some(p => p.elementName === 'POST /charge'),
    'Selected runtime channel streams labeled live packets carrying concrete elements along that exact channel');

const isoBackbone = O.evaluateNeighborIsolation(anatomyModel, { kind: 'backbone', id: 'backbone:spine' });
check(isoBackbone.isFiltered === true && isoBackbone.spineEmphasis === 1.0 &&
      isoBackbone.moduleEmphasis['mod:spine'] === 1.0 &&
      isoBackbone.moduleEmphasis['mod:brain'] === 0.85,
    'Backbone isolation emphasizes structural spine, anchored Foundation modules, and relying dependents');

const isoVessel = O.evaluateNeighborIsolation(anatomyModel, { kind: 'vessel', id: 'v:brain-db' });
check(isoVessel.isFiltered === true && isoVessel.vesselEmphasis['v:brain-db'] === 1.0 &&
      isoVessel.moduleEmphasis['mod:brain'] === 1.0 && isoVessel.moduleEmphasis['mod:db'] === 1.0 &&
      isoVessel.moduleEmphasis['mod:worker'] === 0.10,
    'Vessel isolation isolates both channel endpoints and dims unrelated modules');

// ---------------------------------------------------------------------------
// 13. DEC-019: Security layer visibility, module controls & search
// ---------------------------------------------------------------------------
const secAnatomyModel = Object.assign({}, anatomyModel, {
    anatomy: Object.assign({}, anatomyModel.anatomy, {
        security: {
            controls: [
                {
                    id: 'sec:csp',
                    category: 'perimeterIsolation',
                    title: 'Content Security Policy (CSP)',
                    threatMitigated: 'XSS & Script Injection',
                    summary: 'Restricts script and origin execution',
                    moduleIds: ['mod:ui'],
                    protectedExchangeIds: ['ex:user'],
                    evidence: [{ filePath: 'app/ui/View.swift', line: 1, snippet: 'Content-Security-Policy' }]
                }
            ],
            boundaryAssessments: [
                {
                    exchangeId: 'ex:user',
                    peerName: 'User & Desktop UI',
                    peerKind: 'user',
                    direction: 'inbound',
                    status: 'protected',
                    controlIds: ['sec:csp'],
                    connectedModuleIds: ['mod:ui'],
                    gapSummary: null
                },
                {
                    exchangeId: 'ex:sqlite',
                    peerName: 'SQLite Database',
                    peerKind: 'database',
                    direction: 'outbound',
                    status: 'exposed',
                    controlIds: [],
                    connectedModuleIds: ['mod:db'],
                    gapSummary: 'No parameterized SQL guard detected'
                }
            ],
            protectedBoundaryCount: 1,
            partialBoundaryCount: 0,
            exposedBoundaryCount: 1,
            guardedModuleIds: ['mod:ui'],
            exposedModuleIds: ['mod:db'],
            summary: '1 security control · 1/2 boundaries protected, 1 exposed.'
        }
    })
});

check(O.ATLAS_LAYERS.some(l => l.id === 'security' && l.label === 'Security') &&
      Boolean(O.SECURITY_STATUS_META.protected && O.SECURITY_STATUS_META.exposed),
    'ATLAS_LAYERS includes Security layer and SECURITY_STATUS_META defines protection states');

const laySec = O.evaluateLayerVisibility(secAnatomyModel, 'security');
check(laySec.isFiltered === true &&
      laySec.moduleEmphasis['mod:ui'] === 1.0 &&
      laySec.moduleEmphasis['mod:db'] === 1.0 &&
      laySec.moduleEmphasis['mod:spine'] <= 0.2 &&
      laySec.exchangeActive['ex:user'] === true &&
      laySec.exchangeActive['ex:sqlite'] === true,
    'Security layer emphasizes guarded modules, exposed modules, and all external boundaries while dimming unrelated internal modules');

const uiSec = O.securityControlsForModule(secAnatomyModel, 'mod:ui');
check(uiSec.controls.length === 1 && uiSec.controls[0].id === 'sec:csp' && uiSec.assessments.length === 1,
    'securityControlsForModule returns controls and boundary assessments owned by a module');

const secSearch = O.searchOrganism(secAnatomyModel, 'csp', 10);
check(secSearch.some(h => h.kind === 'securityControl' && h.id === 'sec:csp'),
    'searchOrganism matches security controls by title and threat');

// ---------------------------------------------------------------------------
// 13. DEC-020: Revision / Branch / PR Diff indexing & visual grammar
// ---------------------------------------------------------------------------
const revDiffSample = {
    baseLabel: 'main',
    targetLabel: 'Live Local',
    modules: [
        { moduleId: 'mod:new', name: 'NewSvc', modulePath: 'svc/new', status: 'added', locDelta: 80, addedFiles: ['svc/new/a.swift'] },
        { moduleId: 'mod:brain', name: 'Brain', modulePath: 'app/brain', status: 'modified', locDelta: 12, modifiedFiles: ['app/brain/core.swift'] },
        { moduleId: 'mod:old', name: 'Legacy', modulePath: 'app/old', status: 'removed', locDelta: -50, removedFiles: ['app/old/dead.swift'] },
        { moduleId: 'mod:ui', name: 'UI', modulePath: 'app/ui', status: 'unchanged', locDelta: 0 }
    ],
    files: [
        {
            fileId: 'file:app/brain/core.swift',
            moduleId: 'mod:brain',
            filePath: 'app/brain/core.swift',
            name: 'core.swift',
            status: 'modified',
            locDelta: 12,
            functions: [
                { functionId: 'fn:run', filePath: 'app/brain/core.swift', name: 'run', qualifiedName: 'Brain.run', status: 'modified', locDelta: 12 },
                { functionId: 'fn:old', filePath: 'app/brain/core.swift', name: 'old', qualifiedName: 'Brain.old', status: 'removed', locDelta: -8 }
            ]
        }
    ],
    channels: [{ vesselId: 'v:new', status: 'added', sourceName: 'NewSvc', targetName: 'Brain' }],
    externalExchanges: [{ exchangeId: 'ex:api', status: 'added', peerName: 'Billing API' }]
};
const diffIdx = O.indexRevisionDiff(revDiffSample);
check(Boolean(O.DIFF_STATUS_META.added && O.DIFF_STATUS_META.modified && O.DIFF_STATUS_META.removed) &&
      diffIdx.addedModules.length === 1 &&
      diffIdx.modifiedModules.length === 1 &&
      diffIdx.removedModules.length === 1 &&
      diffIdx.byModuleId.get('mod:brain').status === 'modified' &&
      diffIdx.byFilePath.get('app/brain/core.swift').status === 'modified' &&
      diffIdx.byFunctionId.get('fn:run').status === 'modified' &&
      diffIdx.functionsByFilePath.get('app/brain/core.swift').length === 2 &&
      diffIdx.byVesselId.get('v:new').status === 'added' &&
      diffIdx.byExchangeId.get('ex:api').status === 'added',
    'indexRevisionDiff indexes added, modified, removed modules, files, functions, channels, and external I/O');

// ---------------------------------------------------------------------------
// 14. DEC-021: Multi-level Breadcrumbs, Shell Outline Interfaces & Channel Security/Interface Links
// ---------------------------------------------------------------------------
const secIdx = O.indexModel(secAnatomyModel);
const crumbsFn = O.buildDrillBreadcrumbs(
    { level: 'module', moduleId: 'mod:ui', fileId: null, functionId: null },
    secAnatomyModel,
    secIdx
);
check(crumbsFn.length === 2 && crumbsFn[0].level === 'system' && crumbsFn[1].level === 'module' && crumbsFn[1].id === 'mod:ui',
    'buildDrillBreadcrumbs constructs clickable System -> Module trail');

const uiPorts = O.collectUnitInterfaces(secAnatomyModel, secIdx, 'module', 'mod:ui', true);
check(uiPorts.some(p => p.portKind === 'externalBoundary' && p.relatedExchangeId === 'ex:user' && p.securityStatus === 'protected') &&
      uiPorts.some(p => p.portKind === 'moduleChannel' && p.relatedVesselId === 'v:ui-bridge'),
    'collectUnitInterfaces returns external boundaries with security posture and module channels for Shell Outline');

const chanAnalysis = O.analyzeChannelSecurityAndInterfaces(
    secAnatomyModel.moduleVessels.find(v => v.id === 'v:ui-bridge'),
    'vessel',
    secAnatomyModel,
    secIdx,
    true
);
check(chanAnalysis.securityStatus === 'protected' &&
      chanAnalysis.controls.some(c => c.id === 'sec:csp') &&
      chanAnalysis.interfaces.some(i => i.kind === 'externalExchange' && i.id === 'ex:user'),
    'analyzeChannelSecurityAndInterfaces surfaces security controls and linked interfaces for a selected channel');

const exposedChan = O.analyzeChannelSecurityAndInterfaces(
    secAnatomyModel.moduleVessels.find(v => v.id === 'v:brain-db'),
    'vessel',
    secAnatomyModel,
    secIdx,
    true
);
check(exposedChan.securityStatus === 'exposed' &&
      exposedChan.interfaces.some(i => i.kind === 'externalExchange' && i.id === 'ex:sqlite'),
    'analyzeChannelSecurityAndInterfaces flags channels touching an exposed external boundary');

// ---------------------------------------------------------------------------
// 15. DEC-022: Distinct 8-Layer Palette & Multi-Select Layer Filtering with Dangling Links
// ---------------------------------------------------------------------------
const darkLayerColors = O.ATLAS_LAYERS.map(l => l.colorDark.toLowerCase());
const lightLayerColors = O.ATLAS_LAYERS.map(l => l.colorLight.toLowerCase());
check(new Set(darkLayerColors).size === O.ATLAS_LAYERS.length &&
      new Set(lightLayerColors).size === O.ATLAS_LAYERS.length,
    'All 9 top-bar architecture layer items (All + 8 layers) use unique distinct colors in both dark and light themes');

const multiTD = O.evaluateLayerVisibility(anatomyModel, ['transport', 'data']);
check(multiTD.isFiltered === true && multiTD.layerFiltered === true &&
      multiTD.moduleActive['mod:bridge'] === true && multiTD.moduleActive['mod:db'] === true &&
      multiTD.moduleActive['mod:ui'] === false && multiTD.moduleActive['mod:brain'] === false &&
      multiTD.moduleActive['mod:worker'] === false && multiTD.moduleActive['mod:spine'] === false &&
      multiTD.vesselActive['v:ui-bridge'] === true && multiTD.vesselDangling['v:ui-bridge'] === true &&
      multiTD.vesselActive['v:brain-db'] === true && multiTD.vesselDangling['v:brain-db'] === true &&
      multiTD.vesselActive['v:brain-worker'] === false &&
      multiTD.exchangeActive['ex:sqlite'] === false && multiTD.exchangeStreamActive['ex:sqlite'] === true &&
      multiTD.spineEmphasis === 0 && multiTD.dermisEmphasis === 0,
    'Multi-select filter [transport, data] hides non-matching layers, keeps dangling links & boundary streams, and hides dermis/spine');

const withoutInterface = O.evaluateLayerVisibility(
    anatomyModel,
    O.FILTERABLE_LAYER_IDS.filter(id => id !== 'interface')
);
check(withoutInterface.isFiltered === true &&
      withoutInterface.moduleActive['mod:ui'] === false &&
      withoutInterface.moduleActive['mod:brain'] === true &&
      withoutInterface.moduleActive['mod:bridge'] === true &&
      withoutInterface.vesselActive['v:ui-bridge'] === true &&
      withoutInterface.vesselDangling['v:ui-bridge'] === true &&
      withoutInterface.exchangeActive['ex:user'] === true,
    'Disabling one layer (Interface) from All hides only Interface modules while keeping other 7 layers and dangling links');

const allEightSet = O.evaluateLayerVisibility(anatomyModel, new Set(O.FILTERABLE_LAYER_IDS));
check(allEightSet.isFiltered === false && allEightSet.activeLayer === 'all' &&
      allEightSet.moduleActive['mod:ui'] === true && allEightSet.dermisEmphasis === 1.0,
    'Enabling all 8 filterable layers normalizes cleanly back to full unfiltered All mode');
