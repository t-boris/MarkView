// The anatomy model: layers, vital flow, stimulation, names and interiors (DEC-013 to DEC-017).
import { O, check } from './harness.mjs';

// ---------------------------------------------------------------------------
// 7. Anatomical Atlas Layer filtering including external exchanges (DEC-013)
// ---------------------------------------------------------------------------
export const anatomyModel = {
    snapshotId: 'live:anatomy-test',
    sourceKind: 'liveWorkspace',
    modules: [
        { id: 'mod:ui', modulePath: 'app/ui', name: 'UI', primaryLanguage: 'swift', loc: 900, fileCount: 4, entryPoints: [] },
        { id: 'mod:brain', modulePath: 'app/core', name: 'Orchestrator', primaryLanguage: 'swift', loc: 1400, fileCount: 6, entryPoints: [] },
        { id: 'mod:bridge', modulePath: 'app/bridge', name: 'Bridge', primaryLanguage: 'typescript', loc: 700, fileCount: 3, entryPoints: [] },
        { id: 'mod:db', modulePath: 'app/storage', name: 'Database', primaryLanguage: 'swift', loc: 800, fileCount: 3, entryPoints: [] },
        { id: 'mod:spine', modulePath: 'app/shared', name: 'SharedCore', primaryLanguage: 'swift', loc: 600, fileCount: 2, entryPoints: [] },
        { id: 'mod:worker', modulePath: 'app/worker', name: 'Worker', primaryLanguage: 'go', loc: 750, fileCount: 3, entryPoints: [] }
    ],
    files: [],
    functions: [],
    fileDependencies: [],
    moduleVessels: [
        { id: 'v:ui-bridge', sourceModuleId: 'mod:ui', targetModuleId: 'mod:bridge', confidence: 'confirmed', distinctLineCount: 3, evidence: [{ sourceFilePath: 'app/ui/View.swift', targetFilePath: 'app/bridge/WebBridge.ts', line: 14, snippet: 'postMessage', confidence: 'confirmed' }] },
        { id: 'v:bridge-brain', sourceModuleId: 'mod:bridge', targetModuleId: 'mod:brain', confidence: 'confirmed', distinctLineCount: 4, evidence: [{ sourceFilePath: 'app/bridge/WebBridge.ts', targetFilePath: 'app/core/Store.swift', line: 28, snippet: 'dispatch', confidence: 'confirmed' }] },
        { id: 'v:brain-bridge-cycle', sourceModuleId: 'mod:brain', targetModuleId: 'mod:bridge', confidence: 'confirmed', distinctLineCount: 2, evidence: [] },
        { id: 'v:brain-db', sourceModuleId: 'mod:brain', targetModuleId: 'mod:db', confidence: 'confirmed', distinctLineCount: 5, evidence: [{ sourceFilePath: 'app/core/Store.swift', targetFilePath: 'app/storage/DB.swift', line: 88, snippet: 'db.query', confidence: 'confirmed' }] },
        { id: 'v:brain-worker', sourceModuleId: 'mod:brain', targetModuleId: 'mod:worker', confidence: 'confirmed', distinctLineCount: 2, evidence: [] },
        { id: 'v:brain-spine', sourceModuleId: 'mod:brain', targetModuleId: 'mod:spine', confidence: 'confirmed', distinctLineCount: 6, evidence: [] }
    ],
    anatomy: {
        profile: {
            archetype: 'nativeDesktop',
            archetypeLabel: 'Native Desktop Application',
            summary: 'Desktop workbench with SwiftUI/WebView bridge, SQLite persistence, and CLI subprocess workers.',
            complexityScore: 74,
            complexityBand: 'Deep Multi-System',
            systemBreakdown: [],
            protocolBreakdown: [],
            excludedFilesCount: 18,
            excludedSummary: 'Excluded 18 test & doc files'
        },
        organs: {
            'mod:ui': { moduleId: 'mod:ui', system: 'sensory', organRole: 'UI Cortex', anatomicalZone: 'cranial', dominantProtocols: ['bridge'], cellMembraneStyle: 'dermal', complexityWeight: 0.6, pulseRateHz: 0.9 },
            'mod:brain': { moduleId: 'mod:brain', system: 'nervous', organRole: 'App Orchestrator', anatomicalZone: 'cranial', dominantProtocols: ['inProcess', 'storage'], cellMembraneStyle: 'neural', complexityWeight: 0.9, pulseRateHz: 1.0 },
            'mod:bridge': { moduleId: 'mod:bridge', system: 'circulatory', organRole: 'JS-Swift Bridge', anatomicalZone: 'thoracic', dominantProtocols: ['bridge', 'httpRpc'], cellMembraneStyle: 'vascular', complexityWeight: 0.7, pulseRateHz: 1.25 },
            'mod:db': { moduleId: 'mod:db', system: 'digestive', organRole: 'SQLite Store', anatomicalZone: 'visceral', dominantProtocols: ['storage'], cellMembraneStyle: 'visceral', complexityWeight: 0.65, pulseRateHz: 0.7 },
            'mod:spine': { moduleId: 'mod:spine', system: 'skeletal', organRole: 'Shared Models', anatomicalZone: 'dorsal', dominantProtocols: ['inProcess'], cellMembraneStyle: 'cartilage', complexityWeight: 0.5, pulseRateHz: 0.5 },
            'mod:worker': { moduleId: 'mod:worker', system: 'muscular', organRole: 'CLI Runner', anatomicalZone: 'flank', dominantProtocols: ['ipcQueue'], cellMembraneStyle: 'striated', complexityWeight: 0.55, pulseRateHz: 1.1 }
        },
        channels: [
            { vesselId: 'v:ui-bridge', sourceModuleId: 'mod:ui', targetModuleId: 'mod:bridge', primaryProtocol: 'bridge', detectedProtocols: ['bridge'], physiologicalSystem: 'circulatory', payloadLabel: 'JSON bridge envelope', signalCount: 3, isBidirectional: true },
            { vesselId: 'v:bridge-brain', sourceModuleId: 'mod:bridge', targetModuleId: 'mod:brain', primaryProtocol: 'httpRpc', detectedProtocols: ['httpRpc'], physiologicalSystem: 'circulatory', payloadLabel: 'REST command', signalCount: 4, isBidirectional: false },
            { vesselId: 'v:brain-bridge-cycle', sourceModuleId: 'mod:brain', targetModuleId: 'mod:bridge', primaryProtocol: 'inProcess', detectedProtocols: ['inProcess'], physiologicalSystem: 'nervous', payloadLabel: 'State push', signalCount: 2, isBidirectional: false },
            { vesselId: 'v:brain-db', sourceModuleId: 'mod:brain', targetModuleId: 'mod:db', primaryProtocol: 'storage', detectedProtocols: ['storage'], physiologicalSystem: 'digestive', payloadLabel: 'SQLite query', signalCount: 5, isBidirectional: false },
            { vesselId: 'v:brain-worker', sourceModuleId: 'mod:brain', targetModuleId: 'mod:worker', primaryProtocol: 'ipcQueue', detectedProtocols: ['ipcQueue'], physiologicalSystem: 'muscular', payloadLabel: 'PTY / CLI job', signalCount: 2, isBidirectional: false },
            { vesselId: 'v:brain-spine', sourceModuleId: 'mod:brain', targetModuleId: 'mod:spine', primaryProtocol: 'inProcess', detectedProtocols: ['inProcess'], physiologicalSystem: 'skeletal', payloadLabel: 'Core types', signalCount: 6, isBidirectional: false }
        ],
        externalExchanges: [
            {
                id: 'ex:user', direction: 'inbound', peerName: 'User & Desktop UI', peerKind: 'user',
                transport: 'bridge', dataFormat: 'SwiftUI / DOM Events', summary: 'User gestures and editor commands',
                connectedModuleIds: ['mod:ui'], evidence: [{ filePath: 'app/ui/View.swift', line: 5, snippet: 'onClick' }],
                position: { x: 0, y: 26, z: 8 }
            },
            {
                id: 'ex:sqlite', direction: 'outbound', peerName: 'SQLite Database', peerKind: 'database',
                transport: 'storage', dataFormat: 'SQL Rows & Wal', summary: 'Persistent local storage',
                connectedModuleIds: ['mod:db'], evidence: [{ filePath: 'app/storage/DB.swift', line: 22, snippet: 'sqlite3_step' }],
                position: { x: -18, y: -16, z: 4 }
            },
            {
                id: 'ex:cli', direction: 'outbound', peerName: 'OS Subprocess', peerKind: 'subprocess',
                transport: 'ipcQueue', dataFormat: 'PTY / CLI Stream', summary: 'Spawns external git & compiler tools',
                connectedModuleIds: ['mod:worker'], evidence: [{ filePath: 'app/worker/Run.go', line: 41, snippet: 'exec.Command' }],
                position: { x: 20, y: -6, z: 4 }
            }
        ],
        vitalFlows: [
            {
                id: 'flow:save',
                title: 'User Command → SQLite Persistence',
                entryPointName: 'UserClick',
                entryModuleId: 'mod:ui',
                entryFilePath: 'app/ui/View.swift',
                entryLine: 14,
                protocols: ['bridge', 'httpRpc', 'storage'],
                involvedModuleIds: ['mod:ui', 'mod:bridge', 'mod:brain', 'mod:db'],
                inboundExchangeId: 'ex:user',
                outboundExchangeIds: ['ex:sqlite'],
                cycleDurationSec: 5.0,
                steps: [
                    { index: 0, fromModuleId: 'mod:ui', toModuleId: 'mod:bridge', vesselId: 'v:ui-bridge', transport: 'bridge', actionLabel: 'UI → Bridge JSON', sourcePath: 'app/ui/View.swift', line: 14, startPhase: 0.18, endPhase: 0.42 },
                    { index: 1, fromModuleId: 'mod:bridge', toModuleId: 'mod:brain', vesselId: 'v:bridge-brain', transport: 'httpRpc', actionLabel: 'Bridge → Orchestrator', sourcePath: 'app/bridge/WebBridge.ts', line: 28, startPhase: 0.42, endPhase: 0.64 },
                    { index: 2, fromModuleId: 'mod:brain', toModuleId: 'mod:db', vesselId: 'v:brain-db', transport: 'storage', actionLabel: 'Orchestrator → SQLite', sourcePath: 'app/core/Store.swift', line: 88, startPhase: 0.64, endPhase: 0.82 }
                ]
            }
        ],
        spineAxis: [{ x: 0, y: 15, z: -4 }, { x: 0, y: 0, z: -6 }, { x: 0, y: -15, z: -3 }],
        bodyBounds: { center: { x: 0, y: 0, z: 0 }, radii: { x: 14, y: 18, z: 10 } }
    }
};

