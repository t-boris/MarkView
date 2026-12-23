/** Single-process implementation of the relay store contract. Protocol validation is shared
 * by Node, Workers and Vercel; durable deployments inject a shared atomic store.
 */
export class MemoryRelayStore {
    constructor({ ttl = 8 * 60 * 60 * 1000, pollTimeout = 20000, maxRooms = 1000, now = Date.now } = {}) {
        Object.assign(this, { ttl, pollTimeout, maxRooms, now });
        this.rooms = new Map(); this.queuedBytes = 0; this.records = 0;
        this.sweep = setInterval(() => {
            for (const room of this.rooms.values()) if (this.now() >= room.expires) this.remove(room);
        }, 30000);
        this.sweep.unref?.();
    }
    room(id) {
        const room = this.rooms.get(id);
        if (room && this.now() >= room.expires) { this.remove(room); return undefined; }
        return room;
    }
    remove(room) {
        this.rooms.delete(room.id);
        for (const box of Object.values(room.boxes)) this.release(box, { status: 410 });
    }
    /** Gives back a mailbox's share of the store limits and ends its long polls with `result`. */
    release(box, result) {
        this.queuedBytes -= box.bytes; this.records -= box.seen.size;
        for (const waiter of [...box.waiters]) waiter.finish(result);
    }
    /** The open room for an authenticated request, or the status that refuses it. */
    access(id, { role, authHash, session }) {
        const room = this.room(id);
        if (!room || room.revoked) return { refusal: { status: 410 } };
        if (room.auth[role] !== authHash) return { refusal: { status: 401 } };
        if (room.persistent && (!session || room.session !== session)) return { refusal: { status: 409, session: room.session } };
        return { room };
    }
    full(box, size) {
        return box.messages.length >= 256 || box.bytes + size > 16 * 1024 * 1024 ||
            this.queuedBytes + size > 64 * 1024 * 1024 || this.records >= 100000;
    }
    async register(id, homeHash, workHash, persistent = false) {
        const old = this.room(id);
        if (old?.revoked) return { status: 410 };
        if (old) return { status: old.auth.home === homeHash && old.auth.work === workHash ? 200 : 409 };
        if (this.rooms.size >= this.maxRooms) return { status: 503 };
        const box = () => ({ sequence: 0, messages: [], bytes: 0, seen: new Map(), waiters: new Set(), consumer: null });
        this.rooms.set(id, { id, persistent, session: null, resets: new Set(), expires: persistent ? Infinity : this.now() + this.ttl, auth: { home: homeHash, work: workHash }, boxes: { home: box(), work: box() } });
        return { status: 201 };
    }
    async append(id, role, authHash, message, session) {
        const { room, refusal } = this.access(id, { role, authHash, session });
        if (refusal) return refusal;
        const box = room.boxes[role === 'home' ? 'work' : 'home'];
        const old = box.seen.get(message.id);
        if (old) return { status: old.hash === message.hash ? 200 : 409, seq: old.seq };
        if (this.full(box, message.body.length)) return { status: 429 };
        const seq = ++box.sequence;
        box.messages.push({ seq, body: message.body }); box.bytes += message.body.length;
        this.queuedBytes += message.body.length; this.records++;
        box.seen.set(message.id, { seq, hash: message.hash });
        for (const waiter of [...box.waiters]) waiter.finish(this.read(room.id, waiter.reader));
        return { status: 200, seq };
    }
    /** `reader` is who reads and from where: { role, authHash, after, consumer, session }. */
    read(id, reader) {
        const { room, refusal } = this.access(id, reader);
        if (refusal) return refusal;
        const { role, after, consumer } = reader;
        const box = room.boxes[role];
        if (after > box.sequence) return { status: 400 };
        if (box.consumer && box.consumer !== consumer) return { status: 409 };
        box.consumer = consumer;
        while (box.messages.length && box.messages[0].seq <= after) {
            const size = box.messages.shift().body.length;
            box.bytes -= size; this.queuedBytes -= size;
        }
        const messages = []; let bytes = 0;
        for (const message of box.messages) {
            if (messages.length >= 8 || bytes + message.body.length > 3 * 1024 * 1024) break;
            messages.push(message); bytes += message.body.length;
        }
        return { status: 200, messages };
    }
    async receive(id, reader, signal) {
        const initial = this.read(id, reader);
        if (initial.status !== 200 || initial.messages.length) return initial;
        const box = this.room(id)?.boxes[reader.role];
        if (!box) return { status: 410 };
        if (box.waiters.size >= 16) return { status: 429 };
        return new Promise(resolve => {
            const waiter = { reader, finish: result => {
                clearTimeout(timer); signal?.removeEventListener('abort', abort);
                box.waiters.delete(waiter); resolve(result);
            } };
            const abort = () => waiter.finish({ status: 499 });
            const timer = setTimeout(() => waiter.finish(this.read(id, reader)), this.pollTimeout);
            box.waiters.add(waiter);
            signal?.addEventListener('abort', abort, { once: true });
            if (signal?.aborted) abort();
        });
    }
    async revoke(id, authHash) {
        const room = this.room(id);
        if (!room || room.revoked) return { status: 410 };
        if (room.auth.home !== authHash && !(room.persistent && room.auth.work === authHash)) return { status: 401 };
        if (room.persistent) {
            // Retain only authentication tombstones: a revoked saved code cannot register again.
            for (const box of Object.values(room.boxes)) {
                this.release(box, { status: 410 });
                box.messages = []; box.seen.clear(); box.bytes = 0;
            }
            room.revoked = true; room.resets.clear();
        } else { this.remove(room); }
        return { status: 200 };
    }
    async session(id, role, hash, next) {
        const room = this.room(id);
        if (!room || room.revoked) return { status: 410 };
        if (room.auth[role] !== hash) return { status: 401 };
        if (!room.persistent) return { status: 400 };
        if (next && room.session !== next) {
            if (room.resets.has(next)) return { status: 409, session: room.session };
            this.startSession(room, next);
        }
        return { status: 200, session: room.session };
    }
    /** A new session starts with empty mailboxes; the last 256 session ids cannot be used again. */
    startSession(room, next) {
        room.resets.add(next);
        if (room.resets.size > 256) room.resets.delete(room.resets.values().next().value);
        room.session = next;
        for (const box of Object.values(room.boxes)) {
            this.release(box, { status: 409, session: next });
            box.sequence = 0; box.messages = []; box.bytes = 0; box.seen.clear(); box.consumer = null;
        }
    }
    close() { clearInterval(this.sweep); for (const room of [...this.rooms.values()]) this.remove(room); }
}
