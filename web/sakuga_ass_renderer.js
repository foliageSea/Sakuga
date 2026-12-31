// Native ASS/SSA subtitle renderer for Sakuga Web powered by JASSUB (libass WASM).
// Lazy-loads vendor/jassub/1.8.8/jassub.umd.js only when an ASS/SSA track is selected.
(function () {
  'use strict';

  var JASSUB_BASE = 'vendor/jassub/1.8.8/';
  var JASSUB_SCRIPT_URL = JASSUB_BASE + 'jassub.umd.js';
  var JASSUB_WORKER_URL = JASSUB_BASE + 'jassub-worker.js';
  var JASSUB_WASM_URL = JASSUB_BASE + 'jassub-worker.wasm';
  var JASSUB_MODERN_WASM_URL = JASSUB_BASE + 'jassub-worker-modern.wasm';
  var JASSUB_DEFAULT_FONT_URL = JASSUB_BASE + 'default.woff2';
  var MISANS_FONT_URL = 'assets/assets/MiSans-Regular.ttf';

  var PRESCALE_FACTOR = 1.0;
  var PRESCALE_HEIGHT_LIMIT = 1080;
  var MAX_RENDER_HEIGHT = 1440;
  var INIT_TIMEOUT_MS = 15000;
  var FETCH_TIMEOUT_MS = 12000;

  var jassubLoadPromise = null;

  function resolveUrl(rel) {
    return new URL(rel, document.baseURI).href;
  }

  function isSupported() {
    return (
      typeof window !== 'undefined' &&
      typeof Worker !== 'undefined' &&
      typeof WebAssembly !== 'undefined'
    );
  }

  function loadJassub() {
    if (window.JASSUB) {
      return Promise.resolve(window.JASSUB.default || window.JASSUB);
    }
    if (jassubLoadPromise) return jassubLoadPromise;
    jassubLoadPromise = new Promise(function (resolve, reject) {
      var script = document.createElement('script');
      script.src = resolveUrl(JASSUB_SCRIPT_URL);
      script.async = true;
      script.onload = function () {
        var ctor = window.JASSUB && (window.JASSUB.default || window.JASSUB);
        if (typeof ctor === 'function') {
          resolve(ctor);
        } else {
          jassubLoadPromise = null;
          reject(new Error('JASSUB did not register global constructor'));
        }
      };
      script.onerror = function () {
        jassubLoadPromise = null;
        script.remove();
        reject(new Error('Failed to load JASSUB runtime'));
      };
      document.head.appendChild(script);
    });
    return jassubLoadPromise;
  }

  function computeLayout(video, objectFit) {
    var boxW = video.offsetWidth || video.clientWidth || 0;
    var boxH = video.offsetHeight || video.clientHeight || 0;
    if (boxW <= 0 || boxH <= 0) {
      return { width: 0, height: 0, left: 0, top: 0 };
    }
    var vw = video.videoWidth || 0;
    var vh = video.videoHeight || 0;
    if (vw <= 0 || vh <= 0 || objectFit === 'fill') {
      return { width: boxW, height: boxH, left: 0, top: 0 };
    }
    var videoRatio = vw / vh;
    var boxRatio = boxW / boxH;
    var w = boxW;
    var h = boxH;
    if (objectFit === 'cover') {
      if (boxRatio > videoRatio) {
        h = Math.round(boxW / videoRatio);
      } else {
        w = Math.round(boxH * videoRatio);
      }
    } else {
      // Default: contain
      if (boxRatio > videoRatio) {
        w = Math.round(boxH * videoRatio);
      } else {
        h = Math.round(boxW / videoRatio);
      }
    }
    var left = Math.round((boxW - w) / 2);
    var top = Math.round((boxH - h) / 2);
    return { width: w, height: h, left: left, top: top };
  }

  function computeRenderSize(cssW, cssH) {
    if (cssW <= 0 || cssH <= 0) return { width: 0, height: 0 };
    var dpr = Math.min(window.devicePixelRatio || 1, 2);
    var h = cssH * dpr;
    if (h * PRESCALE_FACTOR <= PRESCALE_HEIGHT_LIMIT) {
      h = h * PRESCALE_FACTOR;
    } else if (h < PRESCALE_HEIGHT_LIMIT) {
      h = PRESCALE_HEIGHT_LIMIT;
    }
    if (MAX_RENDER_HEIGHT > 0 && h > MAX_RENDER_HEIGHT) {
      h = MAX_RENDER_HEIGHT;
    }
    var w = cssW * (h / cssH);
    return {
      width: Math.max(1, Math.round(w)),
      height: Math.max(1, Math.round(h)),
    };
  }

  async function fetchSubtitleText(url) {
    var controller =
      typeof AbortController !== 'undefined' ? new AbortController() : null;
    var timer = controller
      ? setTimeout(function () {
          controller.abort();
        }, FETCH_TIMEOUT_MS)
      : null;
    try {
      var response = await fetch(url, {
        credentials: 'same-origin',
        signal: controller ? controller.signal : undefined,
      });
      if (!response.ok) {
        throw new Error('Subtitle fetch failed with status ' + response.status);
      }
      var text = await response.text();
      if (!text || !text.trim()) {
        throw new Error('Empty ASS subtitle payload');
      }
      return text;
    } finally {
      if (timer !== null) clearTimeout(timer);
    }
  }

  async function createSession(video, canvas, subUrl, options) {
    if (!isSupported()) {
      throw new Error('Browser does not support Worker/WebAssembly');
    }
    options = options || {};
    var currentFit = options.objectFit || 'contain';
    var onError = typeof options.onError === 'function' ? options.onError : null;

    var results = await Promise.all([
      loadJassub(),
      fetchSubtitleText(subUrl),
    ]);
    var JASSUB = results[0];
    var subContent = results[1];

    var destroyed = false;
    var visible = true;
    var instance = null;
    var timeOffset =
      typeof options.timeOffset === 'number' ? options.timeOffset : 0;

    canvas.style.position = 'absolute';
    canvas.style.pointerEvents = 'none';
    canvas.style.display = 'block';

    // Pre-size the canvas before constructing JASSUB so the initial render
    // already targets the fitted video dimensions instead of default 300x150.
    var initialLayout = computeLayout(video, currentFit);
    if (initialLayout.width > 0 && initialLayout.height > 0) {
      var initialRender = computeRenderSize(
        initialLayout.width,
        initialLayout.height
      );
      canvas.width = initialRender.width;
      canvas.height = initialRender.height;
      canvas.style.width = initialLayout.width + 'px';
      canvas.style.height = initialLayout.height + 'px';
      canvas.style.left = initialLayout.left + 'px';
      canvas.style.top = initialLayout.top + 'px';
    }

    var availableFonts = {
      misans: resolveUrl(MISANS_FONT_URL),
      'liberation sans': resolveUrl(JASSUB_DEFAULT_FONT_URL),
    };

    var initOpts = {
      video: video,
      canvas: canvas,
      subContent: subContent,
      workerUrl: resolveUrl(JASSUB_WORKER_URL),
      wasmUrl: resolveUrl(JASSUB_WASM_URL),
      modernWasmUrl: resolveUrl(JASSUB_MODERN_WASM_URL),
      availableFonts: availableFonts,
      fallbackFont: 'misans',
      useLocalFonts: false,
      asyncRender: typeof createImageBitmap !== 'undefined',
      offscreenRender: false,
      onDemandRender: true,
      blendMode: 'js',
      prescaleFactor: PRESCALE_FACTOR,
      prescaleHeightLimit: PRESCALE_HEIGHT_LIMIT,
      maxRenderHeight: MAX_RENDER_HEIGHT,
      timeOffset: timeOffset,
    };

    instance = new JASSUB(initOpts);

    // Override resize so custom canvas positioning and contain/cover/fill modes
    // stay aligned with the <video> / WebGPU upscaler canvas.
    var originalResize = instance.resize.bind(instance);
    var retryTimer = null;
    function syncLayout(force) {
      if (destroyed || !instance) return;
      var layout = computeLayout(video, currentFit);
      canvas.style.width = layout.width + 'px';
      canvas.style.height = layout.height + 'px';
      canvas.style.left = layout.left + 'px';
      canvas.style.top = layout.top + 'px';
      if (layout.width <= 0 || layout.height <= 0) return;
      var render = computeRenderSize(layout.width, layout.height);
      var wantForce = force === true || video.paused;
      try {
        originalResize(
          render.width,
          render.height,
          layout.top,
          layout.left,
          wantForce
        );
        if (wantForce && instance.busy) {
          // If the worker is mid-render (e.g. initial boot demand), retry once
          // it settles so paused or static frames never stay blank.
          if (retryTimer !== null) clearTimeout(retryTimer);
          retryTimer = setTimeout(function () {
            retryTimer = null;
            if (!destroyed && instance) {
              if (!instance.busy) {
                syncLayout(true);
              } else {
                instance.setCurrentTime(
                  video.paused,
                  (video.currentTime || 0) + timeOffset,
                  video.playbackRate || 1
                );
              }
            }
          }, 80);
        } else if (wantForce) {
          instance.setCurrentTime(
            video.paused,
            (video.currentTime || 0) + timeOffset,
            video.playbackRate || 1
          );
        }
      } catch (_) {
        // Ignore transient resize errors during teardown.
      }
    }

    instance.resize = function (width, height, top, left, force) {
      if (typeof width === 'number' && width > 0 && typeof height === 'number' && height > 0) {
        originalResize(width, height, top || 0, left || 0, force);
        return;
      }
      syncLayout(force === true);
    };

    var handleMetadata = function () {
      syncLayout(true);
    };
    video.addEventListener('loadedmetadata', handleMetadata);
    video.addEventListener('resize', handleMetadata);

    await new Promise(function (resolve, reject) {
      var settled = false;
      var timer = setTimeout(function () {
        if (settled) return;
        settled = true;
        cleanupInitListeners();
        reject(new Error('JASSUB initialization timed out'));
      }, INIT_TIMEOUT_MS);

      function cleanupInitListeners() {
        clearTimeout(timer);
        instance.removeEventListener('ready', onReady);
        instance.removeEventListener('error', onInitError);
      }

      function onReady() {
        if (settled) return;
        settled = true;
        cleanupInitListeners();
        resolve();
      }

      function onInitError(evt) {
        if (settled) return;
        settled = true;
        cleanupInitListeners();
        var msg = (evt && evt.error && evt.error.message) || 'JASSUB worker error';
        reject(new Error(msg));
      }

      instance.addEventListener('ready', onReady);
      instance.addEventListener('error', onInitError);
    }).catch(function (err) {
      destroyed = true;
      video.removeEventListener('loadedmetadata', handleMetadata);
      video.removeEventListener('resize', handleMetadata);
      try {
        instance.destroy();
      } catch (_) {}
      throw err;
    });

    var runtimeErrorHandler = function (evt) {
      if (destroyed) return;
      var msg = (evt && evt.error && evt.error.message) || 'JASSUB runtime error';
      if (onError) onError(msg);
    };
    instance.addEventListener('error', runtimeErrorHandler);

    syncLayout(true);

    return {
      setTrackByUrl: async function (nextUrl) {
        if (destroyed) return;
        var nextContent = await fetchSubtitleText(nextUrl);
        if (destroyed) return;
        instance.setTrack(nextContent);
        syncLayout(true);
      },
      setObjectFit: function (fit) {
        if (destroyed) return;
        currentFit = fit || 'contain';
        syncLayout(true);
      },
      setVisible: function (nextVisible) {
        if (destroyed) return;
        visible = !!nextVisible;
        canvas.style.display = visible ? 'block' : 'none';
        if (visible) syncLayout(true);
      },
      resize: function () {
        syncLayout(true);
      },
      captureFrame: function (ctx, dx, dy, dw, dh) {
        if (destroyed || !visible) return false;
        if (!canvas || canvas.width <= 0 || canvas.height <= 0) return false;
        try {
          ctx.drawImage(canvas, dx, dy, dw, dh);
          return true;
        } catch (_) {
          return false;
        }
      },
      destroy: function () {
        if (destroyed) return;
        destroyed = true;
        if (retryTimer !== null) {
          clearTimeout(retryTimer);
          retryTimer = null;
        }
        video.removeEventListener('loadedmetadata', handleMetadata);
        video.removeEventListener('resize', handleMetadata);
        try {
          instance.removeEventListener('error', runtimeErrorHandler);
        } catch (_) {}
        try {
          instance.destroy();
        } catch (_) {}
        instance = null;
      },
    };
  }

  window.SakugaAssRenderer = {
    isSupported: isSupported,
    create: createSession,
  };
})();