const layAll = O.evaluateLayerVisibility(anatomyModel, 'all');
check(!layAll.isFiltered && layAll.moduleEmphasis['mod:db'] === 1.0 && layAll.exchangeEmphasis['ex:sqlite'] === 1.0,
    'Atlas layer "all" shows every organ, vessel, and external exchange at full emphasis');

const layNervous = O.evaluateLayerVisibility(anatomyModel, 'nervous');
check(layNervous.moduleActive['mod:brain'] === true && layNervous.moduleEmphasis['mod:brain'] === 1.0 &&
      layNervous.moduleActive['mod:ui'] === false && layNervous.moduleActive['mod:db'] === false &&
      layNervous.vesselActive['v:bridge-brain'] === true && layNervous.vesselDangling['v:bridge-brain'] === true &&
      layNervous.vesselActive['v:brain-db'] === true && layNervous.vesselDangling['v:brain-db'] === true &&
      layNervous.vesselActive['v:ui-bridge'] === false &&
      layNervous.exchangeActive['ex:user'] === false && layNervous.exchangeActive['ex:sqlite'] === false,
    'Atlas layer "nervous" (Core Logic) isolates only core modules while keeping dangling connections radiating outward');

const layCirc = O.evaluateLayerVisibility(anatomyModel, 'circulatory');
check(layCirc.moduleActive['mod:bridge'] === true && layCirc.moduleEmphasis['mod:bridge'] === 1.0 &&
      layCirc.moduleActive['mod:ui'] === false && layCirc.moduleActive['mod:brain'] === false &&
      layCirc.vesselActive['v:ui-bridge'] === true && layCirc.vesselDangling['v:ui-bridge'] === true &&
      layCirc.vesselActive['v:bridge-brain'] === true && layCirc.vesselDangling['v:bridge-brain'] === true &&
      layCirc.vesselActive['v:brain-worker'] === false &&
      layCirc.exchangeActive['ex:user'] === false && layCirc.exchangeActive['ex:cli'] === false,
    'Atlas layer "circulatory" (Transport) hides non-transport modules and keeps dangling transport vessels');

