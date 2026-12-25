// One anatomical drawing for WebGL, canvas and the project book. Local +Y is up.
(function (S) {
    'use strict';

    // Index each immutable snapshot once. The two ends of a channel inside the same
    // organ cancel out. External exchanges can have several sites in one organ.
    const snapshots = new WeakMap();
    function index(model) {
        const modules = new Map((model.modules || []).map(m => [m.id, m]));
        const organs = new Map(), owners = new Map();
        for (const group of model.anatomy?.organGroups || []) {
            const body = { modules: group.moduleIds.map(id => modules.get(id)).filter(Boolean), inputs: 0, outputs: 0 };
            organs.set(group.id, body);
            for (const id of group.moduleIds) owners.set(id, body);
        }
        function connect(source, target) {
            if (source === target) return;
            if (target) target.inputs++;
            if (source) source.outputs++;
        }
        const channels = model.anatomy?.channels;
        for (const link of channels?.length ? channels : model.moduleVessels || []) {
            const from = owners.get(link.sourceModuleId), to = owners.get(link.targetModuleId);
            connect(from, to);
            if (link.isBidirectional) connect(to, from);
        }
        for (const exchange of model.anatomy?.externalExchanges || []) {
            for (const body of new Set(exchange.connectedModuleIds.map(id => owners.get(id)))) {
                if (!body) continue;
                if (exchange.direction !== 'outbound') body.inputs++;
                if (exchange.direction !== 'inbound') body.outputs++;
            }
        }
        snapshots.set(model, organs);
        return organs;
    }

    function organBody(model, region) {
        return (snapshots.get(model) || index(model)).get(region.id);
    }

    // Recursive area split. Compress extreme differences so small components stay visible.
    function lobes(members, draw) {
        const cells = members.map(m => ({ id: m.id, weight: Math.sqrt(Math.max(1,m.loc || 1)) }))
            .sort((a,b) => b.weight - a.weight);
        function split(items,x,y,w,h) {
            if (!items.length) return;
            if (items.length === 1) {
                draw(items[0].id,x+w/2,y+h/2,w*0.46,h*0.46);
                return;
            }
            const total = items.reduce((sum,item) => sum+item.weight,0);
            let i = 0, used = 0;
            while (used < total/2 && i < items.length-1) used += items[i++].weight;
            const fraction = used/total;
            const dx = w >= h ? w*fraction : 0, dy = w >= h ? 0 : h*fraction;
            split(items.slice(0,i),x,y,dx || w,dy || h);
            split(items.slice(i),x+dx,y+dy,w-dx,h-dy);
        }
        split(cells,-0.43,-0.32,0.86,0.64);
    }

    function design(role, count, body = { modules: [], inputs: 0, outputs: 0 }) {
        const parts = [];
        function oval(x,y,w,h,tone,depth,member = '') {
            const points = Array.from({length: member ? 10 : 20}, (_,i) => {
                const angle = 2*Math.PI*i/(member ? 10 : 20);
                return [x+w*Math.cos(angle), y+h*Math.sin(angle)];
            });
            parts.push({points, tone, depth, center:[x,y], member});
        }
        function tendril(x,y,a,b,width,sweep,flow = '') {
            let u = x, v = y;
            for (let i=1; i<=9; i++) {
                const t = i/9, bend = sweep*Math.sin(t*2*Math.PI);
                const p = x+(a-x)*t-(b-y)*bend, q = y+(b-y)*t+(a-x)*bend;
                const size = width*(1.1-t*0.78)/Math.hypot(p-u,q-v);
                const dx = (v-q)*size, dy = (p-u)*size;
                parts.push({points:[[u-dx,v-dy],[p-dx,q-dy],[p+dx,q+dy],[u+dx,v+dy]],
                    tone:1.35,depth:width*(1.5-t),flow});
                u = p; v = q;
            }
        }
        // Each responsibility has a different branching or membrane pattern.
        if (role === 'nervous') {
            for (let i=0; i<7; i++) {
                const angle = (i+0.25)*2*Math.PI/7;
                const x = Math.cos(angle)*0.64, y = Math.sin(angle)*0.64;
                tendril(0,0,x,y,0.095,0.08);
                for (const turn of [-0.15,0.15]) {
                    const a = 0.89*Math.cos(angle+turn), b = 0.89*Math.sin(angle+turn);
                    tendril(x,y,a,b,0.044,0.05);
                    oval(a,b,0.048,0.048,1.9,0.055);
                }
            }
        } else if (role === 'immune') {
            for (let i=0; i<6; i++) oval(0,0,0.88-i*0.06,0.94-i*0.07,i%2 ? 0.45 : 1.6,0.11+i*0.04);
        } else if (role === 'sensory') {
            for (let i=-4; i<=4; i++) tendril(i*0.12,0.05,i*0.153,-0.96+i*i*0.022,0.045,0.06);
            oval(0,0.24,0.78,0.57,1.25,0.32);
        } else if (role === 'circulatory' || role === 'connective') {
            for (const side of [-1,1]) for (let i=-2; i<=2; i++) {
                const spread = role === 'circulatory' ? 0.25 : 0.15;
                tendril(0,i*0.1,side*(0.98-i*i*0.037),spread*i*side,0.069,0.09);
            }
        } else if (role === 'respiratory') {
            for (const side of [-1,1]) for (let i=0; i<6; i++) {
                oval(side*(0.23+i*0.08),0,0.18,0.86-i*0.09,0.7+i*0.16,0.21);
            }
        } else if (role === 'muscular') {
            for (let i=-3; i<=3; i++) oval(0,i*0.19,0.92-i*i*0.053,0.125,1.15,0.22);
        } else if (role === 'skeletal') {
            oval(0,0,0.14,0.97,1.6,0.22);
            for (let i=-2; i<=2; i++) for (const side of [-1,1]) {
                tendril(0,i*0.31,side*(0.85-i*i*0.08),i*0.31+0.1,0.1,0.11);
            }
        } else if (role === 'digestive') {
            for (let i=-2; i<=2; i++) oval(i*0.08,i*0.27,0.66,0.29,1+i*0.22,0.19);
        }
        oval(0,0,0.56,0.47,0.55,0.35);
        lobes(body.modules, (id,x,y,w,h) => oval(x,y,w,h,1.24,0.39+Math.sqrt(w*h)*0.5,id));
        for (const side of [-1,1]) {
            const links = side < 0 ? body.inputs : body.outputs;
            if (!links) continue;
            const flow = side < 0 ? 'input' : 'output';
            const bundles = Math.min(5,Math.ceil(Math.log2(1+links)));
            for (let i=0; i<bundles; i++) {
                const y = (i-(bundles-1)/2)*0.17;
                tendril(side*0.39,y*0.54,side*0.87,y,0.045,0.05,flow);
                const x = side*0.76;
                parts.push({points:[[x-0.075,y-0.078],[x+0.088,y],[x-0.075,y+0.078]],flow,tone:2,depth:0.37});
            }
        }
        const thickness = 0.84 + Math.min(0.44, Math.log2(1 + count) / 9);
        parts.forEach(p => { p.depth *= thickness; });
        return parts;
    }

    function organDesign(model, region, mix) {
        const body = organBody(model,region);
        if (!body) return design(mix.role,mix.total);
        if (!body.parts || body.role !== mix.role) {
            body.parts = design(mix.role,mix.total,body);
            body.role = mix.role;
        }
        return body.parts;
    }

    const accents = { input:'#43e5ff', output:'#ffb449' };
    function solid(THREE, parts, palette) {
        const vertices = [], colors = [];
        for (const {points, depth, tone, flow, center} of parts) {
            const color = new THREE.Color(accents[flow] || palette.membrane).multiplyScalar(tone);
            function triangle(a,b,c) {
                vertices.push(...a,...b,...c);
                for (let i=0; i<3; i++) colors.push(color.r,color.g,color.b);
            }
            // A closed lens for each lobe, with a tapered rim and a raised nucleus.
            const ring = (z,r) => points.map(([x,y]) => center
                ? [center[0]+(x-center[0])*r,center[1]+(y-center[1])*r,z] : [x,y,z]);
            const rings = center ? [ring(-depth,0.54),ring(-depth*0.62,1),ring(depth*0.62,1),ring(depth,0.54)]
                : [ring(-depth,1),ring(depth,1)];
            for (let i=0; i<points.length; i++) {
                const n = (i+1)%points.length;
                for (let j=1; j<rings.length; j++) {
                    const lower = rings[j-1], upper = rings[j];
                    triangle(lower[i],lower[n],upper[n]);
                    triangle(lower[i],upper[n],upper[i]);
                }
                if (i>0 && n) {
                    const front = rings[rings.length-1], back = rings[0];
                    triangle(front[0],front[i],front[n]);
                    triangle(back[0],back[n],back[i]);
                }
            }
        }
        const geometry = new THREE.BufferGeometry();
        geometry.setAttribute('position',new THREE.Float32BufferAttribute(vertices,3));
        geometry.setAttribute('color',new THREE.Float32BufferAttribute(colors,3));
        geometry.computeVertexNormals();
        geometry.computeBoundingSphere();
        const scale = 1 / geometry.boundingSphere.radius;
        return geometry.scale(scale,scale,scale);
    }

    function illustrate(ctx, parts, radius, palette, outline) {
        ctx.save();
        ctx.scale(radius,-radius);
        ctx.lineWidth = 0.014;
        ctx.lineJoin = 'round';
        const gradient = ctx.createLinearGradient(-0.6,0.8,0.3,-0.9);
        gradient.addColorStop(0,palette.rim);
        gradient.addColorStop(0.38,palette.membrane);
        gradient.addColorStop(1,palette.core);
        for (const part of parts) {
            ctx.beginPath();
            for (const [x,y] of part.points) ctx.lineTo(x,y);
            ctx.closePath();
            ctx.fillStyle = accents[part.flow] || (part.tone < 0.65 ? palette.core : part.tone > 1.45 ? palette.rim : gradient);
            ctx.strokeStyle = accents[part.flow] || palette.rim;
            if (!outline) ctx.fill();
            if (part.center || outline || part.points.length === 3) ctx.stroke();
        }
        ctx.restore();
    }
    Object.assign(S.kit, { shellDesign: design, organDesign, organBody, shellGeometry: solid, illustrateShell: illustrate });
})(window['MVOrganismScene']);
