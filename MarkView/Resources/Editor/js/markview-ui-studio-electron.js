// UI Studio page runtime: the Electron preload bridge (REQ-016).
(function (A, config) {
  'use strict';
  if (!A.ready) return;   // no configuration, already installed, or no bridge to MarkView (the first part returned early)
  const { ask, channels, connect, deliver, report, send } = A;

  // MARK: Electron preload bridge (REQ-016)

  // An Electron renderer runs here as a web page: its preload never runs, so the globals it exposes with
  // `contextBridge.exposeInMainWorld` would not exist. Each is a simulated bridge instead, a Proxy of any shape. A call
  // `window.<global>.<a>.<b>(...args)` is the request `<verb> http://electron.ipc/<global>/<a>/<b>[/<argument>…]` to MarkView,
  // answered by the simulated environment like any other API, and prepared when nothing answers it yet:
  // - the verb follows the method's first word: get, list, load, fetch, read, find, query, is, has, can → GET; delete,
  //   remove, clear → DELETE; update, patch → PATCH; save, set, put, reset, import → PUT; any other → POST. For
  //   `invoke(channel, …)`, `send` and `sendSync` it follows the channel's last part (`settings:get-document` → GET);
  // - string (up to 256 characters), number and boolean arguments are path segments, in order; undefined, null and empty
  //   strings are left out. One object, array or longer string is the JSON body; several are a JSON array;
  // - the header `x-markview-ipc-args` carries every argument as JSON, redacted and at most 4 KB, for the preparation;
  // - the call returns the promise of the answer's parsed JSON (undefined when it is empty); a status of 400 or more
  //   rejects it with the answer's message.
  // A call with a function argument subscribes: the callback gets what the simulated channel at the same address pushes,
  // and the call returns its unsubscribe function at once; `on`, `once` and `addListener` with a channel all listen at
  // `…/on/<channel>`. `off` and `remove…Listener(s)` unsubscribe. Reading a property
  // gives the bridge below it, never a value (`then` is undefined, so awaiting it does not hang).
  // `call`, `apply` and `bind` of a method are the function's own when they are given the method's owner: compilers turn
  // `api.orders.list?.(...args)` into `list.call.apply(list, [api.orders].concat(args))`. Otherwise they are the bridge's
  // methods of that name (`api.theme.apply('dark')`).
  if (!config.electron) return;

  var IPC_ORIGIN = 'http://electron.ipc';
  var IPC_ARGS_HEADER = 'x-markview-ipc-args';
  var IPC_MAX_ARGS = 4096;
  var IPC_MAX_SEGMENT = 256;
  var IPC_CHANNEL_CALLS = { invoke: 1, send: 1, sendSync: 1, sendTo: 1, sendToHost: 1 };
  var IPC_UNSUBSCRIBE = /^(off|remove\w*Listeners?)$/;
  var IPC_UNSUBSCRIBE_CALLBACK = /^(unsubscribe|unlisten|unwatch)/i;
  // `ipcRenderer.on('chan', cb)` and its once and add… forms listen to the same channel.
  var IPC_LISTEN = /^(on|once|addListener|addEventListener|prependListener|prependOnceListener)$/;
  var IPC_NOT_CALLS = { then: 1, toJSON: 1, $$typeof: 1, nodeType: 1, asymmetricMatch: 1, '@@__IMMUTABLE_ITERABLE__@@': 1,
    '@@__IMMUTABLE_RECORD__@@': 1 };
  var IPC_FUNCTION_CALLS = { call: 1, apply: 1, bind: 1 };
  var ipcVerbs = Object.create(null);
  [['GET', 'get list load fetch read find query is has can'], ['DELETE', 'delete remove clear'], ['PATCH', 'update patch'],
    ['PUT', 'save set put reset import']].forEach(function (group) {
    group[1].split(' ').forEach(function (word) { ipcVerbs[word] = group[0]; });
  });
  var ipcRedaction = config.redaction || {};
  var ipcFields = (ipcRedaction.fields || []).map(function (field) { return String(field).toLowerCase().replace(/[_-]/g, ''); })
    .filter(function (field) { return field; });
  var ipcPatterns = (ipcRedaction.patterns || []).map(function (pattern) {
    try { return new RegExp(pattern, 'g'); } catch (error) { return null; }
  }).filter(function (pattern) { return pattern; });
  var ipcEncoder = new TextEncoder();
  var ipcSubscriptions = [];
  var ipcBridges = Object.create(null);

  // MARK: Addresses and arguments

  // The same rule as StudioIPC.verb(of:) in Swift, which the application map uses.
  function ipcVerb(name) {
    var action = String(name).split(/[:/.]/).pop();
    var word = /^[^A-Za-z0-9]*([A-Za-z][a-z0-9]*)/.exec(action);
    return (word && ipcVerbs[word[1].toLowerCase()]) || 'POST';
  }
  function ipcScalar(value) {
    var type = typeof value;
    return (type === 'string' && value !== '' && value.length <= IPC_MAX_SEGMENT) || type === 'number' || type === 'boolean'
      || type === 'bigint';
  }
  // Foundation decodes %2F in a path, so a slash inside an argument is encoded twice and stays one segment.
  function ipcSegment(value) {
    var text = encodeURIComponent(String(value)).replace(/%2F/gi, '%252F');
    return text === '.' || text === '..' ? text.replace(/\./g, '%2E') : text;
  }
  function ipcAddress(path, args) {
    var segments = path.map(ipcSegment);
    args.forEach(function (arg) { if (ipcScalar(arg)) segments.push(ipcSegment(arg)); });
    return IPC_ORIGIN + '/' + segments.join('/');
  }
  function ipcConfidential(name) {
    var key = String(name).toLowerCase().replace(/[_-]/g, '');
    return ipcFields.some(function (field) { return key.indexOf(field) >= 0; });
  }
  function ipcPlainScalar(value) {
    if (typeof value === 'function') return '[function]';
    if (value === undefined || typeof value === 'symbol') return null;
    if (typeof value === 'bigint') return String(value);
    if (typeof value === 'string') {
      return ipcPatterns.reduce(function (text, pattern) { return text.replace(pattern, '[redacted]'); }, value);
    }
    return value;
  }
  function ipcPlainContainer(value, depth, seen) {
    if (Array.isArray(value)) return value.slice(0, 200).map(function (item) { return ipcPlain(item, depth + 1, seen); });
    if (value instanceof Date) return isNaN(value.getTime()) ? null : value.toISOString();
    var out = {};
    Object.keys(value).slice(0, 200).forEach(function (key) {
      out[key] = ipcConfidential(key) && value[key] != null ? '[redacted]' : ipcPlain(value[key], depth + 1, seen);
    });
    return out;
  }
  // The arguments as plain JSON values for the header: confidential fields and credential shapes redacted, functions named.
  function ipcPlain(value, depth, seen) {
    if (value === null || typeof value !== 'object') return ipcPlainScalar(value);
    if (depth > 8 || seen.indexOf(value) >= 0) return '[…]';
    seen.push(value);
    var out;
    try { out = ipcPlainContainer(value, depth, seen); } catch (error) { out = '[unreadable]'; }
    seen.pop();
    return out;
  }
  function ipcArgsHeader(args) {
    var text = JSON.stringify(args.map(function (arg) { return ipcPlain(arg, 0, []); }));
    if (ipcEncoder.encode(text).length <= IPC_MAX_ARGS) return text;
    var cut = text.slice(0, IPC_MAX_ARGS - 3);
    while (cut && ipcEncoder.encode(cut).length > IPC_MAX_ARGS - 3) cut = cut.slice(0, Math.floor(cut.length * 0.9));
    return cut + '…';
  }

  // MARK: Calls

  function ipcError(label, message) {
    return new Error("Error invoking remote method '" + label + "': Error: " + message);
  }
  // A text that is not JSON is the value itself.
  function ipcParsed(text) {
    try { return JSON.parse(text); } catch (error) { return text; }
  }
  // The message a failed answer carries, or ''.
  function ipcFailureMessage(value) {
    if (typeof value === 'string') return value;
    if (!value || typeof value !== 'object') return '';
    if (typeof value.message === 'string') return value.message;
    if (typeof value.error === 'string') return value.error;
    if (value.error && typeof value.error.message === 'string') return value.error.message;
    return '';
  }
  function ipcAnswer(reply, label) {
    var status = reply.status | 0;
    var text = reply.body == null ? '' : String(reply.body);
    var value;
    if (text !== '' && status !== 204 && status !== 205) value = ipcParsed(text);
    if (status < 400) return value;
    throw ipcError(label, ipcFailureMessage(value) || 'the simulated main process answered ' + status);
  }
  // The arguments that travel in the body: what is neither a path segment nor left out.
  function ipcBodyValue(arg) {
    if (arg === undefined || arg === null || arg === '') return false;
    return !ipcScalar(arg) && typeof arg !== 'function' && typeof arg !== 'symbol';
  }
  function ipcAsk(request, label) {
    return ask(request).then(function (reply) {
      // The bridge has no real main process to pass a call to.
      if (reply.action !== 'respond') throw ipcError(label, 'MarkView UI Studio did not simulate ' + request.url);
      return deliver(reply).then(function () { return ipcAnswer(reply, label); });
    }, function (error) {
      throw ipcError(label, (error && error.message) || String(error));
    });
  }
  function ipcRequest(path, args) {
    var name = path[path.length - 1];
    var channel = IPC_CHANNEL_CALLS[name] === 1 && typeof args[0] === 'string' ? args[0] : null;
    var label = channel || path.join('.');
    var values = args.filter(ipcBodyValue);
    var body = null;
    try {
      if (values.length) body = JSON.stringify(values.length === 1 ? values[0] : values);
    } catch (error) {
      return Promise.reject(ipcError(label, 'An object could not be cloned.'));
    }
    var headers = {};
    if (body != null) headers['content-type'] = 'application/json';
    headers[IPC_ARGS_HEADER] = ipcArgsHeader(args);
    return ipcAsk({ method: ipcVerb(channel || name), url: ipcAddress(path, args), headers: headers, body: body, transport: 'ipc' }, label);
  }

  // MARK: Subscriptions

  function ipcStop(entry) {
    var index = ipcSubscriptions.indexOf(entry);
    if (index >= 0) ipcSubscriptions.splice(index, 1);
    var state = entry.state;
    if (state.readyState === state.closedState) return;
    var open = state.readyState === 1;
    state.readyState = state.closedState;
    delete channels[state.id];
    if (open) send({ kind: 'channel', action: 'close', id: state.id }).catch(function () {});
  }
  // What a pushed message gives the callback: '' is no value, and a text is parsed when it is JSON.
  function ipcPushed(data) {
    if (typeof data !== 'string') return data;
    return data === '' ? undefined : ipcParsed(data);
  }
  // A callback listens to the simulated channel at the call's address. An `ipcRenderer` listener gets the event first,
  // like Electron's; a bridge method's callback gets the value only. An error the callback throws surfaces as the page's.
  function ipcSubscribe(path, args, callback) {
    var name = path[path.length - 1];
    var entry = { parent: path.slice(0, -1).join('.'), scalars: args.filter(ipcScalar).map(String), callback: callback, state: null };
    var withEvent = path.indexOf('ipcRenderer') >= 0;
    var once = /^(once|prependOnce)/.test(name);
    var address = IPC_LISTEN.test(name) && typeof args[0] === 'string' ? path.slice(0, -1).concat('on') : path;
    var target = new EventTarget();
    target.onmessage = function (event) {
      var value = ipcPushed(event.data);
      if (once) ipcStop(entry);
      if (withEvent) callback.call(null, { sender: null, senderId: 0, ports: [] }, value); else callback.call(null, value);
    };
    entry.state = connect(target, ipcAddress(address, args), [], 'ipc');
    ipcSubscriptions.push(entry);
    return function unsubscribe() { ipcStop(entry); };
  }
  function ipcUnsubscribe(path, args) {
    var parent = path.slice(0, -1).join('.');
    var callback = args.filter(function (arg) { return typeof arg === 'function'; })[0];
    var scalars = args.filter(ipcScalar).map(String);
    ipcSubscriptions.slice().forEach(function (entry) {
      if (entry.parent !== parent || (callback && entry.callback !== callback)) return;
      if (scalars.some(function (scalar, index) { return entry.scalars[index] !== scalar; })) return;
      ipcStop(entry);
    });
    return undefined;
  }

  // MARK: The bridge

  function ipcCall(path, args) {
    var name = path[path.length - 1];
    var callback = args.filter(function (arg) { return typeof arg === 'function'; })[0];
    if (IPC_UNSUBSCRIBE.test(name) || (callback && IPC_UNSUBSCRIBE_CALLBACK.test(name))) return ipcUnsubscribe(path, args);
    if (callback) return ipcSubscribe(path, args, callback);
    if (name === 'sendSync') {
      // A synchronous answer cannot wait for MarkView.
      report('electron', 'window.' + path.join('.') + '(' + (typeof args[0] === 'string' ? JSON.stringify(args[0]) : '') + ')');
      return undefined;
    }
    return ipcRequest(path, args);
  }
  function ipcOwnCall(path, args) {
    if (path.length < 2 || IPC_FUNCTION_CALLS[path[path.length - 1]] !== 1 || !args.length) return false;
    var owner = path.length === 2 ? window : ipcBridge(path.slice(0, -2));
    return args[0] === owner || (args[0] == null && args.length > 1);
  }
  function ipcBridge(path) {
    var id = path.join('\u0000');
    if (ipcBridges[id]) return ipcBridges[id];
    var bridge = new Proxy(function () {}, {
      get: function (_, key) {
        if (key === Symbol.toPrimitive) return function () { return ''; };
        if (key === Symbol.iterator) return function* () {};
        if (typeof key === 'symbol' || IPC_NOT_CALLS[key] === 1) return undefined;
        if (key === 'toString' || key === 'valueOf') return function () { return ''; };
        return ipcBridge(path.concat(String(key)));
      },
      apply: function (_, self, args) {
        if (ipcOwnCall(path, args)) return Reflect.apply(Function.prototype[path[path.length - 1]], ipcBridge(path.slice(0, -1)), args);
        return ipcCall(path, Array.prototype.slice.call(args));
      }
    });
    ipcBridges[id] = bridge;
    return bridge;
  }

  var names = config.electronGlobals && config.electronGlobals.length ? config.electronGlobals
    : ['electron', 'api', 'ipcRenderer', 'electronAPI', 'bridge', 'desktop'];
  names.forEach(function (name) { if (/^[A-Za-z_$][\w$]*$/.test(name) && !(name in window)) window[name] = ipcBridge([name]); });
})(window.__markviewStudioParts, __MARKVIEW_STUDIO_CONFIG__);