const layLymph = O.evaluateLayerVisibility(anatomyModel, 'lymphatic');
check(layLymph.moduleActive['mod:worker'] === true && layLymph.moduleActive['mod:brain'] === false &&
      layLymph.vesselActive['v:brain-worker'] === true && layLymph.vesselDangling['v:brain-worker'] === true &&
      layLymph.exchangeActive['ex:cli'] === false && layLymph.exchangeStreamActive['ex:cli'] === true &&
      layLymph.exchangeStreamActive['ex:sqlite'] === false,
    'Atlas layer "lymphatic" (Runtime) shows only runtime modules with dangling vessels & boundary streams');

const layNutrient = O.evaluateLayerVisibility(anatomyModel, 'nutrient');
check(layNutrient.moduleActive['mod:db'] === true && layNutrient.moduleActive['mod:worker'] === false &&
      layNutrient.vesselActive['v:brain-db'] === true && layNutrient.vesselDangling['v:brain-db'] === true &&
      layNutrient.exchangeActive['ex:sqlite'] === false && layNutrient.exchangeStreamActive['ex:sqlite'] === true &&
      layNutrient.exchangeStreamActive['ex:cli'] === false,
    'Atlas layer "nutrient" (Data) shows only storage modules with dangling vessels & database boundary stream');

