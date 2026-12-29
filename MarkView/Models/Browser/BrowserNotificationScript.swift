import Foundation

/// The page side of a tab's notifications (BUG-190). WebKit gives a page `Notification`, asks the embedding app for the permission
/// through an interface that is not public, and answers "denied" when the app says nothing; it has no public way to show a page's
/// notification either. So the tab gives its pages MarkView's own `Notification`, which asks the tab (`BrowserNotifications`):
/// the permission is read synchronously through the tab's prompt channel, a request and a notification go through the
/// `markviewNotifications` handler, and what the person did with a notification comes back through `__mvNotificationEvent`.
/// The script runs in the page's world, so a page can call all of this itself; the tab decides by the origin WebKit reports,
/// never by what the page says, and a page can reach only its own notifications.
enum BrowserNotificationScript {
    /// The start of a `prompt` that asks the tab for the page's permission; `token` is the tab's own.
    static func channel(token: String) -> String { "__mv_notify_\(token):" }

    static func source(token: String) -> String {
        template.replacingOccurrences(of: "__MV_NOTIFY_CHANNEL__", with: channel(token: token))
    }

    private static let template = #"""
    (function () {
      if (window.__mvNotificationEvent || typeof window.Notification !== 'function') return;
      var handler = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.markviewNotifications;
      if (!handler) return;
      var CHANNEL = '__MV_NOTIFY_CHANNEL__';
      var TYPES = ['click', 'show', 'close', 'error'];
      var nativePrompt = window.prompt;
      var run = Date.now().toString(36) + Math.random().toString(36).slice(2, 10);
      var counter = 0;
      var live = {};
      var slots = new WeakMap();

      function permission() {
        var answer = null;
        try { answer = nativePrompt.call(window, CHANNEL + 'permission', ''); } catch (e) {}
        return answer === 'granted' || answer === 'denied' ? answer : 'default';
      }
      function post(body) {
        try { return handler.postMessage(body); } catch (e) { return Promise.reject(e); }
      }
      function text(value, fallback) { return value === undefined || value === null ? fallback : String(value); }
      function later(work) { Promise.resolve().then(work); }
      function fire(target, type) { target.dispatchEvent(new Event(type)); }
      function show(id, title, options) {
        return post({ kind: 'show', id: id, title: String(title), body: text(options.body, ''), tag: text(options.tag, ''),
                      silent: options.silent === true });
      }

      class Notification extends EventTarget {
        constructor(title, options) {
          if (arguments.length < 1) {
            throw new TypeError("Failed to construct 'Notification': 1 argument required, but only 0 present.");
          }
          super();
          options = options === undefined || options === null ? {} : options;
          var self = this;
          var slot = { id: run + '-' + (++counter), on: {}, closed: false };
          slots.set(this, slot);
          var fields = {
            title: String(title), body: text(options.body, ''), tag: text(options.tag, ''), lang: text(options.lang, ''),
            dir: text(options.dir, 'auto'), icon: text(options.icon, ''), image: text(options.image, ''),
            badge: text(options.badge, ''), data: options.data === undefined ? null : options.data,
            silent: options.silent === undefined ? null : options.silent,
            requireInteraction: options.requireInteraction === true, renotify: options.renotify === true,
            timestamp: typeof options.timestamp === 'number' ? options.timestamp : Date.now(),
            actions: Object.freeze([]), vibrate: Object.freeze([])
          };
          Object.keys(fields).forEach(function (key) {
            Object.defineProperty(self, key, { value: fields[key], enumerable: true });
          });
          TYPES.forEach(function (type) {
            self.addEventListener(type, function (event) {
              var on = slot.on[type];
              if (typeof on === 'function') on.call(self, event);
            });
          });
          if (permission() !== 'granted') {
            later(function () { fire(self, 'error'); });
            return;
          }
          live[slot.id] = this;
          show(slot.id, title, options).then(function (shown) {
            if (shown !== true) {
              delete live[slot.id];
              fire(self, 'error');
            } else if (slot.closed) {
              // Closed by the page before macOS had shown it: take it back now.
              post({ kind: 'close', id: slot.id }).catch(function () {});
            } else {
              fire(self, 'show');
            }
          }, function () {
            delete live[slot.id];
            fire(self, 'error');
          });
        }

        close() {
          var slot = slots.get(this);
          if (!slot || slot.closed) return;
          slot.closed = true;
          if (!live[slot.id]) return;
          delete live[slot.id];
          post({ kind: 'close', id: slot.id }).catch(function () {});
          var self = this;
          later(function () { fire(self, 'close'); });
        }

        static get permission() { return permission(); }
        static get maxActions() { return 0; }

        static requestPermission(callback) {
          return post({ kind: 'request' }).then(permission, permission).then(function (state) {
            if (typeof callback === 'function') callback(state);
            return state;
          });
        }
      }

      TYPES.forEach(function (type) {
        Object.defineProperty(Notification.prototype, 'on' + type, {
          get: function () { var slot = slots.get(this); return (slot && slot.on[type]) || null; },
          set: function (value) { var slot = slots.get(this); if (slot) slot.on[type] = typeof value === 'function' ? value : null; },
          enumerable: true, configurable: true
        });
      });
      Object.defineProperty(window, 'Notification', { value: Notification, writable: true, configurable: true });

      // What the person did with a notification on show: 'click', and 'close' once it is gone.
      Object.defineProperty(window, '__mvNotificationEvent', {
        value: function (id, type) {
          var target = live[id];
          if (!target || TYPES.indexOf(type) < 0) return false;
          if (type === 'close') {
            slots.get(target).closed = true;
            delete live[id];
          }
          fire(target, type);
          return true;
        }
      });

      // A page that asks through the Permissions interface gets the same answer.
      if (window.Permissions && Permissions.prototype.query) {
        var nativeQuery = Permissions.prototype.query;
        Permissions.prototype.query = function (descriptor) {
          if (!descriptor || descriptor.name !== 'notifications') return nativeQuery.apply(this, arguments);
          var status = new EventTarget();
          Object.defineProperty(status, 'name', { value: 'notifications', enumerable: true });
          Object.defineProperty(status, 'state', {
            get: function () { var state = permission(); return state === 'default' ? 'prompt' : state; },
            enumerable: true
          });
          status.onchange = null;
          return Promise.resolve(status);
        };
      }

      // A page that shows its notification through its service worker's registration, as pages written for phones do.
      if (window.ServiceWorkerRegistration) {
        ServiceWorkerRegistration.prototype.showNotification = function (title, options) {
          if (arguments.length < 1) return Promise.reject(new TypeError('A title is required.'));
          if (permission() !== 'granted') {
            return Promise.reject(new TypeError('No notification permission has been granted for this origin.'));
          }
          options = options === undefined || options === null ? {} : options;
          return show(run + '-' + (++counter), title, options).then(function (shown) {
            if (shown !== true) throw new TypeError('The notification could not be shown.');
          });
        };
      }
    })();
    """#
}
