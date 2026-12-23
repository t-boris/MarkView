import { readFileSync } from 'node:fs';
import vm from 'node:vm';

const root = new URL('../../', import.meta.url);
const windowObj = globalThis;
globalThis.window = windowObj;

vm.runInThisContext(
    readFileSync(new URL('MarkView/Resources/Editor/js/markview-organism-model.js', root), 'utf8'),
    { filename: 'markview-organism-model.js' }
);

for (const part of ['palettes', 'styles', 'index', 'channels', 'detail', 'scope', 'layout', 'synthetic', 'playback',
    'comparison', 'visibility', 'search', 'security', 'interfaces', 'physiology', 'stimulation', 'vital']) {
    const filename = `markview-organism-${part}.js`;
    vm.runInThisContext(readFileSync(new URL(`MarkView/Resources/Editor/js/${filename}`, root), 'utf8'), { filename });
}

vm.runInThisContext(
    readFileSync(new URL('MarkView/Resources/Editor/js/markview-organism-focus.js', root), 'utf8'),
    { filename: 'markview-organism-focus.js' }
);

vm.runInThisContext(
    readFileSync(new URL('MarkView/Resources/Editor/js/markview-organism-signal.js', root), 'utf8'),
    { filename: 'markview-organism-signal.js' }
);

vm.runInThisContext(
    readFileSync(new URL('MarkView/Resources/Editor/js/markview-organism-arrange.js', root), 'utf8'),
    { filename: 'markview-organism-arrange.js' }
);

vm.runInThisContext(
    readFileSync(new URL('MarkView/Resources/Editor/js/markview-organism-arrange-layout.js', root), 'utf8'),
    { filename: 'markview-organism-arrange-layout.js' }
);

vm.runInThisContext(
    readFileSync(new URL('MarkView/Resources/Editor/js/markview-organism-execution.js', root), 'utf8'),
    { filename: 'markview-organism-execution.js' }
);

vm.runInThisContext(
    readFileSync(new URL('MarkView/Resources/Editor/js/markview-organism-exchange.js', root), 'utf8'),
    { filename: 'markview-organism-exchange.js' }
);

vm.runInThisContext(
    readFileSync(new URL('MarkView/Resources/Editor/js/markview-organism-facts.js', root), 'utf8'),
    { filename: 'markview-organism-facts.js' }
);

vm.runInThisContext(
    readFileSync(new URL('MarkView/Resources/Editor/js/markview-organism-counts.js', root), 'utf8'),
    { filename: 'markview-organism-counts.js' }
);

vm.runInThisContext(
    readFileSync(new URL('MarkView/Resources/Editor/js/markview-organism-boundaries.js', root), 'utf8'),
    { filename: 'markview-organism-boundaries.js' }
);

vm.runInThisContext(
    readFileSync(new URL('MarkView/Resources/Editor/js/markview-organism-systems.js', root), 'utf8'),
    { filename: 'markview-organism-systems.js' }
);

vm.runInThisContext(
    readFileSync(new URL('MarkView/Resources/Editor/js/markview-organism-routes.js', root), 'utf8'),
    { filename: 'markview-organism-routes.js' }
);

vm.runInThisContext(
    readFileSync(new URL('MarkView/Resources/Editor/js/markview-organism-bundles.js', root), 'utf8'),
    { filename: 'markview-organism-bundles.js' }
);

vm.runInThisContext(
    readFileSync(new URL('MarkView/Resources/Editor/js/markview-organism-atlas.js', root), 'utf8'),
    { filename: 'markview-organism-atlas.js' }
);

vm.runInThisContext(
    readFileSync(new URL('MarkView/Resources/Editor/js/markview-organism-scenario.js', root), 'utf8'),
    { filename: 'markview-organism-scenario.js' }
);

for (const name of ['markview-organism-source-scenario.js', 'markview-organism-recorded-scenario.js',
    'markview-organism-simulation-values.js']) {
    vm.runInThisContext(readFileSync(new URL('MarkView/Resources/Editor/js/' + name, root), 'utf8'), { filename: name });
}

vm.runInThisContext(
    readFileSync(new URL('MarkView/Resources/Editor/js/markview-organism-simulation.js', root), 'utf8'),
    { filename: 'markview-organism-simulation.js' }
);

for (const name of ['markview-organism-simulation-run.js', 'markview-organism-simulation-operations.js']) {
    vm.runInThisContext(readFileSync(new URL('MarkView/Resources/Editor/js/' + name, root), 'utf8'), { filename: name });
}

// The checks read window.MVOrganism when they are imported, so they follow the scripts above. In this order: a later one
// builds on the models of an earlier one.
for (const section of ['playback', 'comparison-and-lod', 'anatomy-layers', 'anatomy-channels', 'focus-and-arrangements', 
    'atlas', 'system-projections', 'execution-evidence', 'simulation', 'readable-shell']) {
    await import(`./code-organism-web/${section}.mjs`);
}
const { checks } = await import('./code-organism-web/harness.mjs');
const { lodMs } = await import('./code-organism-web/comparison-and-lod.mjs');
console.log(checks + ' code-organism web checks passed (100k LOC LOD: ' + lodMs.toFixed(2) + ' ms)');
