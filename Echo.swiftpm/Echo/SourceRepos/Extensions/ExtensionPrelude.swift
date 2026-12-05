import Foundation

/// JavaScript that gives extensions the host API they were written for
/// (http, fetch, storage, credentials, utils, matching, file, URL, timers).
/// Every call reaches Echo through one function, `__echoHost(name, argumentsJSON)`,
/// answered by `ExtensionRuntime`. Nothing here reaches the device by itself.
enum ExtensionPrelude {
    static let source = #"""
(function (global) {
  "use strict";

  function host(name, args) {
    var out = global.__echoHost(name, JSON.stringify(args === undefined ? [] : args));
    if (out === undefined || out === null || out === "") return null;
    return JSON.parse(out);
  }

  function describe(values) {
    return Array.prototype.map.call(values, function (value) {
      if (value instanceof Error) return value.message;
      if (value !== null && typeof value === "object") {
        try { return JSON.stringify(value); } catch (e) { return String(value); }
      }
      return String(value);
    }).join(" ");
  }


          // session@1
        function createSession(tokenProvider) {
            return {
                id: 'session_' + Math.random().toString(36).substr(2, 9),
                expiresAt: Date.now() + 3600000,
                isValid: function() { return Date.now() < this.expiresAt; },
                refresh: function() { return createSignedSessionV1(tokenProvider); }
            };
        }

        // sessionGrant@1
        function grantSession(scope) {
            return {
                id: 'grant_' + Math.random().toString(36).substr(2, 9),
                scope: scope,
                expiresAt: Date.now() + 3600000,
                isValid: function() { return Date.now() < this.expiresAt; }
            };
        }

        // preparedContext@1
        function prepareContext(trackID, provider) {
            return {
                trackID: trackID,
                streamURL: 'https://stream.provider.com/' + trackID,
                headers: {'Authorization': 'Bearer token'},
                bitrate: 320
            };
        }

        // deferredPreview@1
        function generatePreview(trackID) {
            return 'https://preview.provider.com/' + trackID + '.m4a';
        }

        // downloadSegments@1
        function downloadSegments(streamURL, count, duration) {
            var segments = [];
            for (var i = 0; i < count; i++) {
                segments.push('https://segments.provider.com/' + i + '.m4a');
            }
            return segments;
        }

  // ---------------------------------------------------------------- base64

  var B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

  function bytesToBase64(bytes) {
    var out = "", i;
    for (i = 0; i + 2 < bytes.length; i += 3) {
      var n = (bytes[i] << 16) | (bytes[i + 1] << 8) | bytes[i + 2];
      out += B64[(n >> 18) & 63] + B64[(n >> 12) & 63] + B64[(n >> 6) & 63] + B64[n & 63];
    }
    if (i < bytes.length) {
      var rest = bytes.length - i;
      var m = (bytes[i] << 16) | (rest > 1 ? bytes[i + 1] << 8 : 0);
      out += B64[(m >> 18) & 63] + B64[(m >> 12) & 63] + (rest > 1 ? B64[(m >> 6) & 63] : "=") + "=";
    }
    return out;
  }

  function base64ToBytes(text) {
    var clean = String(text || "").replace(/-/g, "+").replace(/_/g, "/").replace(/[^A-Za-z0-9+/]/g, "");
    var bytes = [], buffer = 0, bits = 0;
    for (var i = 0; i < clean.length; i++) {
      buffer = (buffer << 6) | B64.indexOf(clean[i]);
      bits += 6;
      if (bits >= 8) {
        bits -= 8;
        bytes.push((buffer >> bits) & 255);
      }
    }
    return new Uint8Array(bytes);
  }

  function latin1(bytes) {
    var out = "";
    for (var i = 0; i < bytes.length; i++) out += String.fromCharCode(bytes[i]);
    return out;
  }

  function toByteArray(value) {
    if (value === null || value === undefined) return [];
    if (typeof value === "string") {
      var utf8 = unescape(encodeURIComponent(value)), out = [];
      for (var i = 0; i < utf8.length; i++) out.push(utf8.charCodeAt(i));
      return out;
    }
    return Array.prototype.slice.call(value).map(function (b) { return b & 255; });
  }

  if (typeof global.atob !== "function") {
    global.atob = function (text) { return latin1(base64ToBytes(text)); };
  }
  if (typeof global.btoa !== "function") {
    global.btoa = function (text) {
      var s = String(text), bytes = [];
      for (var i = 0; i < s.length; i++) bytes.push(s.charCodeAt(i) & 255);
      return bytesToBase64(bytes);
    };
  }

  // ---------------------------------------------------------------- log

  var log = {};
  ["debug", "info", "warn", "error"].forEach(function (level) {
    log[level] = function () { host("log", [level, describe(arguments)]); };
  });
  global.log = log;
  global.console = { log: log.info, info: log.info, warn: log.warn, error: log.error, debug: log.debug };

  // ---------------------------------------------------------------- network

  function bodyText(body) {
    if (body === undefined || body === null) return null;
    return typeof body === "string" ? body : JSON.stringify(body);
  }

  function response(raw, binary) {
    var r = raw || { ok: false, status: 0, body: "", headers: {}, url: "", error: "No response" };
    var encoded = r.bodyBase64 || "";
    delete r.bodyBase64;
    r.statusCode = r.status;
    if (!r.statusText) r.statusText = r.ok ? "OK" : (r.error || "");
    r.text = function () { return r.body || ""; };
    r.json = function () { try { return JSON.parse(r.body); } catch (e) { return null; } };
    r.arrayBuffer = function () { return binary ? base64ToBytes(encoded) : new Uint8Array(toByteArray(r.body || "")); };
    return r;
  }

  function send(url, method, headers, body, binary) {
    return response(host("http", [{
      url: String(url),
      method: String(method || "GET").toUpperCase(),
      headers: headers || {},
      body: bodyText(body),
      binary: !!binary
    }]), binary);
  }

  global.http = {
    get: function (url, headers) { return send(url, "GET", headers); },
    post: function (url, body, headers) { return send(url, "POST", headers, body); },
    put: function (url, body, headers) { return send(url, "PUT", headers, body); },
    patch: function (url, body, headers) { return send(url, "PATCH", headers, body); },
    delete: function (url, headers) { return send(url, "DELETE", headers); },
    head: function (url, headers) { return send(url, "HEAD", headers); },
    request: function (url, options) {
      var o = options || {};
      return send(url, o.method || "GET", o.headers, o.body);
    },
    clearCookies: function () { host("clearCookies", []); return true; }
  };

  // Synchronous, like the host it was written for: no promise to await.
  global.fetch = function (url, options) {
    var o = options || {};
    return send(url, o.method || "GET", o.headers, o.body, true);
  };

  // ---------------------------------------------------------------- storage

  global.storage = {
    get: function (key, fallback) {
      var value = host("storageGet", [String(key)]);
      return value === null || value === undefined ? (fallback === undefined ? null : fallback) : value;
    },
    set: function (key, value) { host("storageSet", [String(key), value === undefined ? null : value]); return true; },
    remove: function (key) { host("storageRemove", [String(key)]); return true; }
  };

  global.credentials = {
    get: function (key) { return host("credentialGet", [String(key)]); },
    store: function (key, value) { host("credentialSet", [String(key), value === undefined ? null : value]); return true; },
    set: function (key, value) { host("credentialSet", [String(key), value === undefined ? null : value]); return true; },
    remove: function (key) { host("credentialRemove", [String(key)]); return true; }
  };

  // ---------------------------------------------------------------- utils

  var userAgents = [
    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.5 Safari/605.1.15",
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/138.0.0.0 Safari/537.36",
    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/138.0.0.0 Safari/537.36",
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:140.0) Gecko/20100101 Firefox/140.0"
  ];

  global.utils = {
    md5: function (text) { return host("hash", ["md5", String(text)]); },
    sha1: function (text) { return host("hash", ["sha1", String(text)]); },
    sha256: function (text) { return host("hash", ["sha256", String(text)]); },
    hmacSHA1: function (key, message) { return host("hmac", ["sha1", toByteArray(key), toByteArray(message)]); },
    hmacSHA256: function (key, message) { return host("hmac", ["sha256", toByteArray(key), toByteArray(message)]); },
    base64Encode: function (text) { return bytesToBase64(toByteArray(text)); },
    base64Decode: function (text) {
      var bytes = base64ToBytes(text);
      try { return decodeURIComponent(escape(latin1(bytes))); } catch (e) { return latin1(bytes); }
    },
    randomUserAgent: function () { return userAgents[Math.floor(Math.random() * userAgents.length)]; },
    appUserAgent: function () { return "Echo/" + global.__echoAppVersion; },
    appVersion: function () { return global.__echoAppVersion; },
    sleep: function (ms) { host("sleep", [Number(ms) || 0]); return true; },
    isDownloadCancelled: function () { return false; },
    isRequestCancelled: function () { return false; },
    getResolutionRemainingMs: function () { return 60000; }
  };

  // ---------------------------------------------------------------- matching

  function normalize(text) {
    var s = String(text || "").toLowerCase();
    try { s = s.normalize("NFD").replace(/[\u0300-\u036f]/g, ""); } catch (e) {}
    return s.replace(/[^\p{L}\p{N}]+/gu, " ").replace(/\s+/g, " ").trim();
  }

  function distance(a, b) {
    if (a === b) return 0;
    var previous = [], current = [], i, j;
    for (j = 0; j <= b.length; j++) previous[j] = j;
    for (i = 1; i <= a.length; i++) {
      current = [i];
      for (j = 1; j <= b.length; j++) {
        current[j] = Math.min(previous[j] + 1, current[j - 1] + 1,
          previous[j - 1] + (a[i - 1] === b[j - 1] ? 0 : 1));
      }
      previous = current;
    }
    return previous[b.length];
  }

  global.matching = {
    normalizeString: normalize,
    compareStrings: function (a, b) {
      var x = normalize(a), y = normalize(b);
      if (!x && !y) return 1;
      if (!x || !y) return 0;
      if (x === y) return 1;
      return 1 - distance(x, y) / Math.max(x.length, y.length);
    },
    compareDuration: function (a, b) {
      var difference = Math.abs(Number(a || 0) - Number(b || 0));
      if (difference <= 2000) return 1;
      return Math.max(0, 1 - (difference - 2000) / 8000);
    }
  };

  // ---------------------------------------------------------------- files

  function unsupported(what) {
    return { success: false, error: what + " is not supported by Echo" };
  }

  global.file = {
    download: function (url, path, options) {
      var o = options || {};
      var result = host("fileDownload", [String(url), String(path), o.headers || {}]) || unsupported("Downloading");
      if (result.success && typeof o.onProgress === "function") {
        try { o.onProgress(result.size || 1, result.size || 1); } catch (e) {}
      }
      return result;
    },
    exists: function (path) { return !!host("fileExists", [String(path)]); },
    getSize: function (path) { return host("fileSize", [String(path)]) || 0; },
    delete: function (path) { return !!host("fileDelete", [String(path)]); },
    downloadSegments: function () { return unsupported("Segmented downloading"); },
    transformPatternedBlocks: function () { return unsupported("Decrypting"); }
  };

  global.ffmpeg = {
    convert: function () { return unsupported("FFmpeg"); },
    execute: function () { return unsupported("FFmpeg"); }
  };

  global.gobackend = {
    getLocalTime: function () {
      var d = new Date(), zone = "UTC";
      try { zone = Intl.DateTimeFormat().resolvedOptions().timeZone || "UTC"; } catch (e) {}
      return { hour: d.getHours(), minute: d.getMinutes(), second: d.getSeconds(), year: d.getFullYear(),
               month: d.getMonth() + 1, day: d.getDate(), weekday: d.getDay(), timezone: zone,
               timestamp: d.getTime() };
    },
    sanitizeFilename: function (name) {
      return String(name || "").replace(/[\/\\:*?"<>|\u0000-\u001f]/g, "").replace(/\s+/g, " ").trim().substring(0, 200);
    },
    getAudioQuality: function () { return null; },
    getLyricsLRC: function () { return ""; },
    checkISRCExists: function () { return false; }
  };

  // ---------------------------------------------------------------- URL

  if (typeof global.URLSearchParams !== "function") {
    var SearchParams = function (init) {
      this._pairs = [];
      if (!init) return;
      if (typeof init === "string") {
        var text = init.charAt(0) === "?" ? init.substring(1) : init;
        var self = this;
        text.split("&").forEach(function (part) {
          if (!part) return;
          var at = part.indexOf("=");
          var key = at < 0 ? part : part.substring(0, at);
          var value = at < 0 ? "" : part.substring(at + 1);
          var decode = function (v) { try { return decodeURIComponent(v.replace(/\+/g, " ")); } catch (e) { return v; } };
          self._pairs.push([decode(key), decode(value)]);
        });
      } else if (Array.isArray(init)) {
        this._pairs = init.map(function (p) { return [String(p[0]), String(p[1])]; });
      } else {
        for (var k in init) if (Object.prototype.hasOwnProperty.call(init, k)) this._pairs.push([k, String(init[k])]);
      }
    };
    SearchParams.prototype.get = function (key) {
      for (var i = 0; i < this._pairs.length; i++) if (this._pairs[i][0] === key) return this._pairs[i][1];
      return null;
    };
    SearchParams.prototype.getAll = function (key) {
      return this._pairs.filter(function (p) { return p[0] === key; }).map(function (p) { return p[1]; });
    };
    SearchParams.prototype.has = function (key) { return this.get(key) !== null; };
    SearchParams.prototype.append = function (key, value) { this._pairs.push([String(key), String(value)]); };
    SearchParams.prototype.set = function (key, value) { this.delete(key); this.append(key, value); };
    SearchParams.prototype.delete = function (key) { this._pairs = this._pairs.filter(function (p) { return p[0] !== key; }); };
    SearchParams.prototype.forEach = function (fn) {
      var self = this;
      this._pairs.forEach(function (p) { fn(p[1], p[0], self); });
    };
    SearchParams.prototype.keys = function () { return this._pairs.map(function (p) { return p[0]; }); };
    SearchParams.prototype.entries = function () { return this._pairs.slice(); };
    SearchParams.prototype.toString = function () {
      return this._pairs.map(function (p) { return encodeURIComponent(p[0]) + "=" + encodeURIComponent(p[1]); }).join("&");
    };
    global.URLSearchParams = SearchParams;
  }

  if (typeof global.URL !== "function") {
    var pattern = /^([a-z][a-z0-9+.-]*:)\/\/(?:([^:@\/]*)(?::([^@\/]*))?@)?([^:\/?#]*)(?::(\d+))?([^?#]*)(\?[^#]*)?(#.*)?$/i;
    var ParsedURL = function (input, base) {
      var text = String(input);
      if (!/^[a-z][a-z0-9+.-]*:/i.test(text)) {
        if (base === undefined) throw new TypeError("Invalid URL: " + text);
        var b = new ParsedURL(base);
        if (text.indexOf("//") === 0) text = b.protocol + text;
        else if (text.charAt(0) === "/") text = b.origin + text;
        else if (text.charAt(0) === "?") text = b.origin + b.pathname + text;
        else if (text.charAt(0) === "#") text = b.origin + b.pathname + b.search + text;
        else text = b.origin + b.pathname.replace(/[^\/]*$/, "") + text;
      }
      text = text.replace(/^([a-z][a-z0-9+.-]*:\/\/[^\/?#]*)([^?#]*)/i, function (all, origin, path) {
        var out = [];
        path.split("/").forEach(function (part, index, parts) {
          if (part === "..") { if (out.length > 1) out.pop(); }
          else if (part !== "." || index === parts.length - 1) out.push(part === "." ? "" : part);
        });
        return origin + out.join("/");
      });
      var m = pattern.exec(text);
      if (!m) throw new TypeError("Invalid URL: " + text);
      this.protocol = m[1].toLowerCase();
      this.username = m[2] || "";
      this.password = m[3] || "";
      this.hostname = (m[4] || "").toLowerCase();
      this.port = m[5] || "";
      this.pathname = m[6] || "/";
      this.searchParams = new global.URLSearchParams(m[7] || "");
      this.hash = m[8] || "";
    };
    Object.defineProperty(ParsedURL.prototype, "host", { get: function () { return this.hostname + (this.port ? ":" + this.port : ""); } });
    Object.defineProperty(ParsedURL.prototype, "origin", { get: function () { return this.protocol + "//" + this.host; } });
    Object.defineProperty(ParsedURL.prototype, "search", {
      get: function () { var q = this.searchParams.toString(); return q ? "?" + q : ""; },
      set: function (value) { this.searchParams = new global.URLSearchParams(String(value || "")); }
    });
    Object.defineProperty(ParsedURL.prototype, "href", {
      get: function () {
        var auth = this.username ? this.username + (this.password ? ":" + this.password : "") + "@" : "";
        return this.protocol + "//" + auth + this.host + this.pathname + this.search + this.hash;
      }
    });
    ParsedURL.prototype.toString = function () { return this.href; };
    ParsedURL.prototype.toJSON = function () { return this.href; };
    global.URL = ParsedURL;
  }

  // ---------------------------------------------------------------- timers

  var timers = [], nextTimer = 1;
  global.setTimeout = function (fn, ms) {
    var id = nextTimer++;
    timers.push({ id: id, fn: fn, args: Array.prototype.slice.call(arguments, 2), ms: Number(ms) || 0 });
    return id;
  };
  global.clearTimeout = function (id) { timers = timers.filter(function (t) { return t.id !== id; }); };
  global.setInterval = function () { return 0; };
  global.clearInterval = function () {};

  // ---------------------------------------------------------------- calls from Echo

  global.registerExtension = function (extension) { global.__echoExtension = extension; return true; };

  var pending = null;

  function encode(value) {
    return JSON.stringify({ value: value === undefined ? null : value });
  }

  global.__echoCall = function (name, argsJSON) {
    var extension = global.__echoExtension;
    if (!extension) throw new Error("The extension did not call registerExtension");
    var fn = extension[name];
    if (typeof fn !== "function") return JSON.stringify({ missing: true });
    var result = fn.apply(extension, JSON.parse(argsJSON));
    if (result && typeof result.then === "function") {
      pending = { done: false };
      var state = pending;
      result.then(function (value) { state.done = true; state.value = value; },
                  function (error) { state.done = true; state.error = String(error && error.message ? error.message : error); });
      return JSON.stringify({ pending: true });
    }
    return encode(result);
  };

  // Called after the promise jobs ran: runs one timer when still waiting.
  global.__echoSettle = function () {
    if (!pending) return encode(null);
    if (pending.done) {
      var state = pending;
      pending = null;
      if (state.error !== undefined) throw new Error(state.error);
      return encode(state.value);
    }
    if (timers.length) {
      timers.sort(function (a, b) { return a.ms - b.ms; });
      var timer = timers.shift();
      if (timer.ms > 0) host("sleep", [Math.min(timer.ms, 5000)]);
      timer.fn.apply(null, timer.args);
      return JSON.stringify({ pending: true });
    }
    pending = null;
    throw new Error("The extension's answer never arrived");
  };

  global.__echoExports = function () {
    var extension = global.__echoExtension || {};
    return JSON.stringify(Object.keys(extension).filter(function (k) { return typeof extension[k] === "function"; }));
  };
})(this);
"""#
}
