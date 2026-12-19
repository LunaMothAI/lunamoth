/* LunaMoth desktop pet: Live2D character + speech bubble.
 * Talks to lunamoth's /v1/pet socket (see src/lunamoth/stage/pet.py).
 * The mouth follows the real loudness of the audio being played. */
(() => {
  "use strict";

  const $ = (id) => document.getElementById(id);
  const bubble = $("bubble");
  const bubbleText = $("bubble-text");
  const statusDot = $("status");
  const ask = $("ask");
  const askInput = $("ask-input");
  // The desktop app's message channel (absent in a plain browser).
  const native = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.pet;

  const state = {
    connected: false,
    model: null,          // Live2D model, or null when using the fallback
    fallback: false,
    speaking: null,       // {id, source, timer}
    mouth: 0,             // 0..1, what the mouth shows this frame
    lines: [],            // texts spoken so far (for tests and debugging)
    expressions: [],      // expression indices set so far
  };
  window.__pet = state;

  // --- bubble --------------------------------------------------------------

  let hideTimer = null;
  function showBubble(text, role = "agent", holdMs = null) {
    clearTimeout(hideTimer);
    bubbleText.textContent = text;
    bubble.className = "bubble " + (role === "agent" ? "" : role);
    if (holdMs !== null) hideBubbleLater(holdMs);
  }
  function hideBubbleLater(ms) {
    clearTimeout(hideTimer);
    hideTimer = setTimeout(() => bubble.classList.add("hidden"), ms);
  }
  function hideBubble() {
    clearTimeout(hideTimer);
    bubble.classList.add("hidden");
  }

  // --- audio and lip sync ----------------------------------------------------

  let audioCtx = null;
  let analyser = null;
  const level = new Float32Array(1024);

  function ctx() {
    if (!audioCtx) {
      audioCtx = new (window.AudioContext || window.webkitAudioContext)();
      analyser = audioCtx.createAnalyser();
      analyser.fftSize = 1024;
      analyser.connect(audioCtx.destination);
    }
    return audioCtx;
  }

  function currentLoudness() {
    if (!analyser || !state.speaking || !state.speaking.source) return 0;
    analyser.getFloatTimeDomainData(level);
    let sum = 0;
    for (let i = 0; i < level.length; i++) sum += level[i] * level[i];
    const rms = Math.sqrt(sum / level.length);
    // Speech RMS sits around 0.02-0.2; the quiet stand-in voice around 0.005.
    return Math.min(1, rms * (state.speaking.gain || 12));
  }

  function b64ToBuffer(b64) {
    const bin = atob(b64);
    const out = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
    return out.buffer;
  }

  function stopSpeaking() {
    const s = state.speaking;
    if (!s) return;
    state.speaking = null;
    clearTimeout(s.timer);
    if (s.source) {
      try { s.source.onended = null; s.source.stop(); } catch (_) {}
    }
    send({ type: "played", id: s.id });
  }

  // A long line scrolls inside the bubble as she speaks it, instead of covering her.
  function followAlong(s, seconds) {
    bubbleText.scrollTop = 0;
    const step = () => {
      if (state.speaking !== s) return;
      const over = bubbleText.scrollHeight - bubbleText.clientHeight;
      if (over > 0) {
        const t = Math.min(1, (performance.now() - s.started) / 1000 / seconds);
        bubbleText.scrollTop = over * Math.max(0, (t - 0.15) / 0.8);
      }
      requestAnimationFrame(step);
    };
    requestAnimationFrame(step);
  }

  async function speak(msg) {
    stopSpeaking();
    state.lines.push(msg.text);
    showBubble(msg.text, "agent");
    if (msg.expression !== null && msg.expression !== undefined) setExpression(msg.expression);
    const s = { id: msg.id, source: null, timer: null, gain: 12, started: performance.now() };
    state.speaking = s;
    followAlong(s, Math.max(0.8, msg.seconds || 1.5));
    const finish = () => {
      if (state.speaking !== s) return;
      state.speaking = null;
      send({ type: "played", id: s.id });
      report({ last_line: { fake: !!s.fake, peak_mouth: Math.round((s.peak || 0) * 100) / 100 } });
      hideBubbleLater(2600 + Math.min(4000, msg.text.length * 60));
    };
    let played = false;
    if (msg.audio) {
      try {
        const c = ctx();
        // Some WebKit builds never settle resume() without a user gesture: give up after 300ms.
        if (c.state !== "running") await Promise.race([c.resume(), new Promise((r) => setTimeout(r, 300))]);
        if (c.state === "running") {
          const buf = await c.decodeAudioData(b64ToBuffer(msg.audio));
          if (state.speaking !== s) return; // interrupted while decoding
          const src = c.createBufferSource();
          src.buffer = buf;
          src.connect(analyser);
          src.onended = finish;
          s.source = src;
          // The stand-in voice is very quiet: scale it up so the mouth still moves.
          let peak = 0;
          const ch = buf.getChannelData(0);
          for (let i = 0; i < ch.length; i += 64) peak = Math.max(peak, Math.abs(ch[i]));
          s.gain = peak > 0 ? Math.min(200, 2.0 / peak) : 12;
          src.start();
          played = true;
        }
      } catch (e) {
        console.warn("audio failed, showing the line without sound", e);
      }
    }
    if (!played) {
      // No sound (no audio, or autoplay blocked): animate the mouth for the line's length.
      s.fake = true;
      s.timer = setTimeout(finish, Math.max(800, (msg.seconds || 1.5) * 1000));
    }
  }

  // --- Live2D ----------------------------------------------------------------

  let app = null;

  function setExpression(i) {
    state.expressions.push(i);
    if (state.model && typeof state.model.expression === "function") {
      try { state.model.expression(i); } catch (_) {}
    }
  }

  function loadScript(src) {
    return new Promise((resolve, reject) => {
      const el = document.createElement("script");
      el.src = src;
      el.onload = resolve;
      el.onerror = () => reject(new Error("cannot load " + src));
      document.head.appendChild(el);
    });
  }

  function fit() {
    const m = state.model;
    if (!m || !app) return;
    const w = document.documentElement.clientWidth, h = document.documentElement.clientHeight;
    const base = m._lmBase || (m._lmBase = { w: m.width / m.scale.x, h: m.height / m.scale.y });
    // Leave the top ~26% for the bubble.
    const scale = Math.min((w * 0.98) / base.w, (h * 0.74) / base.h);
    m.scale.set(scale);
    m.anchor.set(0.5, 1);
    m.position.set(w / 2, h);
  }

  async function useLive2D(model) {
    if (!model || !model.url) throw new Error("no Live2D model configured");
    if (!window.Live2DCubismCore) await loadScript("/libs/live2dcubismcore.min.js");
    if (!(window.PIXI && PIXI.live2d)) await loadScript("vendor/pixi-live2d-display-0.4.0-cubism4.min.js");
    if (!app) {
      // The browser build has no ticker of its own: without this the model never updates or draws.
      PIXI.live2d.Live2DModel.registerTicker(PIXI.Ticker);
      app = new PIXI.Application({
        view: $("stage"),
        backgroundAlpha: 0,
        antialias: true,
        autoDensity: true,
        resolution: window.devicePixelRatio || 1,
        resizeTo: document.documentElement,
      });
      window.addEventListener("resize", () => requestAnimationFrame(fit));
      app.renderer.on("resize", fit);
    }
    const m = await PIXI.live2d.Live2DModel.from(model.url, { autoInteract: false });
    const old = state.model;
    state.model = m;
    state.modelUrl = model.url;
    app.stage.addChild(m);
    if (old) { app.stage.removeChild(old); try { old.destroy(); } catch (_) {} }
    fit();
    m.internalModel.on("beforeModelUpdate", () => {
      try { m.internalModel.coreModel.setParameterValueById("ParamMouthOpenY", state.mouth); } catch (_) {}
    });
  }

  // New settings while running (a card, a model, a language) without reloading the page.
  async function onConfig(msg) {
    applyNames(msg);
    const url = msg.model && msg.model.url;
    if (!url || url === state.modelUrl) return;
    try {
      await useLive2D(msg.model);
      if (state.fallback) { state.fallback = false; $("fallback").classList.add("hidden"); }
      lastError = "";
    } catch (e) {
      lastError = String(e && e.message || e);
      if (!state.model) useFallback(lastError);
    }
    report();
  }

  // --- where clicks land --------------------------------------------------------
  // The window is a rectangle but she is not: the app lets clicks through
  // wherever this mask says there is nothing (no model pixels, bubble or text box).

  const MASK_COLS = 40;
  const maskCanvas = document.createElement("canvas");
  let lastMask = "";
  function hitMask() {
    const w = document.documentElement.clientWidth, h = document.documentElement.clientHeight;
    if (!w || !h) return;
    const cols = MASK_COLS, rows = Math.max(1, Math.round((MASK_COLS * h) / w));
    maskCanvas.width = cols;
    maskCanvas.height = rows;
    const c = maskCanvas.getContext("2d", { willReadFrequently: true });
    c.clearRect(0, 0, cols, rows);
    if (app && state.model && !state.fallback) {
      app.renderer.render(app.stage); // draw now, so the canvas still holds the frame below
      c.drawImage(app.view, 0, 0, cols, rows);
    }
    c.fillStyle = "#000";
    for (const el of [bubble, ask, state.fallback ? $("fallback") : null]) {
      if (!el || el.classList.contains("hidden")) continue;
      const r = el.getBoundingClientRect();
      c.fillRect((r.left / w) * cols, (r.top / h) * rows, (r.width / w) * cols + 1, (r.height / h) * rows + 1);
    }
    const px = c.getImageData(0, 0, cols, rows).data;
    let bits = "";
    for (let y = 0; y < rows; y++) {
      for (let x = 0; x < cols; x++) {
        // A cell counts when it or a neighbour is drawn: a little margin around her edge.
        let on = false;
        for (let dy = -1; dy <= 1 && !on; dy++) {
          for (let dx = -1; dx <= 1 && !on; dx++) {
            const yy = y + dy, xx = x + dx;
            if (yy >= 0 && yy < rows && xx >= 0 && xx < cols && px[(yy * cols + xx) * 4 + 3] > 24) on = true;
          }
        }
        bits += on ? "1" : "0";
      }
    }
    if (bits !== lastMask && native) {
      lastMask = bits;
      native.postMessage({ hit: { cols, rows, bits } });
    }
  }
  setInterval(hitMask, 250);

  function useFallback(reason) {
    console.warn("Live2D unavailable, using the built-in moth:", reason);
    state.fallback = true;
    $("fallback").classList.remove("hidden");
  }

  // Mouth: smoothed loudness; a soft wobble when speaking without sound.
  function tick(now) {
    let target = 0;
    const s = state.speaking;
    if (s) target = s.fake ? 0.35 + 0.35 * Math.sin((now - s.started) / 70) * Math.sin((now - s.started) / 190) : currentLoudness();
    state.mouth += (Math.max(0, target) - state.mouth) * 0.45;
    if (s) s.peak = Math.max(s.peak || 0, state.mouth);
    if (state.fallback) $("fallback-mouth").style.height = 3 + state.mouth * 16 + "px";
    requestAnimationFrame(tick);
  }
  requestAnimationFrame(tick);

  // --- socket ----------------------------------------------------------------

  let ws = null;
  let retry = 500;
  let started = false;

  function send(msg) {
    if (ws && ws.readyState === WebSocket.OPEN) ws.send(JSON.stringify(msg));
  }

  // What the pet looks like from inside, for `lunamoth` /v1/status and doctor.
  let lastError = "";
  function report(extra = {}) {
    send({
      type: "state",
      live2d: !!state.model,
      fallback: state.fallback,
      audio: audioCtx ? audioCtx.state : "not-started",
      width: document.documentElement.clientWidth,
      height: document.documentElement.clientHeight,
      agent: navigator.userAgent.includes("Chrome") ? "chrome" : "webkit",
      error: lastError,
      ...extra,
    });
  }

  function applyNames(msg) {
    document.title = msg.name || "LunaMoth";
    document.documentElement.lang = msg.lang === "en" ? "en" : "zh-CN";
    askInput.placeholder = msg.lang === "en" ? `Say something to ${msg.name || "her"}…` : "跟她说点什么…";
  }

  async function onHello(msg) {
    applyNames(msg);
    if (started) { report(); return; }
    started = true;
    try {
      await useLive2D(msg.model);
    } catch (e) {
      lastError = String(e && e.message || e);
      useFallback(lastError);
    }
    report();
  }

  function connect() {
    const proto = location.protocol === "https:" ? "wss" : "ws";
    ws = new WebSocket(`${proto}://${location.host}/v1/pet`);
    ws.onopen = () => {
      state.connected = true;
      retry = 500;
      statusDot.classList.remove("down");
    };
    ws.onclose = () => {
      state.connected = false;
      statusDot.classList.add("down");
      statusDot.title = "LunaMoth server not reachable, retrying";
      stopSpeaking();
      setTimeout(connect, retry);
      retry = Math.min(retry * 2, 8000);
    };
    ws.onmessage = (ev) => {
      let msg;
      try { msg = JSON.parse(ev.data); } catch (_) { return; }
      switch (msg.type) {
        case "hello": onHello(msg); break;
        case "config": onConfig(msg); break;
        case "speak": speak(msg); break;
        case "emote": setExpression(msg.expression); break;
        case "bubble": showBubble(msg.text, msg.role || "agent", 3500 + Math.min(5000, msg.text.length * 60)); break;
        case "interrupt": stopSpeaking(); hideBubble(); break;
      }
    };
  }
  connect();

  // --- typing to her (double click) -------------------------------------------
  // In the desktop app the double click is caught natively (a drag would swallow
  // it) and calls __petAsk; in a browser the page's own dblclick does.

  function setAsk(open) {
    ask.classList.toggle("hidden", !open);
    if (open) askInput.focus();
    else askInput.blur();
    if (native) native.postMessage({ typing: open });
  }
  window.__petAsk = setAsk;
  document.addEventListener("dblclick", () => setAsk(ask.classList.contains("hidden")));
  ask.addEventListener("submit", (e) => {
    e.preventDefault();
    const text = askInput.value.trim();
    if (text) {
      send({ type: "text", text });  // shown in her bubble
      if (native) native.postMessage({ ask: text });  // the app hands it to Freefall as a request
    }
    askInput.value = "";
    setAsk(false);
  });
  document.addEventListener("keydown", (e) => {
    if (e.key === "Escape") {
      if (!ask.classList.contains("hidden")) setAsk(false);
      else { stopSpeaking(); hideBubble(); }
    }
  });
  // Any click unlocks audio in browsers that need a gesture first.
  document.addEventListener("pointerdown", () => { try { ctx().resume(); } catch (_) {} });
})();
