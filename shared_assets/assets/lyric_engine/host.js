(() => {
  "use strict";
  const params = new URLSearchParams(location.search);
  const native = params.get("native") === "1";
  function bounded(name, fallback, min, max) {
    const raw = params.get(name);
    if (raw == null || raw === "") return fallback;
    const value = Number(raw);
    if (!Number.isFinite(value)) return fallback;
    return Math.min(max, Math.max(min, value));
  }
  const renderScale = bounded("scale", 1, 0.25, 1.5);
  const rawFps = Number(params.get("fps"));
  const fpsCap = params.get("fps") == null || !Number.isFinite(rawFps)
    ? 60
    : rawFps === 0
      ? 0
      : Math.min(240, Math.max(30, Math.round(rawFps)));
  const effects = params.get("effects") !== "0";

  // The lyric engine sizes its WebGL canvases from ResizeObserver's physical
  // pixel box. Scaling that box down is the least invasive way to render at a
  // lower internal resolution while keeping the CSS layout unchanged.
  if (Math.abs(renderScale - 1) > 0.001 && typeof ResizeObserver === "function") {
    const NativeResizeObserver = ResizeObserver;
    window.ResizeObserver = class extends NativeResizeObserver {
      constructor(callback) {
        super((entries, observer) => callback(entries.map(entry => {
          const source = entry.devicePixelContentBoxSize && entry.devicePixelContentBoxSize[0];
          const dpr = Math.max(1, window.devicePixelRatio || 1);
          const width = source ? source.inlineSize : entry.contentRect.width * dpr;
          const height = source ? source.blockSize : entry.contentRect.height * dpr;
          const scaled = {
            inlineSize: Math.max(1, Math.round(width * renderScale)),
            blockSize: Math.max(1, Math.round(height * renderScale))
          };
          return new Proxy(entry, {
            get(target, property) {
              if (property === "devicePixelContentBoxSize") return [scaled];
              return target[property];
            }
          });
        }), observer));
      }
    };
  }

  // A soft frame cap. Cancellation stays correct because each virtual id owns
  // the current native request id instead of returning a changing handle. The
  // last rendered timestamp is tracked per callback: a shared timestamp would
  // let whichever callback runs first in a frame starve every other animation
  // callback forever.
  if (fpsCap > 0) {
    const nativeRequest = window.requestAnimationFrame.bind(window);
    const nativeCancel = window.cancelAnimationFrame.bind(window);
    const interval = 1000 / fpsCap;
    let nextId = 1;
    const frames = new Map();
    window.requestAnimationFrame = callback => {
      const id = nextId++;
      const state = { native: 0, cancelled: false, lastFrame: 0 };
      const tick = timestamp => {
        if (state.cancelled) return;
        if (timestamp - state.lastFrame >= interval - 0.5) {
          state.lastFrame = timestamp;
          frames.delete(id);
          callback(timestamp);
        } else {
          state.native = nativeRequest(tick);
        }
      };
      state.native = nativeRequest(tick);
      frames.set(id, state);
      return id;
    };
    window.cancelAnimationFrame = id => {
      const state = frames.get(id);
      if (!state) return;
      state.cancelled = true;
      nativeCancel(state.native);
      frames.delete(id);
    };
  }

  if (!effects) {
    document.documentElement.classList.add("neko-lite");
    document.documentElement.setAttribute(
      "data-reduce-motion",
      "lattice transitionOverlay collectionMorph monetBackground uiMicroMotion settingsScroll"
    );
    const style = document.createElement("style");
    style.textContent = `
      html.neko-lite *, html.neko-lite *::before, html.neko-lite *::after {
        backdrop-filter: none !important;
        -webkit-backdrop-filter: none !important;
        filter: none !important;
        box-shadow: none !important;
      }
    `;
    (document.head || document.documentElement).appendChild(style);
  }

  // The app window already shows track info, so only the style picker stays.
  const embedded = params.get("embedded") === "1";
  const bridge = embedded ? window.chrome?.webview : null;
  if (embedded) document.documentElement.classList.add("embedded", "lyrics-status");
  const status = document.getElementById("status");
  const title = document.getElementById("track");
  const mode = document.getElementById("mode");
  const root = document.getElementById("root");
  let pageReady = false;
  let startupFailed = false;
  let snapshot = null;
  let disconnected = false;
  let timer;
  let polling = false;
  let sentLyricsKey = null;
  let sentLyrics = null;

  const cjk = "\\u3040-\\u30ff\\u3400-\\u9fff\\uf900-\\ufaff\\uac00-\\ud7af";
  const tokenPattern = new RegExp(`[${cjk}]\\s*|[^\\s${cjk}]+\\s*|\\s+`, "g");

  // The engine animates word by word, so plain LRC lines get evenly spaced
  // synthetic word timings; otherwise they would never become visible.
  function timedWords(line) {
    const text = String(line.fullText || "");
    const tokens = text.match(tokenPattern) || [];
    const weight = tokens.reduce((sum, token) => sum + Math.max(1, token.trim().length), 0);
    if (!weight) return [];
    const start = Number(line.startTime) || 0;
    const end = Math.max(start + 0.001, Number(line.endTime) || start + 5);
    const span = Math.min(end - start, 1 + weight * 0.3);
    let cursor = start;
    return tokens.map(token => {
      const length = span * Math.max(1, token.trim().length) / weight;
      const word = { text: token, startTime: cursor, endTime: cursor + length };
      cursor += length;
      return word;
    });
  }

  function withWordTimings(lyrics) {
    if (!lyrics || !Array.isArray(lyrics.lines)) return lyrics;
    return {
      ...lyrics,
      lines: lyrics.lines.map(line => Array.isArray(line.words) && line.words.length
        ? line
        : { ...line, words: timedWords(line) })
    };
  }

  function failStartup() {
    if (!embedded || pageReady || startupFailed) return;
    startupFailed = true;
    status.textContent = "动态歌词页面加载失败";
    document.documentElement.classList.add("lyrics-status");
    bridge?.postMessage("neko-lyrics-failed");
  }

  window.addEventListener("error", event => {
    if (event.target instanceof HTMLScriptElement && event.target.type === "module") {
      failStartup();
    }
  }, true);

  function render() {
    if (!snapshot || startupFailed) return;
    const hidden = document.hidden || disconnected;
    const { lyrics, ...rest } = snapshot;
    const lyricsKey = JSON.stringify([snapshot.track?.seed ?? null, lyrics ?? null]);
    if (lyricsKey !== sentLyricsKey) {
      sentLyricsKey = lyricsKey;
      sentLyrics = withWordTimings(lyrics ?? null);
    }
    const update = {
      ...rest,
      lyrics: sentLyrics,
      clock: { ...snapshot.clock, playing: !hidden && snapshot.clock.playing },
      appearance: {
        ...snapshot.appearance,
        mode: mode.value,
        transparent: true,
        isDaylight: false,
        staticMode: hidden || !snapshot.clock.playing,
        lyricsFontStyle: { fontFamily: "Neko CJK" },
        subtitleFontStyle: { fontFamily: "Neko CJK" }
      }
    };
    title.textContent = snapshot.track
      ? [snapshot.track.name, snapshot.track.artist].filter(Boolean).join(" · ")
      : "NekoPlayer";
    const hasLyrics = Boolean(lyrics?.lines?.length);
    if (window.__pony?.ready) {
      try {
        window.__pony.push(update);
      } catch (error) {
        if (!embedded || pageReady) throw error;
        failStartup();
        return;
      }
      if (!pageReady && !disconnected && root.clientWidth && root.clientHeight &&
          (!hasLyrics || root.childElementCount)) {
        pageReady = true;
        bridge?.postMessage("neko-lyrics-ready");
      }
    } else {
      window.__ponyPending = update;
    }
    status.textContent = disconnected ? "播放器已断开，歌词已暂停"
      : !snapshot.track ? "尚未播放"
      : !hasLyrics ? "当前歌曲暂无歌词"
      : embedded && !pageReady ? "正在加载动态歌词…"
      : snapshot.clock.playing ? "同步播放中" : "已暂停";
    if (embedded) {
      document.documentElement.classList.toggle("lyrics-status",
        !pageReady || disconnected || !snapshot.track || !hasLyrics);
    }
    document.title = "NekoPlayer · 动态歌词";
  }

  window.nekoLyrics = {
    push(value) {
      if (!value || typeof value !== "object" || !value.clock) return;
      snapshot = value;
      disconnected = false;
      render();
    },
    suspend() {
      disconnected = true;
      render();
    }
  };

  async function poll() {
    clearTimeout(timer);
    if (polling) return;
    polling = true;
    if (!document.hidden && !startupFailed) {
      const abort = new AbortController();
      const deadline = setTimeout(() => abort.abort(), 4000);
      try {
        const response = await fetch("./state.json", {
          cache: "no-store",
          credentials: "omit",
          signal: abort.signal
        });
        if (!response.ok) throw new Error("Disconnected");
        window.nekoLyrics.push(await response.json());
      } catch (_) {
        window.nekoLyrics.suspend();
        if (!snapshot) status.textContent = "未连接播放器，请从播放器重新打开";
      } finally {
        clearTimeout(deadline);
      }
    }
    polling = false;
    if (!startupFailed) timer = setTimeout(poll, document.hidden || disconnected ? 2000 : 500);
  }

  mode.addEventListener("change", render);
  document.addEventListener("visibilitychange", () => {
    render();
    if (!native) void poll();
  });
  if (!native) void poll();
})();