const laySkeletal = O.evaluateLayerVisibility(anatomyModel, 'skeletal');
check(laySkeletal.moduleActive['mod:spine'] === true && laySkeletal.spineEmphasis === 1.0 &&
      laySkeletal.vesselActive['v:brain-spine'] === true && laySkeletal.vesselDangling['v:brain-spine'] === true &&
      laySkeletal.moduleActive['mod:db'] === false,
    'Atlas layer "skeletal" (Foundation) shows foundation modules, dorsal spine, and dangling dependent links');

// ---------------------------------------------------------------------------
// 8. Living Vital Flow continuous evaluation & Inbound/Outbound boundary packets (DEC-014)
// ---------------------------------------------------------------------------
// At t = 0.45s of 5.0s cycle => phase = 0.09 (inside inbound boundary window 0.0..0.18!)
const vfInbound = O.evaluateVitalFlow(anatomyModel.anatomy, 'flow:save', null, 0.45, anatomyModel);
check(vfInbound.mode === 'singleFlow' &&
      vfInbound.activePackets.some(p => p.isBoundary === true && p.boundaryDirection === 'inbound' && p.exchangeId === 'ex:user' && p.dataFormat === 'SwiftUI / DOM Events'),
    'Vital flow emits inbound boundary packet with dataFormat during phase 0.0..0.18');

// At t = 2.6s of 5.0s cycle => phase = 0.52 (inside internal step 1: bridge -> brain via httpRpc!)
const vfInternal = O.evaluateVitalFlow(anatomyModel.anatomy, 'flow:save', null, 2.6, anatomyModel);
check(vfInternal.activePackets.some(p => !p.isBoundary && p.transport === 'httpRpc' && p.shape === 'corpuscle' && p.vesselId === 'v:bridge-brain') &&
      vfInternal.activeOrganExcitation['mod:bridge'] >= 0 && vfInternal.activeStep && vfInternal.activeStep.transport === 'httpRpc',
    'Vital flow emits protocol-styled internal packets and active step readout mid-cycle');

