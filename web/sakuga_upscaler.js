// Dual-backend video super-resolution for Sakuga Web:
// - WebGPU + anime4k-webgpu (lazy-loaded) in secure contexts (HTTPS / loopback)
// - WebGL2 Contrast Adaptive Sharpening fallback on plain HTTP or non-WebGPU browsers
(function () {
  'use strict';

  var ANIME4K_URL = 'vendor/anime4k-webgpu/1.0.0/index.js';
  var MAX_OUTPUT_EDGE = 3840;
  var backendProbePromise = null;
  var anime4kLoadPromise = null;

  function detectWebGL2() {
    try {
      var probe = document.createElement('canvas');
      var gl = probe.getContext('webgl2', {
        alpha: false,
        antialias: false,
        depth: false,
        stencil: false,
        powerPreference: 'high-performance',
      });
      if (!gl) return false;
      var ext = gl.getExtension('WEBGL_lose_context');
      if (ext) ext.loseContext();
      return true;
    } catch (_) {
      return false;
    }
  }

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
          // Fall through to WebGL2 probe.
        }
      }
      return detectWebGL2() ? 'webgl2' : 'none';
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

  var WEBGL2_VERT = [
    '#version 300 es',
    'out vec2 vUv;',
    'void main() {',
    '  vec2 p = vec2((gl_VertexID == 1) ? 3.0 : -1.0, (gl_VertexID == 2) ? 3.0 : -1.0);',
    '  vUv = p * 0.5 + 0.5;',
    '  gl_Position = vec4(p, 0.0, 1.0);',
    '}',
  ].join('\n');

  // Contrast Adaptive Sharpening (CAS-inspired) + optional subtle luma edge
  // clarity in quality mode. Works in non-secure HTTP contexts via WebGL2.
  var WEBGL2_FRAG = [
    '#version 300 es',
    'precision highp float;',
    'uniform sampler2D uTex;',
    'uniform vec2 uTexel;',
    'uniform float uSharpness;',
    'uniform float uEdgeBoost;',
    'in vec2 vUv;',
    'out vec4 fragColor;',
    'float luma(vec3 c) { return dot(c, vec3(0.299, 0.587, 0.114)); }',
    'void main() {',
    '  vec3 e = texture(uTex, vUv).rgb;',
    '  vec3 b = texture(uTex, vUv + vec2(0.0, -uTexel.y)).rgb;',
    '  vec3 d = texture(uTex, vUv + vec2(-uTexel.x, 0.0)).rgb;',
    '  vec3 f = texture(uTex, vUv + vec2(uTexel.x, 0.0)).rgb;',
    '  vec3 h = texture(uTex, vUv + vec2(0.0, uTexel.y)).rgb;',
    '  vec3 mn = min(min(min(d, e), min(f, b)), h);',
    '  vec3 mx = max(max(max(d, e), max(f, b)), h);',
    '  if (uEdgeBoost > 0.0) {',
    '    vec3 a = texture(uTex, vUv + vec2(-uTexel.x, -uTexel.y)).rgb;',
    '    vec3 c = texture(uTex, vUv + vec2(uTexel.x, -uTexel.y)).rgb;',
    '    vec3 g = texture(uTex, vUv + vec2(-uTexel.x, uTexel.y)).rgb;',
    '    vec3 i = texture(uTex, vUv + vec2(uTexel.x, uTexel.y)).rgb;',
    '    vec3 mn2 = min(mn, min(min(a, c), min(g, i)));',
    '    vec3 mx2 = max(mx, max(max(a, c), max(g, i)));',
    '    mn = 0.5 * (mn + mn2);',
    '    mx = 0.5 * (mx + mx2);',
    '  }',
    '  vec3 rcpMx = 1.0 / max(mx, vec3(1e-4));',
    '  vec3 amp = clamp(min(mn, 1.0 - mx) * rcpMx, 0.0, 1.0);',
    '  amp = sqrt(amp);',
    '  float peak = -1.0 / mix(8.0, 5.0, uSharpness);',
    '  vec3 w = amp * peak;',
    '  vec3 rcpW = 1.0 / (1.0 + 4.0 * w);',
    '  vec3 outColor = clamp(((b + d + f + h) * w + e) * rcpW, 0.0, 1.0);',
    '  if (uEdgeBoost > 0.0) {',
    '    float le = luma(outColor);',
    '    float avg = 0.25 * (luma(b) + luma(d) + luma(f) + luma(h));',
    '    float diff = clamp(le - avg, -0.12, 0.12);',
    '    outColor = clamp(outColor + vec3(diff * uEdgeBoost), 0.0, 1.0);',
    '  }',
    '  fragColor = vec4(outColor, 1.0);',
    '}',
  ].join('\n');

  function compileShader(gl, type, source) {
    var shader = gl.createShader(type);
    gl.shaderSource(shader, source);
    gl.compileShader(shader);
    if (!gl.getShaderParameter(shader, gl.COMPILE_STATUS)) {
      var log = gl.getShaderInfoLog(shader);
      gl.deleteShader(shader);
      throw new Error('WebGL2 shader compile failed: ' + log);
    }
    return shader;
  }

  function createWebGL2Backend(video, canvas, initialMode, onLost) {
    var gl = canvas.getContext('webgl2', {
      alpha: false,
      antialias: false,
      depth: false,
      stencil: false,
      preserveDrawingBuffer: false,
      powerPreference: 'high-performance',
    });
    if (!gl) throw new Error('WebGL2 unavailable');

    var vs = compileShader(gl, gl.VERTEX_SHADER, WEBGL2_VERT);
    var fs = compileShader(gl, gl.FRAGMENT_SHADER, WEBGL2_FRAG);
    var program = gl.createProgram();
    gl.attachShader(program, vs);
    gl.attachShader(program, fs);
    gl.linkProgram(program);
    gl.deleteShader(vs);
    gl.deleteShader(fs);
    if (!gl.getProgramParameter(program, gl.LINK_STATUS)) {
      var log = gl.getProgramInfoLog(program);
      gl.deleteProgram(program);
      throw new Error('WebGL2 program link failed: ' + log);
    }

    var vao = gl.createVertexArray();
    var texture = gl.createTexture();
    gl.bindTexture(gl.TEXTURE_2D, texture);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);

    var uTex = gl.getUniformLocation(program, 'uTex');
    var uTexel = gl.getUniformLocation(program, 'uTexel');
    var uSharpness = gl.getUniformLocation(program, 'uSharpness');
    var uEdgeBoost = gl.getUniformLocation(program, 'uEdgeBoost');

    var mode = initialMode;
    var destroyed = false;

    function handleContextLost(event) {
      event.preventDefault();
      if (!destroyed && onLost) onLost('webgl2-context-lost');
    }
    canvas.addEventListener('webglcontextlost', handleContextLost, false);

    function renderFrame() {
      if (destroyed || gl.isContextLost()) return false;
      if (video.readyState < 2) return false;
      var spec = computeTargetSize(video, canvas);
      if (!spec) return false;
      if (canvas.width !== spec.targetW || canvas.height !== spec.targetH) {
        canvas.width = spec.targetW;
        canvas.height = spec.targetH;
      }

      gl.viewport(0, 0, canvas.width, canvas.height);
      gl.useProgram(program);
      gl.bindVertexArray(vao);
      gl.activeTexture(gl.TEXTURE0);
      gl.bindTexture(gl.TEXTURE_2D, texture);
      gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, true);
      gl.texImage2D(
        gl.TEXTURE_2D,
        0,
        gl.RGBA,
        gl.RGBA,
        gl.UNSIGNED_BYTE,
        video
      );
      gl.uniform1i(uTex, 0);
      gl.uniform2f(uTexel, 1.0 / spec.vw, 1.0 / spec.vh);
      gl.uniform1f(uSharpness, mode === 'quality' ? 0.85 : 0.5);
      gl.uniform1f(uEdgeBoost, mode === 'quality' ? 0.35 : 0.0);
      gl.drawArrays(gl.TRIANGLES, 0, 3);
      return true;
    }

    return {
      backend: 'webgl2',
      setMode: function (nextMode) {
        mode = nextMode;
      },
      renderFrame: renderFrame,
      destroy: function () {
        if (destroyed) return;
        destroyed = true;
        canvas.removeEventListener('webglcontextlost', handleContextLost, false);
        try {
          gl.deleteTexture(texture);
          gl.deleteVertexArray(vao);
          gl.deleteProgram(program);
          var ext = gl.getExtension('WEBGL_lose_context');
          if (ext) ext.loseContext();
        } catch (_) {}
      },
    };
  }

  async function createSession(video, canvas, initialMode, onLost) {
    var renderer = null;
    var preferred = await detectBackend();
    if (preferred === 'webgpu') {
      try {
        renderer = await createWebGPUBackend(video, canvas, initialMode, onLost);
      } catch (_) {
        // Fallback seamlessly to WebGL2 if WebGPU adapter/device/script fails.
        renderer = createWebGL2Backend(video, canvas, initialMode, onLost);
      }
    } else if (preferred === 'webgl2') {
      renderer = createWebGL2Backend(video, canvas, initialMode, onLost);
    } else {
      throw new Error('No GPU backend available');
    }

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
