// Shared by every vglist MCP Apps view. View inlines it where a view's
// <script> has the VGLIST_SHARED_JS marker, before the view's own code.
//
// The chat app (the host) renders a view in a sandboxed iframe and talks to
// it over postMessage, as JSON-RPC
// (https://modelcontextprotocol.io/extensions/apps/overview). This sets that
// up and exposes helpers as window.VglistView. A view calls
// VglistView.start({ appName, onToolInput, onToolResult, onCancelled }),
// which resolves with { hostTools } once the host has answered ui/initialize.
(function () {
  "use strict";

  var PROTOCOL_VERSION = "2026-01-26";

  var STATUS_LABELS = {
    in_progress: "Playing",
    paused: "Paused",
    unplayed: "Unplayed",
    completed: "Completed",
    fully_completed: "100%",
    dropped: "Dropped",
    not_applicable: "N/A"
  };

  // JSON-RPC over postMessage with the host.

  var nextId = 1;
  var pending = {};
  var callbacks = {};

  function send(message) {
    window.parent.postMessage(Object.assign({ jsonrpc: "2.0" }, message), "*");
  }

  function request(method, params) {
    var id = nextId++;
    send({ id: id, method: method, params: params });
    return new Promise(function (resolve, reject) {
      pending[id] = { resolve: resolve, reject: reject };
    });
  }

  function notify(method, params) {
    send({ method: method, params: params || {} });
  }

  function callback(name, value) {
    if (typeof callbacks[name] === "function") callbacks[name](value);
  }

  var notificationHandlers = {
    "ui/notifications/tool-input": function (params) {
      callback("onToolInput", (params && params.arguments) || {});
    },
    "ui/notifications/tool-result": function (result) {
      callback("onToolResult", result);
    },
    "ui/notifications/tool-cancelled": function () {
      callback("onCancelled");
    },
    "ui/notifications/host-context-changed": function (context) {
      applyHostContext(context || {});
    }
  };

  var requestHandlers = {
    "ui/resource-teardown": function () { return {}; },
    ping: function () { return {}; }
  };

  window.addEventListener("message", function (event) {
    if (event.source !== window.parent) return;
    var data = event.data;
    if (!data || data.jsonrpc !== "2.0") return;

    if (data.method === undefined && data.id !== undefined && pending[data.id]) {
      var promise = pending[data.id];
      delete pending[data.id];
      if (data.error) {
        var error = new Error(data.error.message || "Request failed");
        error.code = data.error.code;
        promise.reject(error);
      }
      else promise.resolve(data.result);
      return;
    }

    if (typeof data.method !== "string") return;
    if (data.id !== undefined) {
      var handler = requestHandlers[data.method];
      if (handler) send({ id: data.id, result: handler(data.params) });
      else send({ id: data.id, error: { code: -32601, message: "Method not found" } });
    } else if (notificationHandlers[data.method]) {
      notificationHandlers[data.method](data.params);
    }
  });

  // Host styling: theme, CSS variables, and fonts.

  function applyHostContext(context) {
    if (context.theme === "light" || context.theme === "dark") {
      document.documentElement.style.colorScheme = context.theme;
    }
    var variables = context.styles && context.styles.variables;
    if (variables) {
      Object.keys(variables).forEach(function (name) {
        if (typeof variables[name] === "string" && name.indexOf("--") === 0) {
          document.documentElement.style.setProperty(name, variables[name]);
        }
      });
    }
    var fonts = context.styles && context.styles.css && context.styles.css.fonts;
    if (typeof fonts === "string" && !document.getElementById("host-fonts")) {
      var style = document.createElement("style");
      style.id = "host-fonts";
      style.textContent = fonts;
      document.head.appendChild(style);
    }
  }

  // Tell the host how tall the view is, so it can size the iframe to fit.
  function watchSize() {
    var lastWidth = 0;
    var lastHeight = 0;
    var scheduled = false;
    function measure() {
      if (scheduled) return;
      scheduled = true;
      requestAnimationFrame(function () {
        scheduled = false;
        var root = document.documentElement;
        var previous = root.style.height;
        root.style.height = "max-content";
        var height = Math.ceil(root.getBoundingClientRect().height);
        root.style.height = previous;
        var width = Math.ceil(window.innerWidth);
        if (width !== lastWidth || height !== lastHeight) {
          lastWidth = width;
          lastHeight = height;
          notify("ui/notifications/size-changed", { width: width, height: height });
        }
      });
    }
    measure();
    var observer = new ResizeObserver(measure);
    observer.observe(document.documentElement);
    observer.observe(document.body);
  }

  // Handshake with the host. Tool input and results can arrive before the
  // host answers, so the callbacks are registered first.
  function start(options) {
    callbacks = options || {};
    return request("ui/initialize", {
      appInfo: { name: callbacks.appName || "vglist", version: "1.0.0" },
      appCapabilities: {},
      protocolVersion: PROTOCOL_VERSION
    }).then(function (result) {
      result = result || {};
      applyHostContext(result.hostContext || {});
      notify("ui/notifications/initialized");
      watchSize();
      return { hostTools: Boolean(result.hostCapabilities && result.hostCapabilities.serverTools) };
    });
  }

  // Helpers for rendering.

  // The text of an error tool result, or null.
  function errorText(result) {
    var content = result && Array.isArray(result.content) ? result.content : [];
    var text = content.filter(function (block) { return block && block.type === "text"; })[0];
    return result && result.isError && text ? text.text : null;
  }

  // A link that opens in a new tab through the host. Only http(s) URLs get
  // an href; anything else is a plain, inert anchor.
  function link(url) {
    var anchor = document.createElement("a");
    if (typeof url === "string" && /^https?:\/\//.test(url)) {
      anchor.href = url;
      anchor.target = "_blank";
      anchor.rel = "noopener noreferrer";
      anchor.addEventListener("click", function (event) {
        // Sandboxed iframes can't always open links themselves, so ask the host.
        event.preventDefault();
        // Fall back to opening it here only when the host has no
        // ui/open-link at all, never when it (or the user) said no.
        request("ui/open-link", { url: url }).catch(function (error) {
          if (error.code === -32601) window.open(url, "_blank", "noopener,noreferrer");
        });
      });
    }
    return anchor;
  }

  // A game's cover, linking to its page: the image from a tool result's
  // `cover` ({ url, width, height } or null), or the game's initials. It's
  // hidden from assistive tech and skipped by Tab, since the game's name
  // links to the same page.
  function coverLink(game) {
    game = game || {};
    var anchor = link(game.url);
    anchor.className = "cover";
    anchor.tabIndex = -1;
    anchor.setAttribute("aria-hidden", "true");
    var cover = game.cover;
    if (cover && cover.url) {
      var image = document.createElement("img");
      image.src = cover.url;
      image.alt = "";
      image.loading = "lazy";
      image.decoding = "async";
      if (cover.width && cover.height) {
        image.width = cover.width;
        image.height = cover.height;
        if (cover.width / cover.height > 0.8) image.className = "contain";
      }
      anchor.appendChild(image);
    } else {
      var initials = document.createElement("span");
      initials.className = "initials";
      initials.textContent = initialsOf(game.name || "");
      anchor.appendChild(initials);
    }
    return anchor;
  }

  function initialsOf(name) {
    return name.split(/\s+/).filter(Boolean).slice(0, 2).map(function (word) {
      return word.charAt(0).toUpperCase();
    }).join("");
  }

  function formatHours(hours) {
    return hours >= 10 ? String(Math.round(hours)) : String(Math.round(hours * 10) / 10);
  }

  window.VglistView = {
    STATUS_LABELS: STATUS_LABELS,
    start: start,
    request: request,
    notify: notify,
    errorText: errorText,
    link: link,
    coverLink: coverLink,
    initialsOf: initialsOf,
    formatHours: formatHours
  };
})();
