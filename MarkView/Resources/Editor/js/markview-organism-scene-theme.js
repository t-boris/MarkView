// Theme colours of the 3D scene, the atlas layer visibility they are drawn with, and the fog.
(function (/** @type {any} */ S, M) {
    'use strict';

    const P = S.parts;
    const { isDarkTheme } = S.kit;

    function recomputeVisibility(ctx) {
        const layerOnly = M.evaluateLayerVisibility(ctx.model, ctx.activeLayer);
        ctx.baseLayerVisibility = ctx.focusSet ? M.evaluateFocusVisibility(ctx.model, layerOnly, ctx.focusSet) : layerOnly;
        const isoVis = M.evaluateNeighborIsolation(ctx.model, ctx.neighborFocus);
        ctx.layerVisibility = M.combineVisibility(ctx.baseLayerVisibility, isoVis);
    }

    function applyFogForBody(ctx) {
        if (!ctx.scene.fog) return;
        const dark = isDarkTheme();
        ctx.scene.fog.density = (dark ? 0.0032 : 0.0022) * Math.min(1, 90 / Math.max(1, ctx.bodyExtent));
    }

    function themeEnvironment(ctx, dark) {
        ctx.scene.fog = new ctx.THREE.FogExp2(dark ? 0x050e17 : 0xe9f2f5, dark ? 0.0032 : 0.0022);
        applyFogForBody(ctx);
        ctx.hemiLight.color.setHex(dark ? 0xc2f6f0 : 0xffffff);
        ctx.hemiLight.groundColor.setHex(dark ? 0x0c2233 : 0xb5d1db);
        ctx.hemiLight.intensity = dark ? 1.18 : 1.38;
        ctx.dust.mat.color.setHex(dark ? 0x6ceee0 : 0x268996);
        ctx.dust.mat.opacity = dark ? 0.30 : 0.20;
        ctx.dust.mat.blending = dark ? ctx.THREE.AdditiveBlending : ctx.THREE.NormalBlending;
    }

    function themeBodyMaterials(ctx, dark) {
        ctx.mats.cell.emissive.setHex(dark ? 0x0d2b33 : 0x223f48);
        ctx.mats.cellMembrane.emissive.setHex(dark ? 0x16444f : 0x2d6875);
        ctx.mats.organelle.emissive.setHex(dark ? 0x1a4d57 : 0x245660);

        if (ctx.dermisMat) {
            ctx.dermisMat.uniforms.uRimColor.value.set(dark ? '#56e8df' : '#14838f');
            ctx.dermisMat.uniforms.uInnerColor.value.set(dark ? '#113a4b' : '#b7dce3');
        }
        if (ctx.spineMat) {
            ctx.spineMat.uniforms.uBaseColor.value.set(dark ? '#5a7899' : '#89a5c2');
            ctx.spineMat.uniforms.uRimColor.value.set(dark ? '#d9ecff' : '#4a6b8f');
        }
    }

    function themeOrgans(ctx, dark) {
        const model = ctx.model;
        const organsMap = (model && model.anatomy && model.anatomy.organs) || {};
        ctx.organMeshes.forEach(function (entry, modId) {
            const oa = organsMap[modId];
            const pal = oa ? M.systemPalette(oa.system, dark) : M.languagePalette(entry.mod.primaryLanguage, dark);
            entry.basePal = pal;
            entry.mat.uniforms.uExciteColor.value.set(dark ? '#56fff0' : '#0b9b8a');
            entry.mat.uniforms.uWaitColor.value.set(dark ? '#f5b856' : '#c27b14');
            entry.mat.uniforms.uDark.value = dark ? 1.0 : 0.0;
        });
    }

    function applyTheme(ctx) {
        const dark = isDarkTheme();
        themeEnvironment(ctx, dark);
        themeBodyMaterials(ctx, dark);
        themeOrgans(ctx, dark);
        applyDiffTintToOrgans(ctx);
        P.syncRegionHullVisibility(ctx);
        refreshVesselTheme(ctx);
        refreshExternalTheme(ctx);
        refreshSecurityTheme(ctx);
        P.buildDiffGhosts(ctx, dark);
        P.buildInsideShellAndInterfaces(ctx, dark);
        P.rebuildOverlay(ctx);
    }

    /** The core, membrane and rim colours an organ is tinted with during a revision comparison, or null. */
    function diffTint(ctx, modId, dark) {
        const mDiff = P.moduleDiffOf(ctx, modId);
        const status = mDiff ? mDiff.status : null;
        if (status === 'added') {
            return dark ? ['#08472b', '#22e58b', '#9affcf'] : ['#b8f5d6', '#0a8754', '#065c38'];
        }
        if (status === 'modified') {
            return dark ? ['#543e05', '#ffd23f', '#fff2a6'] : ['#fcebb8', '#b87a00', '#7a5000'];
        }
        return null;
    }

    /**
     * Apply unmistakable Green (added) / Golden-Yellow (modified) membrane palettes during Revision Diff,
     * and restore original layer palettes immediately when diff exits (DEC-021).
     */
    function applyDiffTintToOrgans(ctx) {
        const dark = isDarkTheme();
        ctx.organMeshes.forEach(function (entry, modId) {
            const base = entry.basePal;
            const tint = diffTint(ctx, modId, dark) || (base ? [base.core, base.membrane, base.rim] : null);
            if (!tint) return;
            entry.mat.uniforms.uCoreColor.value.set(tint[0]);
            entry.mat.uniforms.uMembraneColor.value.set(tint[1]);
            entry.mat.uniforms.uRimColor.value.set(tint[2]);
        });
    }

    function refreshSecurityTheme(ctx) {
        const dark = isDarkTheme();
        ctx.securityGateObjects.forEach(function (entry) {
            const meta = P.securityMeta(entry.status);
            const col = dark ? meta.colorDark : meta.colorLight;
            if (entry.ringMesh && entry.ringMesh.material) entry.ringMesh.material.color.set(col);
            if (entry.coreMesh && entry.coreMesh.material) entry.coreMesh.material.color.set(col);
        });
        ctx.securityHaloMeshes.forEach(function (mesh) {
            if (mesh && mesh.material) mesh.material.color.set(dark ? '#2ee89a' : '#0b8a57');
        });
    }

    function refreshVesselTheme(ctx) {
        const dark = isDarkTheme();
        ctx.vesselObjects.forEach(function (entry) {
            const ps = M.protocolStyle(entry.styleKey || entry.protocol, dark);
            const col = new ctx.THREE.Color(ps.color);
            entry.obj.material.color.copy(col);
            if (entry.obj.material.emissive) entry.obj.material.emissive.set(ps.emissive);
            entry.extraObjs.forEach(function (exObj) {
                if (exObj.material && exObj.material.color) exObj.material.color.copy(col);
                if (exObj.material && exObj.material.emissive) exObj.material.emissive.set(ps.emissive);
            });
        });
        P.applyLayerEmphasisToStaticMeshes(ctx);
    }

    function refreshExternalTheme(ctx) {
        const dark = isDarkTheme();
        ctx.exchangeObjects.forEach(function (entry) {
            const ps = M.protocolStyle(entry.protocol, dark);
            if (entry.nodeMesh && entry.nodeMesh.material) {
                entry.nodeMesh.material.color.set(ps.color);
                if (entry.nodeMesh.material.emissive) entry.nodeMesh.material.emissive.set(ps.emissive);
            }
            if (entry.ringMesh && entry.ringMesh.material) {
                entry.ringMesh.material.color.set(ps.color);
            }
            entry.streamObjs.forEach(function (sObj) {
                if (sObj.material && sObj.material.color) sObj.material.color.set(ps.color);
            });
        });
    }

    Object.assign(P, { recomputeVisibility, applyFogForBody, applyTheme, applyDiffTintToOrgans });
})(window['MVOrganismScene'] = window['MVOrganismScene'] || {}, window['MVOrganism']);
