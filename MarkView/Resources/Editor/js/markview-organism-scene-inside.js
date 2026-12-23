// Inside mode: where the files and functions of the focused unit stand, its shell outline, the
// clickable interface dock ports on it and the ghosts of what a revision removed from it.
(function (/** @type {any} */ S, M) {
    'use strict';

    const P = S.parts;

    /**
     * Compute spacious deterministic 3D constellation coordinates for files inside a focused Module Inside view (DEC-022).
     * Keeps every file cell generously spaced and easy to hover, click, and double-click to drill down to File level.
     * @param {any} ctx
     * @param {any[]} fileList
     * @param {{ x: number, y: number, z: number }} center
     * @param {number} shellRadius
     */
    function computeModuleInteriorFileLayout(ctx, fileList, center, shellRadius) {
        ctx.moduleInteriorFileTransforms.clear();
        const count = fileList.length;
        if (!count) return;
        const innerR = Math.max(2.2, shellRadius * 0.66);
        for (let i = 0; i < count; i++) {
            const file = fileList[i];
            const position = count > 1 ? fileSpot(center, innerR, i, count) : { x: center.x, y: center.y, z: center.z };
            const locScale = Math.max(0.46, Math.min(1.05, 0.36 + Math.cbrt(Math.max(1, file.loc || 12)) * 0.088));
            ctx.moduleInteriorFileTransforms.set(file.id, {
                position,
                radius: count === 1 ? Math.max(0.95, locScale * 1.25) : locScale
            });
        }
    }

    function fileSpot(center, innerR, i, count) {
        const golden = Math.PI * (3 - Math.sqrt(5));
        const yNorm = 1 - (i / Math.max(1, count - 1)) * 2;
        const ringR = Math.sqrt(Math.max(0, 1 - yNorm * yNorm));
        const theta = golden * i + 0.25;
        const layerScale = count <= 6 ? 0.78 : (0.56 + 0.44 * ((i % 3) / 2));
        return {
            x: center.x + Math.cos(theta) * ringR * innerR * layerScale,
            y: center.y + yNorm * innerR * 0.86 * layerScale,
            z: center.z + Math.sin(theta) * ringR * innerR * layerScale
        };
    }

    /**
     * Compute spacious deterministic 3D coordinates for functions inside a focused File/Function Inside view (DEC-021).
     * @param {any} ctx
     * @param {any[]} fnList
     * @param {{ x: number, y: number, z: number }} center
     * @param {number} shellRadius
     */
    function computeFileInteriorFnLayout(ctx, fnList, center, shellRadius) {
        ctx.fileInteriorFnTransforms.clear();
        const count = fnList.length;
        if (!count) return;
        const innerR = Math.max(1.8, shellRadius * 0.62);
        for (let i = 0; i < count; i++) {
            const fn = fnList[i];
            const isFocusedFn = ctx.drillLevel === 'function' && fn.id === ctx.insideFunctionId;
            const position = isFocusedFn ? { x: center.x, y: center.y, z: center.z } : functionSpot(center, innerR, i, count);
            const locScale = Math.max(0.32, Math.min(0.86, 0.28 + Math.sqrt(Math.max(1, fn.loc || 8)) * 0.055));
            ctx.fileInteriorFnTransforms.set(fn.id, {
                position,
                radius: isFocusedFn ? Math.max(0.76, locScale * 1.48) : locScale
            });
        }
    }

    function functionSpot(center, innerR, i, count) {
        const golden = Math.PI * (3 - Math.sqrt(5));
        const yNorm = count === 1 ? 0 : (1 - (i / Math.max(1, count - 1)) * 2);
        const ringR = Math.sqrt(Math.max(0, 1 - yNorm * yNorm));
        const theta = golden * i;
        const layerScale = count === 1 ? 0 : (0.55 + 0.45 * ((i % 3) / 2));
        return {
            x: center.x + Math.cos(theta) * ringR * innerR * layerScale,
            y: center.y + yNorm * innerR * 0.86 * layerScale,
            z: center.z + Math.sin(theta) * ringR * innerR * layerScale
        };
    }

    function resetInsideShell(ctx) {
        P.clearGroup(ctx, ctx.groups.insideShell, false);
        ctx.insideInterfacePickables.length = 0;
        ctx.insideInterfaceObjects.clear();
        ctx.insideDiffGhostPickables.length = 0;
        ctx.insideDiffGhostEntries.length = 0;
        ctx.moduleInteriorFileTransforms.clear();
        ctx.fileInteriorFnTransforms.clear();
        ctx.activeInsideShellBounds = null;
    }

    /** The unit being looked into: its level and identifier. */
    function insideScope(ctx) {
        const level = ctx.drillLevel;
        const kind = level === 'function' ? 'function' : (level === 'file' ? 'file' : 'module');
        const id = kind === 'function' ? ctx.insideFunctionId : (kind === 'file' ? ctx.insideFileId : ctx.insideModuleId);
        return { kind, id };
    }

    /**
     * Build the Shell Outline (File/Function membrane) + Clickable Interface Dock Ports around the focused unit
     * + Red Ghost silhouettes for removed files/functions when in Inside Diff mode (DEC-021).
     * @param {any} ctx
     * @param {boolean} dark
     */
    function buildInsideShellAndInterfaces(ctx, dark) {
        resetInsideShell(ctx);
        if (!ctx.model || !ctx.idx || !P.isInsideModeActive(ctx)) return;

        const scope = insideScope(ctx);
        const shell = scope.kind === 'module' && ctx.insideModuleId
            ? placeModuleInterior(ctx)
            : buildFileInterior(ctx, dark, scope.kind);
        if (!shell) return;
        ctx.activeInsideShellBounds = { center: shell.center, radius: shell.radius };

        // Clickable interface dock ports on the shell outline, so the active interface is always visible and inspectable
        if (ctx.showSoloShell && scope.id) buildInterfacePorts(ctx, dark, scope, shell);
        // Nested red ghosts for removed files (Module level) or removed functions (File/Function level) during a diff
        if (ctx.revisionDiff) buildRemovedGhosts(ctx, dark, scope.kind, shell);
    }

    /** The files to place: those the diff filter keeps, or all of them when it keeps none. */
    function interiorFiles(ctx) {
        const all = ctx.idx.filesByModule.get(ctx.insideModuleId) || [];
        if (!P.isDiffFiltered(ctx)) return all;
        const visible = all.filter(function (f) {
            const fd = P.fileDiffOf(ctx, f);
            return fd && (fd.status === 'added' || fd.status === 'modified');
        });
        return visible.length ? visible : all;
    }

    function placeModuleInterior(ctx) {
        const modEntry = ctx.organMeshes.get(ctx.insideModuleId);
        if (!modEntry) return null;
        const position = modEntry.tf.position;
        const center = { x: position.x, y: position.y, z: position.z };
        const files = interiorFiles(ctx);
        const radius = Math.max(5.2,
            Math.max((modEntry.tf.radius || 3.2) * 1.50, 3.6 + Math.sqrt(Math.max(1, files.length)) * 1.08));
        computeModuleInteriorFileLayout(ctx, files, center, radius);
        return { center, radius };
    }

    /** How many functions the shell has to hold: under the diff filter, those not known to be unchanged. */
    function shellFunctionCount(ctx, functions) {
        if (!P.isDiffFiltered(ctx)) return functions.length;
        return functions.filter(function (fn) {
            const fd = P.functionDiffOf(ctx, fn.id);
            return !fd || fd.status !== 'unchanged';
        }).length;
    }

    /** The functions to place: those the diff filter keeps, or all of them when it keeps none. */
    function interiorFunctions(ctx, functions) {
        if (!P.isDiffFiltered(ctx)) return functions;
        const changed = functions.filter(function (fn) {
            const fd = P.functionDiffOf(ctx, fn.id);
            return fd && (fd.status === 'added' || fd.status === 'modified');
        });
        return changed.length ? changed : functions;
    }

    function fileShellColor(ctx, file, dark) {
        const fDiff = P.fileDiffOf(ctx, file);
        if (fDiff && fDiff.status === 'added') return dark ? '#22e58b' : '#0a8754';
        if (fDiff && fDiff.status === 'modified') return dark ? '#ffd23f' : '#b87a00';
        return M.languagePalette(file.language, dark).membrane;
    }

    function buildFileInterior(ctx, dark, scopeKind) {
        const targetFile = ctx.insideFileId ? ctx.idx.filesById.get(ctx.insideFileId) : null;
        if (!targetFile) return null;
        const rawFileTf = P.nodeTransform(ctx, targetFile, 'file');
        const center = { x: rawFileTf.position.x, y: rawFileTf.position.y, z: rawFileTf.position.z };
        const functions = ctx.idx.functionsByFile.get(targetFile.id) || [];
        const radius = Math.max(4.6, 3.0 + Math.sqrt(Math.max(1, shellFunctionCount(ctx, functions))) * 0.95);
        // Translucent file shell outline (not raycast, so inner function organelles click freely)
        if (ctx.showSoloShell) {
            buildFileShell(ctx, dark, { center, radius, color: fileShellColor(ctx, targetFile, dark) });
        }
        computeFileInteriorFnLayout(ctx, interiorFunctions(ctx, functions), center, radius);
        if (scopeKind === 'function') buildFunctionSpotlight(ctx, dark);
        return { center, radius };
    }

    function addShellMesh(ctx, mesh, shell) {
        mesh.position.set(shell.center.x, shell.center.y, shell.center.z);
        mesh.scale.setScalar(shell.radius);
        mesh.renderOrder = 1;
        ctx.groups.insideShell.add(mesh);
    }

    function buildFileShell(ctx, dark, shell) {
        const THREE = ctx.THREE;
        const wireGeom = new THREE.IcosahedronGeometry(1, 2);
        const wireMat = new THREE.MeshBasicMaterial({
            color: shell.color, wireframe: true, transparent: true, opacity: dark ? 0.22 : 0.28, depthWrite: false
        });
        addShellMesh(ctx, new THREE.Mesh(wireGeom, wireMat), shell);

        const haloGeom = new THREE.SphereGeometry(1, 28, 20);
        const haloMat = new THREE.MeshBasicMaterial({
            color: shell.color, transparent: true, opacity: dark ? 0.06 : 0.09, side: THREE.BackSide, depthWrite: false
        });
        addShellMesh(ctx, new THREE.Mesh(haloGeom, haloMat), shell);
    }

    /** Spotlight ring around the focused function at Level 3. */
    function buildFunctionSpotlight(ctx, dark) {
        const THREE = ctx.THREE;
        const fnTf = ctx.insideFunctionId ? ctx.fileInteriorFnTransforms.get(ctx.insideFunctionId) : null;
        if (!fnTf) return;
        const ringGeom = new THREE.TorusGeometry(fnTf.radius * 1.65, 0.075, 10, 32);
        const ringMat = new THREE.MeshBasicMaterial({ color: dark ? '#78ffea' : '#0b8f82', transparent: true, opacity: 0.92 });
        const beaconRing = new THREE.Mesh(ringGeom, ringMat);
        beaconRing.position.set(fnTf.position.x, fnTf.position.y, fnTf.position.z);
        beaconRing.rotation.x = Math.PI * 0.35;
        beaconRing.renderOrder = 6;
        ctx.groups.insideShell.add(beaconRing);
    }

    function buildInterfacePorts(ctx, dark, scope, shell) {
        const ports = M.collectUnitInterfaces(ctx.model, ctx.idx, scope.kind, scope.id, dark);
        ports.forEach(function (port, pIdx) {
            const normal = portNormal(port, pIdx, Math.max(1, ports.length));
            buildInterfacePort(ctx, port, { shell, normal, dark });
        });
    }

    /** Interface ports are arranged around the outer equator and hemispheres of the shell outline. */
    function portNormal(port, pIdx, count) {
        const raw = count <= 6 ? equatorNormal(port.direction, pIdx, count) : spiralNormal(pIdx, count);
        const nLen = Math.max(0.001, Math.sqrt(raw.x * raw.x + raw.y * raw.y + raw.z * raw.z));
        return { x: raw.x / nLen, y: raw.y / nLen, z: raw.z / nLen };
    }

    function equatorNormal(direction, pIdx, count) {
        const ang = (pIdx / count) * Math.PI * 2 + 0.35;
        const lift = direction === 'inbound' ? 0.34 : (direction === 'outbound' ? -0.34 : 0.06);
        return { x: Math.cos(ang), y: lift + Math.sin(ang * 2) * 0.12, z: Math.sin(ang) };
    }

    function spiralNormal(pIdx, count) {
        const golden = Math.PI * (3 - Math.sqrt(5));
        const yN = 0.65 - (pIdx / Math.max(1, count - 1)) * 1.30;
        const rr = Math.sqrt(Math.max(0.08, 1 - yN * yN));
        const th = golden * pIdx + 0.4;
        return { x: Math.cos(th) * rr, y: yN, z: Math.sin(th) * rr };
    }

    /** A radial dock stem connecting a port to the shell outline. */
    function buildPortStem(ctx, port, shellPt, portPt) {
        const THREE = ctx.THREE;
        const stemCurve = new THREE.LineCurve3(shellPt, portPt);
        const stemGeom = new THREE.TubeGeometry(stemCurve, 4, 0.06, 6, false);
        const stemMat = new THREE.MeshBasicMaterial({ color: port.color, transparent: true, opacity: 0.72 });
        ctx.groups.insideShell.add(new THREE.Mesh(stemGeom, stemMat));
    }

    function addPortMesh(ctx, mesh, port, portPt) {
        mesh.position.copy(portPt);
        mesh.renderOrder = 6;
        mesh.userData = { hitKind: 'shellInterface', id: port.id, item: port };
        ctx.groups.insideShell.add(mesh);
        ctx.insideInterfacePickables.push(mesh);
    }

    function buildInterfacePort(ctx, port, at) {
        const THREE = ctx.THREE;
        const { center, radius } = at.shell;
        const { x: nx, y: ny, z: nz } = at.normal;
        const orbit = radius * 1.14;
        const px = center.x + nx * orbit;
        const py = center.y + ny * orbit;
        const pz = center.z + nz * orbit;
        const shellPt = new THREE.Vector3(center.x + nx * radius * 0.96, center.y + ny * radius * 0.96, center.z + nz * radius * 0.96);
        const portPt = new THREE.Vector3(px, py, pz);
        buildPortStem(ctx, port, shellPt, portPt);

        // Outer receptor docking ring
        const ringGeom = new THREE.TorusGeometry(0.46, 0.095, 8, 18);
        const ringMat = new THREE.MeshBasicMaterial({ color: port.color, transparent: true, opacity: 0.95 });
        const ringMesh = new THREE.Mesh(ringGeom, ringMat);
        ringMesh.quaternion.setFromUnitVectors(ctx.fwdAxis, new THREE.Vector3(nx, ny, nz));
        addPortMesh(ctx, ringMesh, port, portPt);

        // Center clickable jewel node
        const coreGeom = new THREE.OctahedronGeometry(0.32, 0);
        const coreMat = new THREE.MeshPhongMaterial({
            color: port.color, emissive: port.color, emissiveIntensity: 0.35, shininess: 85, transparent: true, opacity: 0.96
        });
        const coreMesh = new THREE.Mesh(coreGeom, coreMat);
        addPortMesh(ctx, coreMesh, port, portPt);

        buildPortSecurityRing(ctx, port, ringMesh, at.dark);
        ctx.insideInterfaceObjects.set(port.id, { port, pos: { x: px, y: py, z: pz }, ringMesh, coreMesh });
    }

    /** A subtle security ring around protected and exposed ports. */
    function buildPortSecurityRing(ctx, port, ringMesh, dark) {
        const THREE = ctx.THREE;
        const status = port.securityStatus;
        if (status !== 'protected' && status !== 'exposed') return;
        const secCol = status === 'protected' ? (dark ? '#22e58b' : '#0a8754') : (dark ? '#ff4769' : '#c4183c');
        const secRing = new THREE.Mesh(
            new THREE.TorusGeometry(0.64, 0.045, 6, 6),
            new THREE.MeshBasicMaterial({ color: secCol, transparent: true, opacity: 0.90 })
        );
        secRing.position.copy(ringMesh.position);
        secRing.quaternion.copy(ringMesh.quaternion);
        secRing.renderOrder = 6;
        ctx.groups.insideShell.add(secRing);
    }

    function buildRemovedGhosts(ctx, dark, scopeKind, shell) {
        const color = dark ? '#ff4769' : '#c4183c';
        if (scopeKind === 'module' && ctx.insideModuleId) {
            buildRemovedFileGhosts(ctx, color, shell);
        } else if (ctx.insideFileId) {
            buildRemovedFunctionGhosts(ctx, color, shell);
        }
    }

    function addRemovedGhost(ctx, mesh, ghost) {
        const { pos, radius } = ghost;
        mesh.position.set(pos.x, pos.y, pos.z);
        mesh.scale.setScalar(radius);
        mesh.renderOrder = 5;
        mesh.userData = { hitKind: ghost.kind, id: ghost.id, item: ghost.item };
        ctx.groups.insideShell.add(mesh);
        ctx.insideDiffGhostPickables.push(mesh);
        ctx.insideDiffGhostEntries.push({
            kind: ghost.kind, id: ghost.id, label: ghost.label, item: ghost.item, pos, radius
        });
    }

    function buildRemovedFileGhosts(ctx, color, shell) {
        const THREE = ctx.THREE;
        const { center } = shell;
        const removed = (ctx.revisionDiffIdx.filesByModuleId.get(ctx.insideModuleId) || []).filter(function (f) {
            return f.status === 'removed';
        });
        removed.forEach(function (fDiff, rIdx) {
            const ang = (rIdx / Math.max(1, removed.length)) * Math.PI * 2 + 0.8;
            const rr = shell.radius * 0.56;
            const pos = {
                x: center.x + Math.cos(ang) * rr,
                y: center.y - shell.radius * 0.25 + (rIdx % 3) * 0.9,
                z: center.z + Math.sin(ang) * rr
            };
            const radius = Math.max(0.55, Math.min(1.1, 0.45 + Math.sqrt(Math.max(1, fDiff.locBefore || 10)) * 0.05));
            const mesh = new THREE.Mesh(
                new THREE.IcosahedronGeometry(1, 1),
                new THREE.MeshBasicMaterial({ color, wireframe: true, transparent: true, opacity: 0.82 })
            );
            addRemovedGhost(ctx, mesh, {
                kind: 'removedFile', id: fDiff.filePath, label: '− ' + fDiff.name + ' (removed)', item: fDiff, pos, radius
            });
        });
    }

    function removedFunctionDiffs(ctx) {
        const targetFile = ctx.idx.filesById.get(ctx.insideFileId);
        if (!targetFile) return [];
        return (ctx.revisionDiffIdx.functionsByFilePath.get(targetFile.filePath) || [])
            .filter(function (fn) { return fn.status === 'removed'; });
    }

    function buildRemovedFunctionGhosts(ctx, color, shell) {
        const THREE = ctx.THREE;
        const { center } = shell;
        const removed = removedFunctionDiffs(ctx);
        removed.forEach(function (fnDiff, rIdx) {
            const ang = (rIdx / Math.max(1, removed.length)) * Math.PI * 2 + 1.1;
            const rr = shell.radius * 0.54;
            const pos = {
                x: center.x + Math.cos(ang) * rr,
                y: center.y - shell.radius * 0.34 + (rIdx % 2) * 0.8,
                z: center.z + Math.sin(ang) * rr
            };
            const mesh = new THREE.Mesh(
                new THREE.OctahedronGeometry(1, 0),
                new THREE.MeshBasicMaterial({ color, wireframe: true, transparent: true, opacity: 0.86 })
            );
            addRemovedGhost(ctx, mesh, {
                kind: 'removedFunction', id: fnDiff.functionId,
                label: '− ƒ ' + (fnDiff.name || fnDiff.qualifiedName) + ' (removed)', item: fnDiff, pos, radius: 0.52
            });
        });
    }

    Object.assign(P, { buildInsideShellAndInterfaces });
})(window['MVOrganismScene'] = window['MVOrganismScene'] || {}, window['MVOrganism']);
