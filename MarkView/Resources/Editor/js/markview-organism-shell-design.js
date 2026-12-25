// One anatomical drawing for WebGL, canvas and the project book. Local +Y is up.
(function (S) {
    'use strict';

    // Index each immutable snapshot once. The two ends of a channel inside the same
    // organ cancel out. External exchanges can have several sites in one organ.
    const snapshots = new WeakMap();
    function index(model) {
        const modules = new Map((model.modules || []).map(m => [m.id, m]));
        const files = new Map((model.files || []).map(f => [f.id, f]));
        const organs = new Map(), owners = new Map();
        for (const group of model.anatomy?.organGroups || []) {
            const modMembers = (group.moduleIds || []).map(id => modules.get(id)).filter(Boolean);
            const members = modMembers.length ? modMembers : (group.fileIds || []).map(id => files.get(id)).filter(Boolean);
            const body = { modules: members, inputs: 0, outputs: 0 };
            organs.set(group.id, body);
            for (const id of group.moduleIds || []) owners.set(id, body);
            for (const id of group.fileIds || []) owners.set(id, body);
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
        /** @type {Array<{points:number[][], tone:number, depth?:number, member?:string, center?:number[], flow?:string, spine?:any[]}>} */
        const parts = [];
        function oval(x,y,w,h,tone,depth,member = '') {
            const points = Array.from({length: member ? 10 : 20}, (_,i) => {
                const angle = 2*Math.PI*i/(member ? 10 : 20);
                return [x+w*Math.cos(angle), y+h*Math.sin(angle)];
            });
            parts.push({points, tone, depth, center:[x,y], member});
        }
        function tendril(x,y,a,b,width,sweep,flow = '') {
            const spine = [], left = [], right = [];
            for (let i=0; i<=14; i++) {
                const t = i/14, angle = t*2*Math.PI;
                const bend = sweep*Math.sin(angle), slope = sweep*2*Math.PI*Math.cos(angle);
                const x0 = x+(a-x)*t-(b-y)*bend, y0 = y+(b-y)*t+(a-x)*bend;
                const u = (a-x)-(b-y)*slope, v = (b-y)+(a-x)*slope;
                const r = width*(1.1-t*0.78), dx = -v*r/Math.hypot(u,v), dy = u*r/Math.hypot(u,v);
                left.push([x0+dx,y0+dy]);
                right.push([x0-dx,y0-dy]);
                spine.push({x:x0,y:y0,dx,dy,r});
            }
            parts.push({points:right.concat(left.reverse()),spine,tone:1.35,flow});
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
                tendril(side*0.38,y*0.54,side*0.82,y,0.048,0.05,flow);
                const x = side*0.82;
                parts.push({points:[[x-0.075,y-0.078],[x+0.088,y],[x-0.075,y+0.078]],flow,tone:1.5,depth:0.018});
            }
        }
        const thickness = 0.84 + Math.min(0.44, Math.log2(1 + count) / 9);
        parts.forEach(p => { if (p.center) p.depth *= thickness; });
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
        const vertices = [], colors = [], indices = [];

        // Join adjacent contours with shared vertices so lighting stays continuous
        // around the bends. Caps close both ends for free camera rotation.
        function surface(rings, color) {
            const offset = vertices.length/3, n = rings[0].length;
            for (const ring of rings) {
                for (const [x,y,z,light] of ring) {
                    vertices.push(x,y,z);
                    colors.push(color.r*light,color.g*light,color.b*light);
                }
            }
            for (let j=1; j<rings.length; j++) {
                const base = offset+(j-1)*n;
                for (let i=0; i<n; i++) {
                    const a = base+i, b = base+(i+1)%n;
                    indices.push(a,b,b+n,a,b+n,a+n);
                }
            }
            const top = offset+(rings.length-1)*n;
            for (let i=1; i<n-1; i++) {
                indices.push(offset,offset+i+1,offset+i,top,top+i,top+i+1);
            }
        }
        for (const {points, depth, tone, flow, center, spine, member} of parts) {
            const color = new THREE.Color(accents[flow] || palette.membrane).multiplyScalar(tone);
            if (spine) {
                const rings = spine.map(({x,y,dx,dy,r},i) => Array.from({length:6}, (_,k) => {
                    const angle = k*Math.PI/3, c = Math.cos(angle);
                    return [x+dx*c,y+dy*c,r*Math.sin(angle)+(flow ? 0.25 : 0),0.7+i/spine.length];
                }));
                surface(rings,color);
            } else if (center) {
                const ring = (height,scale,light) => points.map(([x,y]) =>
                    [center[0]+(x-center[0])*scale,center[1]+(y-center[1])*scale,height*depth,light]);
                surface([ring(-1,0.24,1.6),ring(-0.9,0.75,1),ring(-0.64,0.98,0.56),
                    ring(0,1,1.3),ring(0.64,0.98,0.56),ring(0.9,0.75,1),ring(1,0.24,member ? 2 : 1.4)],color);
            } else {
                surface([0.25-depth,0.25+depth].map(h=>points.map(([x,y])=>[x,y,h,1])),color);
            }
        }
        const geometry = new THREE.BufferGeometry();
        geometry.setAttribute('position',new THREE.Float32BufferAttribute(vertices,3));
        geometry.setAttribute('color',new THREE.Float32BufferAttribute(colors,3));
        geometry.setIndex(indices);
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
