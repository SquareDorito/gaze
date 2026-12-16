(() => {
  if (window.__gazeExtensionLoaded) return;
  window.__gazeExtensionLoaded = true;

  const WS_URL = "ws://127.0.0.1:41923";
  const HOME_ROW_KEYS = ["f", "d", "s", "j", "k", "a"];
  const CLICKABLE_SELECTOR = [
    "a[href]",
    "button:not([disabled])",
    'input:not([type="hidden"]):not([disabled])',
    "textarea:not([disabled])",
    "select:not([disabled])",
    "summary",
    '[role="button"]',
    '[role="link"]',
    '[role="tab"]',
    '[role="menuitem"]',
    '[role="checkbox"]',
    '[role="radio"]',
    '[contenteditable="true"]',
    '[tabindex]:not([tabindex="-1"])'
  ].join(",");

  let ws = null;
  let wsConnected = false;
  let reconnectDelay = 1500;
  let reconnectTimer = null;

  let lastGazeViewport = null;
  let lastMouseViewport = { x: window.innerWidth / 2, y: window.innerHeight / 2 };
  let spotlightRadius = 220;
  let hintsActive = false;
  let activeHints = []; // [{ key, el, rect }]

  // Shadow DOM overlay root so site CSS never collides with Gaze hint pills
  let hostEl = null;
  let shadowRoot = null;
  let layerEl = null;

  function ensureOverlayRoot() {
    if (hostEl && document.documentElement.contains(hostEl)) return;
    hostEl = document.createElement("div");
    hostEl.id = "gaze-vimium-root";
    hostEl.style.cssText =
      "position:fixed;inset:0;pointer-events:none;z-index:2147483647;";
    shadowRoot = hostEl.attachShadow({ mode: "open" });

    const style = document.createElement("style");
    style.textContent = `
      .gaze-layer {
        position: fixed;
        inset: 0;
        pointer-events: none;
        font-family: ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace;
      }
      .gaze-spotlight {
        position: fixed;
        border-radius: 50%;
        border: 1.5px solid rgba(255, 168, 38, 0.55);
        background: radial-gradient(circle, rgba(255, 168, 38, 0.14) 0%, rgba(255, 168, 38, 0.03) 65%, transparent 100%);
        transform: translate(-50%, -50%);
      }
      .gaze-box {
        position: fixed;
        border: 1.5px solid rgba(255, 168, 38, 0.78);
        background: rgba(255, 168, 38, 0.09);
        border-radius: 5px;
        box-sizing: border-box;
      }
      .gaze-pill {
        position: fixed;
        background: linear-gradient(180deg, #ffe066 0%, #f5b700 100%);
        color: #111;
        font-size: 12px;
        font-weight: 800;
        line-height: 1;
        padding: 3px 6px;
        border-radius: 4px;
        border: 1px solid rgba(0, 0, 0, 0.75);
        box-shadow: 0 2px 6px rgba(0, 0, 0, 0.42);
        letter-spacing: 0.03em;
        text-transform: uppercase;
      }
    `;
    layerEl = document.createElement("div");
    layerEl.className = "gaze-layer";
    shadowRoot.appendChild(style);
    shadowRoot.appendChild(layerEl);
    document.documentElement.appendChild(hostEl);
  }

  function screenToViewport(screenX, screenY) {
    // Estimate browser chrome height above the viewport
    const chromeHeight = Math.max(0, window.outerHeight - window.innerHeight);
    const chromeLeft = Math.max(0, (window.outerWidth - window.innerWidth) / 2);
    return {
      x: screenX - window.screenX - chromeLeft,
      y: screenY - window.screenY - chromeHeight
    };
  }

  function isElementVisible(el, rect) {
    if (rect.width < 6 || rect.height < 6) return false;
    if (
      rect.bottom < 0 ||
      rect.right < 0 ||
      rect.top > window.innerHeight ||
      rect.left > window.innerWidth
    ) {
      return false;
    }
    const style = window.getComputedStyle(el);
    if (
      style.display === "none" ||
      style.visibility === "hidden" ||
      parseFloat(style.opacity) < 0.05
    ) {
      return false;
    }
    return true;
  }

  function findHintsNear(centerX, centerY, radius) {
    const nodes = document.querySelectorAll(CLICKABLE_SELECTOR);
    const scored = [];

    for (const el of nodes) {
      const rect = el.getBoundingClientRect();
      if (!isElementVisible(el, rect)) continue;

      const clampedX = Math.min(Math.max(centerX, rect.left), rect.right);
      const clampedY = Math.min(Math.max(centerY, rect.top), rect.bottom);
      const edgeDist = Math.hypot(centerX - clampedX, centerY - clampedY);
      if (edgeDist > radius) continue;

      const midX = rect.left + rect.width / 2;
      const midY = rect.top + rect.height / 2;
      const centerDist = Math.hypot(centerX - midX, centerY - midY);
      scored.push({ el, rect, edgeDist, centerDist, midX, midY });
    }

    scored.sort((a, b) =>
      Math.abs(a.centerDist - b.centerDist) > 4
        ? a.centerDist - b.centerDist
        : a.edgeDist - b.edgeDist
    );

    const deduped = [];
    for (const item of scored) {
      const overlaps = deduped.some(
        (existing) =>
          Math.hypot(existing.midX - item.midX, existing.midY - item.midY) < 14
      );
      if (!overlaps) {
        deduped.push(item);
      }
      if (deduped.length >= HOME_ROW_KEYS.length) break;
    }

    return deduped.map((item, idx) => ({
      key: HOME_ROW_KEYS[idx],
      el: item.el,
      rect: item.rect
    }));
  }

  function showHints(centerX, centerY, radius = spotlightRadius) {
    ensureOverlayRoot();
    activeHints = findHintsNear(centerX, centerY, radius);
    hintsActive = true;

    layerEl.innerHTML = "";

    const spot = document.createElement("div");
    spot.className = "gaze-spotlight";
    spot.style.left = `${centerX}px`;
    spot.style.top = `${centerY}px`;
    spot.style.width = `${radius * 2}px`;
    spot.style.height = `${radius * 2}px`;
    layerEl.appendChild(spot);

    for (const hint of activeHints) {
      const box = document.createElement("div");
      box.className = "gaze-box";
      box.style.left = `${hint.rect.left}px`;
      box.style.top = `${hint.rect.top}px`;
      box.style.width = `${hint.rect.width}px`;
      box.style.height = `${hint.rect.height}px`;
      layerEl.appendChild(box);

      const pill = document.createElement("div");
      pill.className = "gaze-pill";
      pill.textContent = hint.key;
      pill.style.left = `${Math.max(4, hint.rect.left - 4)}px`;
      pill.style.top = `${Math.max(4, hint.rect.top - 4)}px`;
      layerEl.appendChild(pill);
    }
  }

  function hideHints() {
    hintsActive = false;
    activeHints = [];
    if (layerEl) layerEl.innerHTML = "";
  }

  function triggerHintKey(key) {
    const lower = key.toLowerCase();
    const match = activeHints.find((h) => h.key === lower);
    if (!match) return false;
    hideHints();

    const el = match.el;
    const tag = el.tagName.toLowerCase();
    if (tag === "input" || tag === "textarea" || tag === "select" || el.isContentEditable) {
      el.focus();
      if (tag === "input" && ["checkbox", "radio", "submit", "button"].includes(el.type)) {
        el.click();
      }
    } else {
      el.focus?.();
      el.click();
    }
    return true;
  }

  // Track mouse as seamless fallback when testing standalone without Gaze.app
  window.addEventListener(
    "mousemove",
    (e) => {
      lastMouseViewport = { x: e.clientX, y: e.clientY };
    },
    { passive: true }
  );

  // Local keyboard handling: Option+G toggles hints, home-row selects, Esc dismisses
  window.addEventListener(
    "keydown",
    (e) => {
      const targetTag = e.target?.tagName?.toLowerCase() || "";
      const typing =
        targetTag === "input" ||
        targetTag === "textarea" ||
        e.target?.isContentEditable;

      if (e.altKey && !e.metaKey && !e.ctrlKey && e.code === "KeyG") {
        e.preventDefault();
        e.stopPropagation();
        if (hintsActive) {
          hideHints();
        } else {
          const anchor = lastGazeViewport || lastMouseViewport;
          showHints(anchor.x, anchor.y, spotlightRadius);
        }
        return;
      }

      if (!hintsActive) return;

      if (e.key === "Escape") {
        e.preventDefault();
        e.stopPropagation();
        hideHints();
        return;
      }

      if (!typing && !e.metaKey && !e.ctrlKey && !e.altKey) {
        const lower = e.key.toLowerCase();
        if (HOME_ROW_KEYS.includes(lower)) {
          e.preventDefault();
          e.stopPropagation();
          triggerHintKey(lower);
        }
      }
    },
    true
  );

  window.addEventListener("scroll", () => {
    if (hintsActive) hideHints();
  }, { passive: true });

  // Local WebSocket client to native macOS Gaze app
  function connectBridge() {
    if (document.visibilityState === "hidden") {
      scheduleReconnect();
      return;
    }
    try {
      ws = new WebSocket(WS_URL);
      ws.onopen = () => {
        wsConnected = true;
        reconnectDelay = 1500;
      };
      ws.onmessage = (event) => {
        try {
          const msg = JSON.parse(event.data);
          if (msg.type === "gaze") {
            lastGazeViewport = screenToViewport(msg.x, msg.y);
            if (typeof msg.radius === "number") spotlightRadius = msg.radius;
          } else if (msg.type === "showHints") {
            const pt = screenToViewport(msg.x, msg.y);
            showHints(pt.x, pt.y, msg.radius || spotlightRadius);
          } else if (msg.type === "hideHints") {
            hideHints();
          } else if (msg.type === "triggerKey" && typeof msg.key === "string") {
            triggerHintKey(msg.key);
          }
        } catch {
          // Ignore malformed bridge frames
        }
      };
      ws.onclose = () => {
        wsConnected = false;
        ws = null;
        scheduleReconnect();
      };
      ws.onerror = () => {
        wsConnected = false;
      };
    } catch {
      wsConnected = false;
      scheduleReconnect();
    }
  }

  function scheduleReconnect() {
    if (reconnectTimer) return;
    reconnectTimer = setTimeout(() => {
      reconnectTimer = null;
      reconnectDelay = Math.min(reconnectDelay * 1.5, 8000);
      connectBridge();
    }, reconnectDelay);
  }

  chrome.runtime.onMessage.addListener((req, _sender, sendResponse) => {
    if (req?.type === "getStatus") {
      sendResponse({
        wsConnected,
        spotlightRadius,
        hintsActive,
        hintCount: activeHints.length
      });
      return true;
    }
    if (req?.type === "setRadius" && typeof req.radius === "number") {
      spotlightRadius = req.radius;
      sendResponse({ ok: true });
      return true;
    }
    if (req?.type === "testHints") {
      const anchor = lastGazeViewport || lastMouseViewport;
      showHints(anchor.x, anchor.y, spotlightRadius);
      sendResponse({ count: activeHints.length });
      return true;
    }
    if (req?.type === "hideHints") {
      hideHints();
      sendResponse({ ok: true });
      return true;
    }
    return false;
  });

  connectBridge();
})();