// At t = 4.5s of 5.0s cycle => phase = 0.90 (inside outbound boundary window 0.82..1.0!)
const vfOutbound = O.evaluateVitalFlow(anatomyModel.anatomy, 'flow:save', null, 4.5, anatomyModel);
check(vfOutbound.activePackets.some(p => p.isBoundary === true && p.boundaryDirection === 'outbound' && p.exchangeId === 'ex:sqlite' && p.dataFormat === 'SQL Rows & Wal'),
    'Vital flow emits outbound boundary packet with dataFormat leaving to external sink during phase 0.82..1.0');

// Baseline 'all' mode runs living physiology across flows and ambient external boundaries
const vfBaseline = O.evaluateVitalFlow(anatomyModel.anatomy, 'all', null, 2.5, anatomyModel);
check(vfBaseline.mode === 'baseline' && vfBaseline.activePackets.length >= 2,
    'Baseline physiology mode animates continuous internal and external boundary packets');

// ---------------------------------------------------------------------------
// 9. Interactive organ & external boundary stimulation without cycles (DEC-014)
// ---------------------------------------------------------------------------
// Stimulate mod:ui — graph has cycle bridge <-> brain; BFS must terminate cleanly and reach db/worker!
const stimOrgan = O.evaluateVitalFlow(anatomyModel.anatomy, 'all', 'mod:ui', 0.4, anatomyModel);
check(stimOrgan.mode === 'stimulated' &&
      stimOrgan.cascadedModuleIds[0] === 'mod:ui' &&
      stimOrgan.cascadedModuleIds.includes('mod:bridge') &&
      stimOrgan.cascadedModuleIds.includes('mod:brain') &&
      stimOrgan.cascadedModuleIds.includes('mod:db') &&
      new Set(stimOrgan.cascadedModuleIds).size === stimOrgan.cascadedModuleIds.length,
    'Interactive organ stimulation cascades downstream across protocol channels without duplicate cycle loops');

// Stimulate external exchange 'ex:user' — emits inbound boundary packet at start of cycle!
const stimBoundary = O.evaluateVitalFlow(anatomyModel.anatomy, 'all', 'ex:user', 0.15, anatomyModel);
check(stimBoundary.mode === 'stimulated' &&
      stimBoundary.activePackets.some(p => p.isBoundary === true && p.boundaryDirection === 'inbound' && p.exchangeId === 'ex:user') &&
      stimBoundary.cascadedModuleIds.includes('mod:ui') &&
      stimBoundary.cascadedModuleIds.includes('mod:brain'),
    'Stimulating an external exchange pulses across the outer dermis membrane and cascades into internal organs');

// ---------------------------------------------------------------------------
// 10. DEC-016: Engineering layer names, neighbor isolation, search & module metrics
// ---------------------------------------------------------------------------
const forbiddenBioTerms = /\b(circulatory|lymphatic|nutrient|skeleton|skeletal|digestive|muscular|sensory|nervous)\b/i;
const layerLabels = O.ATLAS_LAYERS.map(l => l.label);
const systemLabels = Object.values(O.SYSTEM_PALETTE).map(s => s.label);
check(layerLabels.every(lbl => !forbiddenBioTerms.test(lbl)) &&
      systemLabels.every(lbl => !forbiddenBioTerms.test(lbl)) &&
      layerLabels.includes('Interface') && layerLabels.includes('Core Logic') &&
      layerLabels.includes('Transport') && layerLabels.includes('Data') &&
      layerLabels.includes('Runtime') && layerLabels.includes('Foundation') &&
      layerLabels.includes('Types') && layerLabels.includes('Security') &&
      layerLabels.includes('Adapters & I/O'),
    'Layer and system display labels use clean engineering names with zero biological jargon');

