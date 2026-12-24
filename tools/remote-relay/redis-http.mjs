const unavailable = () => Object.assign(new Error('The relay store is unavailable.'), { status: 503 });

function deferred() {
    let resolve, reject;
    const promise = new Promise((accept, decline) => { resolve = accept; reject = decline; });
    return { promise, resolve, reject };
}

/** Takes the whole lines off `buffer`, hands on the payload of each `data:` line and returns the unfinished rest. */
function takeEvents(buffer, onEvent) {
    let end;
    while ((end = buffer.indexOf('\n')) !== -1) {
        const line = buffer.slice(0, end).trim(); buffer = buffer.slice(end + 1);
        if (line.startsWith('data:')) onEvent(line.slice(5).trim());
    }
    return buffer;
}

/** Reads a server-sent event stream to its end. A line longer than 64 KiB is not a notification. */
async function readEvents(stream, onEvent) {
    const reader = stream.getReader(), decoder = new TextDecoder();
    let buffer = '';
    try {
        while (true) {
            const { value, done } = await reader.read();
            if (done) break;
            buffer += decoder.decode(value, { stream: true });
            if (buffer.length > 65536) throw unavailable();
            buffer = takeEvents(buffer, onEvent);
        }
    } finally {
        // Cancelling only frees the connection; on a stream that already failed it rejects with the
        // failure that is being thrown here, so there is nothing more to report.
        await reader.cancel().catch(() => undefined);
    }
}

/** Upstash-compatible HTTPS Redis client. Credentials stay in server-side environment variables.
 * Pub/Sub wakes long polls without continuous Redis polling, WebSockets or a permanent process.
 */
export class RedisHTTP {
    constructor({ url, token, fetch: request = globalThis.fetch }) {
        const endpoint = new URL(url);
        if (endpoint.protocol !== 'https:' || endpoint.username || endpoint.password || endpoint.search || endpoint.hash || !token) throw unavailable();
        this.url = url.replace(/\/$/, ''); this.token = token; this.request = request;
    }
    async command(command) {
        try {
            const response = await this.request(this.url, { method: 'POST',
                headers: { Authorization: 'Bearer ' + this.token, 'Content-Type': 'application/json' },
                body: JSON.stringify(command), signal: AbortSignal.timeout(10000), redirect: 'error' });
            if (!response.ok) throw unavailable();
            const value = await response.json();
            if (value.error || value.result === undefined) throw unavailable();
            return value.result;
        } catch { throw unavailable(); }
    }
    async subscribe(channel, timeout, signal) {
        const controller = new AbortController();
        const abort = () => controller.abort();
        signal?.addEventListener('abort', abort, { once: true });
        const timer = setTimeout(abort, timeout);
        const ready = deferred(), changed = deferred();
        let acknowledged = false;
        const close = () => { clearTimeout(timer); clearTimeout(readyTimer); signal?.removeEventListener('abort', abort); controller.abort(); };
        const readyTimer = setTimeout(() => { ready.reject(unavailable()); abort(); }, 5000);
        if (signal?.aborted) abort();
        const onEvent = event => {
            if (event.startsWith('subscribe,')) { acknowledged = true; clearTimeout(readyTimer); ready.resolve(); }
            else if (event.startsWith('message,')) changed.resolve();
        };
        const listen = async () => {
            await readEvents(await this.openStream(channel, controller.signal), onEvent);
            if (!acknowledged) throw unavailable();
        };
        listen().catch(() => {
            // After the acknowledgement a broken stream only ends the wait: `finally` wakes the long poll,
            // which reads the store again. Before it, the subscription itself has failed.
            if (!acknowledged) ready.reject(unavailable());
        }).finally(() => { changed.resolve(); close(); });
        try { await ready.promise; return { changed: changed.promise, close }; }
        catch { close(); throw unavailable(); }
    }
    async openStream(channel, signal) {
        const response = await this.request(this.url + '/subscribe/' + encodeURIComponent(channel), {
            method: 'POST', headers: { Authorization: 'Bearer ' + this.token, Accept: 'text/event-stream' },
            signal, redirect: 'error' });
        if (!response.ok || !response.body) throw unavailable();
        return response.body;
    }
}
