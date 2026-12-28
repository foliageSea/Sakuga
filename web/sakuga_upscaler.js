// WebGPU video super-resolution for Sakuga Web:
// - WebGPU + anime4k-webgpu (lazy-loaded) in secure contexts (HTTPS / loopback)
(function () {
  'use strict';

  var ANIME4K_URL = 'vendor/anime4k-webgpu/1.0.0/index.js';
  var MAX_OUTPUT_EDGE = 3840;
  var backendProbePromise = null;
  var anime4kLoadPromise = null;

  function detectBackend() {
    if (backendProbePromise) return backendProbePromise;
    backendProbePromise = (async function () {
      if (window.isSecureContext && navigator.gpu) {
        try {
          var adapter = await navigator.gpu.requestAdapter({
            powerPreference: 'high-performance',
          });
          if (adapter) return 'webgpu';
        } catch (_) {
          // WebGPU unavailable.
        }
      }
      return 'none';
    })();
    return backendProbePromise;
  }

  function loadAnime4K() {
    if (window['anime4k-webgpu']) {
      return Promise.resolve(window['anime4k-webgpu']);
    }
    if (anime4kLoadPromise) return anime4kLoadPromise;
    anime4kLoadPromise = new Promise(function (resolve, reject) {
      var script = document.createElement('script');
      script.src = new URL(ANIME4K_URL, document.baseURI).href;
      script.async = true;
      script.onload = function () {
        var lib = window['anime4k-webgpu'];
        if (lib) {
          resolve(lib);
        } else {
          anime4kLoadPromise = null;
          reject(new Error('anime4k-webgpu did not register global module'));
        }
      };
      script.onerror = function () {
        anime4kLoadPromise = null;
        script.remove();
        reject(new Error('Failed to load anime4k-webgpu'));
      };
      document.head.appendChild(script);
    });
    return anime4kLoadPromise;
  }

  function computeTargetSize(video, canvas) {
    var vw = video.videoWidth | 0;
    var vh = video.videoHeight | 0;
    if (vw <= 0 || vh <= 0) return null;

    var rect = canvas.getBoundingClientRect();
    var dpr = Math.min(window.devicePixelRatio || 1, 2);
    var dispW = rect.width > 0 ? Math.round(rect.width * dpr) : vw * 2;
    var dispH = rect.height > 0 ? Math.round(rect.height * dpr) : vh * 2;

    var scale = Math.min(dispW / vw, dispH / vh);
    if (!Number.isFinite(scale) || scale <= 0) scale = 1;
    scale = Math.max(1, Math.min(2, scale));

    var targetW = Math.max(vw, Math.round(vw * scale));
    var targetH = Math.max(vh, Math.round(vh * scale));

    var longest = Math.max(targetW, targetH);
    if (longest > MAX_OUTPUT_EDGE) {
      var cap = MAX_OUTPUT_EDGE / longest;
      targetW = Math.max(1, Math.round(targetW * cap));
      targetH = Math.max(1, Math.round(targetH * cap));
    }
    return {
      vw: vw,
      vh: vh,
      targetW: targetW,
      targetH: targetH,
    };
  }

  var WEBGPU_BLIT_WGSL = [
    'struct VSOut {',
    '  @builtin(position) pos: vec4<f32>,',
    '  @location(0) uv: vec2<f32>,',
    '};',
    '@vertex fn vsMain(@builtin(vertex_index) idx: u32) -> VSOut {',
    '  var p = array<vec2<f32>, 3>(',
    '    vec2<f32>(-1.0, -1.0),',
    '    vec2<f32>(3.0, -1.0),',
    '    vec2<f32>(-1.0, 3.0)',
    '  );',
    '  var u = array<vec2<f32>, 3>(',
    '    vec2<f32>(0.0, 1.0),',
    '    vec2<f32>(2.0, 1.0),',
    '    vec2<f32>(0.0, -1.0)',
    '  );',
    '  var out: VSOut;',
    '  out.pos = vec4<f32>(p[idx], 0.0, 1.0);',
    '  out.uv = u[idx];',
    '  return out;',
    '}',
    '@group(0) @binding(0) var blitSampler: sampler;',
    '@group(0) @binding(1) var blitTex: texture_2d<f32>;',
    '@fragment fn fsMain(in: VSOut) -> @location(0) vec4<f32> {',
    '  return textureSample(blitTex, blitSampler, in.uv);',
    '}',
  ].join('\n');

  async function createWebGPUBackend(video, canvas, initialMode, onLost) {
    if (!window.isSecureContext || !navigator.gpu) {
      throw new Error('WebGPU unavailable');
    }
    var results = await Promise.all([
      navigator.gpu.requestAdapter({ powerPreference: 'high-performance' }),
      loadAnime4K(),
    ]);
    var adapter = results[0];
    var lib = results[1];
    if (!adapter) throw new Error('No WebGPU adapter');

    var device = await adapter.requestDevice();
    var context = canvas.getContext('webgpu');
    if (!context) {
      device.destroy();
      throw new Error('Could not create WebGPU canvas context');
    }
    var format = navigator.gpu.getPreferredCanvasFormat();
    context.configure({
      device: device,
      format: format,
      alphaMode: 'opaque',
    });

    var blitModule = device.createShaderModule({ code: WEBGPU_BLIT_WGSL });
    var blitPipeline = device.createRenderPipeline({
      layout: 'auto',
      vertex: { module: blitModule, entryPoint: 'vsMain' },
      fragment: {
        module: blitModule,
        entryPoint: 'fsMain',
        targets: [{ format: format }],
      },
      primitive: { topology: 'triangle-list' },
    });
    var sampler = device.createSampler({
      magFilter: 'linear',
      minFilter: 'linear',
    });

    var mode = initialMode;
    var destroyed = false;
    var inputTexture = null;
    var pipelines = null;
    var blitBindGroup = null;
    var currentSpec = null;

    device.lost.then(function () {
      if (!destroyed && onLost) onLost('webgpu-device-lost');
    });

    function collectTextures(list, seen) {
      if (!list) return;
      for (var i = 0; i < list.length; i++) {
        var p = list[i];
        if (!p) continue;
        if (typeof p.getOutputTexture === 'function') {
          try {
            var t = p.getOutputTexture();
            if (t) seen.add(t);
          } catch (_) {}
        }
        if (Array.isArray(p.pipelines)) {
          collectTextures(p.pipelines, seen);
        }
      }
    }

    function releasePipelines() {
      if (pipelines) {
        var seen = new Set();
        collectTextures(pipelines, seen);
        seen.forEach(function (tex) {
          if (tex && tex !== inputTexture && typeof tex.destroy === 'function') {
            try {
              tex.destroy();
            } catch (_) {}
          }
        });
      }
      if (inputTexture) {
        try {
          inputTexture.destroy();
        } catch (_) {}
        inputTexture = null;
      }
      pipelines = null;
      blitBindGroup = null;
      currentSpec = null;
    }

    function buildPipelines(spec) {
      releasePipelines();
      canvas.width = spec.targetW;
      canvas.height = spec.targetH;

      inputTexture = device.createTexture({
        size: [spec.vw, spec.vh, 1],
        format: 'rgba16float',
        usage:
          GPUTextureUsage.TEXTURE_BINDING |
          GPUTextureUsage.COPY_DST |
          GPUTextureUsage.RENDER_ATTACHMENT,
      });

      var built = [];
      if (mode === 'quality' && lib.ModeA) {
        built.push(
          new lib.ModeA({
            device: device,
            inputTexture: inputTexture,
            nativeDimensions: { width: spec.vw, height: spec.vh },
            targetDimensions: { width: spec.targetW, height: spec.targetH },
          })
        );
      } else {
        var tex = inputTexture;
        if (lib.ClampHighlights) {
          var clamp = new lib.ClampHighlights({
            device: device,
            inputTexture: tex,
          });
          built.push(clamp);
          tex = clamp.getOutputTexture();
        }
        var restore = new lib.CNNM({ device: device, inputTexture: tex });
        built.push(restore);
        tex = restore.getOutputTexture();
        if (
          spec.targetW > spec.vw * 1.2 &&
          spec.targetH > spec.vh * 1.2 &&
          lib.CNNx2M
        ) {
          var upscale = new lib.CNNx2M({ device: device, inputTexture: tex });
          built.push(upscale);
        }
      }

      pipelines = built;
      var outputTexture = built[built.length - 1].getOutputTexture();
      blitBindGroup = device.createBindGroup({
        layout: blitPipeline.getBindGroupLayout(0),
        entries: [
          { binding: 0, resource: sampler },
          { binding: 1, resource: outputTexture.createView() },
        ],
      });
      currentSpec = {
        vw: spec.vw,
        vh: spec.vh,
        targetW: spec.targetW,
        targetH: spec.targetH,
        mode: mode,
      };
    }

    function renderFrame() {
      if (destroyed) return false;
      if (video.readyState < 2) return false;
      var spec = computeTargetSize(video, canvas);
      if (!spec) return false;
      if (
        !currentSpec ||
        currentSpec.vw !== spec.vw ||
        currentSpec.vh !== spec.vh ||
        currentSpec.targetW !== spec.targetW ||
        currentSpec.targetH !== spec.targetH ||
        currentSpec.mode !== mode
      ) {
        buildPipelines(spec);
      }
      if (!inputTexture || !pipelines || !blitBindGroup) return false;

      device.queue.copyExternalImageToTexture(
        { source: video },
        { texture: inputTexture },
        [spec.vw, spec.vh]
      );
      var encoder = device.createCommandEncoder();
      for (var i = 0; i < pipelines.length; i++) {
        pipelines[i].pass(encoder);
      }
      var pass = encoder.beginRenderPass({
        colorAttachments: [
          {
            view: context.getCurrentTexture().createView(),
            clearValue: { r: 0, g: 0, b: 0, a: 1 },
            loadOp: 'clear',
            storeOp: 'store',
          },
        ],
      });
      pass.setPipeline(blitPipeline);
      pass.setBindGroup(0, blitBindGroup);
      pass.draw(3);
      pass.end();
      device.queue.submit([encoder.finish()]);
      return true;
    }

    return {
      backend: 'webgpu',
      setMode: function (nextMode) {
        mode = nextMode;
      },
      renderFrame: renderFrame,
      destroy: function () {
        if (destroyed) return;
        destroyed = true;
        releasePipelines();
        try {
          context.unconfigure();
        } catch (_) {}
        try {
          device.destroy();
        } catch (_) {}
      },
    };
  }

  async function createSession(video, canvas, initialMode, onLost) {
    var preferred = await detectBackend();
    if (preferred !== 'webgpu') {
      throw new Error('WebGPU unavailable');
    }
    var renderer = await createWebGPUBackend(video, canvas, initialMode, onLost);

    var destroyed = false;
    var rvfcId = null;
    var rafId = null;
    var lastTime = -1;
    var hasRvfc = typeof video.requestVideoFrameCallback === 'function';

    function safeRender() {
      if (destroyed) return false;
      try {
        return renderer.renderFrame();
      } catch (_) {
        if (!destroyed && onLost) onLost('render-error');
        return false;
      }
    }

    function onVideoFrame() {
      rvfcId = null;
      if (destroyed) return;
      safeRender();
      if (!destroyed) {
        rvfcId = video.requestVideoFrameCallback(onVideoFrame);
      }
    }

    function onRaf() {
      rafId = null;
      if (destroyed) return;
      if (!video.paused && video.currentTime !== lastTime) {
        lastTime = video.currentTime;
        safeRender();
      }
      if (!destroyed) {
        rafId = window.requestAnimationFrame(onRaf);
      }
    }

    function redrawSoon() {
      lastTime = -1;
      safeRender();
    }

    var events = ['loadeddata', 'seeked', 'resize', 'play'];
    for (var i = 0; i < events.length; i++) {
      video.addEventListener(events[i], redrawSoon);
    }

    var resizeObserver = null;
    if (typeof ResizeObserver === 'function') {
      resizeObserver = new ResizeObserver(redrawSoon);
      resizeObserver.observe(canvas);
    }

    safeRender();
    if (hasRvfc) {
      rvfcId = video.requestVideoFrameCallback(onVideoFrame);
    } else {
      rafId = window.requestAnimationFrame(onRaf);
    }

    return {
      backend: renderer.backend,
      setMode: function (nextMode) {
        if (destroyed) return;
        renderer.setMode(nextMode);
        redrawSoon();
      },
      renderNow: function () {
        return safeRender();
      },
      captureFrame: function (ctx2d, dx, dy, dw, dh) {
        if (destroyed) return false;
        if (!safeRender()) return false;
        try {
          ctx2d.drawImage(canvas, dx, dy, dw, dh);
          return true;
        } catch (_) {
          return false;
        }
      },
      destroy: function () {
        if (destroyed) return;
        destroyed = true;
        if (rvfcId !== null && typeof video.cancelVideoFrameCallback === 'function') {
          try {
            video.cancelVideoFrameCallback(rvfcId);
          } catch (_) {}
          rvfcId = null;
        }
        if (rafId !== null) {
          window.cancelAnimationFrame(rafId);
          rafId = null;
        }
        if (resizeObserver) {
          resizeObserver.disconnect();
          resizeObserver = null;
        }
        for (var j = 0; j < events.length; j++) {
          video.removeEventListener(events[j], redrawSoon);
        }
        renderer.destroy();
      },
    };
  }

  window.SakugaUpscaler = {
    detectBackend: detectBackend,
    create: createSession,
  };
})();