const layTransport = O.evaluateLayerVisibility(anatomyModel, 'transport');
const layData = O.evaluateLayerVisibility(anatomyModel, 'data');
const layRuntime = O.evaluateLayerVisibility(anatomyModel, 'runtime');
const layFoundation = O.evaluateLayerVisibility(anatomyModel, 'foundation');
const layExternal = O.evaluateLayerVisibility(anatomyModel, 'external');
check(layTransport.moduleActive['mod:bridge'] === true && layTransport.moduleActive['mod:ui'] === false &&
      layData.moduleActive['mod:db'] === true && layData.exchangeStreamActive['ex:sqlite'] === true &&
      layRuntime.moduleActive['mod:worker'] === true && layRuntime.exchangeStreamActive['ex:cli'] === true &&
      layFoundation.moduleActive['mod:spine'] === true &&
      layExternal.exchangeActive['ex:user'] === true && layExternal.exchangeActive['ex:sqlite'] === true &&
      layExternal.moduleActive['mod:ui'] === false,
    'Engineering layer IDs (transport, data, runtime, foundation, external) strictly filter matching elements and keep dangling streams');

const isoBrain = O.evaluateNeighborIsolation(anatomyModel, { kind: 'module', id: 'mod:db' });
check(isoBrain.isFiltered === true &&
      isoBrain.moduleEmphasis['mod:db'] === 1.0 &&
      isoBrain.moduleEmphasis['mod:brain'] === 0.85 &&
      isoBrain.moduleEmphasis['mod:worker'] === 0.10 &&
      isoBrain.exchangeActive['ex:sqlite'] === true &&
      isoBrain.exchangeActive['ex:cli'] === false,
    'Neighbor isolation highlights focused module, direct neighbors, and touching external I/O while dimming unrelated modules');

const combinedVis = O.combineVisibility(layData, isoBrain);
check(combinedVis.isFiltered === true && combinedVis.moduleEmphasis['mod:db'] === 1.0 && combinedVis.moduleEmphasis['mod:worker'] <= 0.12,
    'combineVisibility intersects layer filter and neighbor isolation cleanly');

const searchSql = O.searchOrganism(anatomyModel, 'sqlite', 10);
check(searchSql.some(h => h.kind === 'externalExchange' && h.id === 'ex:sqlite') &&
      searchSql.some(h => h.kind === 'module' && h.id === 'mod:db'),
    'searchOrganism matches external I/O peers, data formats, and modules by query');

const idxAnatomy = O.indexModel(anatomyModel);
const brainMetrics = O.computeModuleMetrics(anatomyModel.modules[1], anatomyModel, idxAnatomy);
check(brainMetrics.inDegree >= 1 && brainMetrics.outDegree >= 3 &&
      brainMetrics.locSharePct > 0 && brainMetrics.flows.length === 1,
    'computeModuleMetrics computes coupling degrees, LOC share, and flows for System Inspector');

// ---------------------------------------------------------------------------
// 11. DEC-017: Shell modes & centered Inside-Only interior expansion
// ---------------------------------------------------------------------------
check(Array.isArray(O.SHELL_MODES) &&
      O.SHELL_MODES.map(s => s.id).join(',') === 'shell,peel,inside',
    'SHELL_MODES defines shell, peel, and inside inspection modes');

const modCenter = { x: 10, y: -4, z: 6 };
const fileTf = { position: { x: 12, y: -2, z: 8 }, radius: 0.6 };
const expandedFile = O.expandInteriorTransform(fileTf, modCenter, 1.4, 1.3);
check(Math.abs(expandedFile.position.x - 12.8) < 1e-6 &&
      Math.abs(expandedFile.position.y - (-1.2)) < 1e-6 &&
      Math.abs(expandedFile.position.z - 8.8) < 1e-6 &&
      Math.abs(expandedFile.radius - 0.78) < 1e-6,
    'expandInteriorTransform deterministically expands file positions outward from module center and scales radius');

// Uniform dilation preserves relative function-to-file offset direction and scales cleanly
const fnTf = { position: { x: 12.2, y: -1.8, z: 8.1 }, radius: 0.2 };
const expandedFn = O.expandInteriorTransform(fnTf, modCenter, 1.4, 1.35);
check(Math.abs((expandedFn.position.x - expandedFile.position.x) - 0.28) < 1e-6 &&
      Math.abs((expandedFn.position.y - expandedFile.position.y) - 0.28) < 1e-6 &&
      Math.abs(expandedFn.radius - 0.27) < 1e-6,
    'expandInteriorTransform preserves child function alignment inside its expanded parent file cell');
