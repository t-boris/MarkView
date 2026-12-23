// Code Organism: a deterministic synthetic repository for LOD and frame-budget verification (REQ-002).
(function (O) {
    'use strict';

    const { organRadius } = O;

    /** @typedef {{ x: number, y: number, z: number }} Vec3 */
    /** @typedef {{ position: Vec3, radius?: number }} PositionedNode */

    const LANGS = ['go', 'swift', 'typescript', 'python', 'rust'];
    const FILES_PER_MODULE = 10;
    const FUNCS_PER_FILE = 6;

    function syntheticPath(m) {
        return 'services/mod_' + String(m).padStart(2, '0');
    }

    /** The entry points of synthetic module `mod`: every third module has a `main`. */
    function syntheticEntryPoints(mod) {
        if (mod.index % 3 !== 0) return [];
        return [{
            id: 'ep:' + mod.index,
            name: 'main',
            kind: 'main',
            filePath: mod.path + '/file_0.' + mod.lang,
            line: 10,
            functionId: 'fn:' + mod.index + ':0:0'
        }];
    }

    function addSyntheticFunction(out, file, k) {
        const mod = file.module;
        const fnId = 'fn:' + mod.index + ':' + file.index + ':' + k;
        const enc = k < 3 ? 'Service' + file.index : 'Worker' + file.index;
        const ang = (k / FUNCS_PER_FILE) * Math.PI * 2;
        out.functions.push({
            id: fnId,
            fileId: file.id,
            moduleId: mod.id,
            modulePath: mod.path,
            filePath: file.path,
            enclosingType: enc,
            name: 'handle_' + k,
            qualifiedName: enc + '.handle_' + k,
            language: mod.lang,
            loc: Math.round(mod.locPerFile / FUNCS_PER_FILE),
            sourceLocation: { filePath: file.path, line: 10 + k * 20, endLine: 25 + k * 20 },
            isEntryPoint: mod.index % 3 === 0 && file.index === 0 && k === 0
        });
        out.functionPositions[fnId] = {
            position: {
                x: file.position.x + Math.cos(ang) * file.radius * 0.45,
                y: file.position.y + (k < 3 ? 0.12 : -0.12) * file.radius,
                z: file.position.z + Math.sin(ang) * file.radius * 0.45
            },
            radius: Math.max(0.11, file.radius * 0.28)
        };
    }

    function addSyntheticFile(out, mod, f) {
        const fileId = 'file:' + mod.index + ':' + f;
        const filePath = mod.path + '/file_' + f + '.' + mod.lang;
        const phi = Math.acos(1 - (2 * (f + 0.5)) / FILES_PER_MODULE);
        const thF = Math.PI * (1 + Math.sqrt(5)) * f;
        const fr = mod.radius * 0.52;
        const position = {
            x: mod.position.x + Math.sin(phi) * Math.cos(thF) * fr,
            y: mod.position.y + Math.cos(phi) * fr,
            z: mod.position.z + Math.sin(phi) * Math.sin(thF) * fr
        };
        const fileRadius = Math.max(0.35, mod.radius * 0.19);

        out.files.push({
            id: fileId,
            moduleId: mod.id,
            modulePath: mod.path,
            filePath: filePath,
            name: 'file_' + f + '.' + mod.lang,
            language: mod.lang,
            precision: 'filesAndFunctions',
            loc: mod.locPerFile,
            isParsed: true,
            sourceLocation: { filePath: filePath, line: 1, endLine: mod.locPerFile }
        });
        out.filePositions[fileId] = { position: position, radius: fileRadius };

        const file = { module: mod, index: f, id: fileId, path: filePath, position: position, radius: fileRadius };
        for (let k = 0; k < FUNCS_PER_FILE; k++) addSyntheticFunction(out, file, k);
    }

    function addSyntheticModule(out, m, locPerFile) {
        const modLoc = FILES_PER_MODULE * locPerFile;
        const ring = Math.sqrt(m + 1) * 14.5;
        const golden = 2.399963229728653;
        const theta = m * golden;
        const mod = {
            index: m,
            id: 'mod:' + m,
            path: syntheticPath(m),
            lang: LANGS[m % LANGS.length],
            locPerFile: locPerFile,
            radius: organRadius(modLoc),
            position: { x: Math.cos(theta) * ring, y: ((m % 5) - 2) * 5.5, z: Math.sin(theta) * ring }
        };
        out.modules.push({
            id: mod.id,
            modulePath: mod.path,
            name: 'mod_' + String(m).padStart(2, '0'),
            parentId: null,
            primaryLanguage: mod.lang,
            loc: modLoc,
            fileCount: FILES_PER_MODULE,
            entryPoints: syntheticEntryPoints(mod)
        });
        out.modulePositions[mod.id] = { position: mod.position, radius: mod.radius };

        for (let f = 0; f < FILES_PER_MODULE; f++) addSyntheticFile(out, mod, f);
    }

    /** Each module imports the next one, so the modules form a ring. */
    function addSyntheticDependency(out, m, moduleCount) {
        const targetM = (m + 1) % moduleCount;
        const conf = m % 4 === 0 ? 'inferred' : 'confirmed';
        const srcFile = syntheticPath(m) + '/file_0.' + LANGS[m % LANGS.length];
        const dstFile = syntheticPath(targetM) + '/file_0.' + LANGS[targetM % LANGS.length];
        const ev = [{ sourceFilePath: srcFile, targetFilePath: dstFile, line: 4, snippet: 'import mod_' + targetM, confidence: conf }];
        out.moduleVessels.push({
            id: 'vessel:' + m + '->' + targetM,
            sourceModuleId: 'mod:' + m,
            targetModuleId: 'mod:' + targetM,
            confidence: conf,
            distinctLineCount: 1 + (m % 6),
            evidence: ev
        });
        out.fileDependencies.push({
            id: 'fdep:' + m + '->' + targetM,
            sourceFileId: 'file:' + m + ':0',
            targetFileId: 'file:' + targetM + ':0',
            sourceModuleId: 'mod:' + m,
            targetModuleId: 'mod:' + targetM,
            confidence: conf,
            evidence: ev
        });
    }

    function syntheticLanguageReports(files, functions) {
        return LANGS.map(function (lang) {
            const lf = files.filter(function (f) { return f.language === lang; });
            const lfn = functions.filter(function (fn) { return fn.language === lang; });
            return {
                language: lang,
                precision: 'filesAndFunctions',
                fileCount: lf.length,
                functionCount: lfn.length,
                parsedFileCount: lf.length
            };
        });
    }

    /**
     * Build a deterministic synthetic multi-language repository organism targeting ~`targetLoc`
     * lines of code for LOD and frame-budget verification (REQ-002).
     * @param {number=} targetLoc
     */
    function syntheticLargeModel(targetLoc) {
        const goal = Math.max(1000, Number(targetLoc) || 100000);
        const moduleCount = Math.max(8, Math.round(goal / 2500));
        const locPerFile = Math.max(40, Math.round(goal / (moduleCount * FILES_PER_MODULE)));
        const out = {
            /** @type {any[]} */ modules: [],
            /** @type {any[]} */ files: [],
            /** @type {any[]} */ functions: [],
            /** @type {any[]} */ fileDependencies: [],
            /** @type {any[]} */ moduleVessels: [],
            /** @type {Record<string, PositionedNode>} */ modulePositions: {},
            /** @type {Record<string, PositionedNode>} */ filePositions: {},
            /** @type {Record<string, PositionedNode>} */ functionPositions: {}
        };

        for (let m = 0; m < moduleCount; m++) addSyntheticModule(out, m, locPerFile);
        for (let m = 0; m < moduleCount; m++) addSyntheticDependency(out, m, moduleCount);

        const model = {
            snapshotId: 'synthetic-100k',
            sourceKind: 'committed',
            gitRevision: '0000000000000000000000000000000000000000',
            analyzerVersion: '1',
            createdAt: '2026-12-10T00:00:00Z',
            modules: out.modules,
            files: out.files,
            functions: out.functions,
            fileDependencies: out.fileDependencies,
            moduleVessels: out.moduleVessels,
            languageReports: syntheticLanguageReports(out.files, out.functions)
        };
        const layout = {
            snapshotId: 'synthetic-100k',
            sourceKind: 'committed',
            gitRevision: '0000000000000000000000000000000000000000',
            analyzerVersion: '1',
            visualRulesVersion: '1',
            updatedAt: '2026-12-10T00:00:00Z',
            modulePositions: out.modulePositions,
            filePositions: out.filePositions,
            functionPositions: out.functionPositions,
            camera: { position: { x: 0, y: 42, z: 140 }, target: { x: 0, y: 0, z: 0 }, fov: 45 }
        };
        return { model: model, layout: layout };
    }

    Object.assign(O, { syntheticLargeModel: syntheticLargeModel });
})(window['MVOrganism']);
