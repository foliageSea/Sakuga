// Sakuga Official Website — Cinematic Video Hero Controller

(() => {
  // =========================================================================
  // 1. Floating Navigation Scrim Transition
  // =========================================================================
  const nav = document.getElementById('site-nav');
  if (nav) {
    const updateNav = () => {
      nav.classList.toggle('is-scrolled', window.scrollY > 32);
    };
    window.addEventListener('scroll', updateNav, { passive: true });
    updateNav();
  }

  // =========================================================================
  // 2. Cinematic Video Hero: Poster-first LCP, IO Lazy Load, Graceful Fallback
  // =========================================================================
  const video = document.getElementById('hero-video');
  const toggleBtn = document.getElementById('hero-toggle');
  const toggleIcon = document.getElementById('hero-toggle-icon');
  const toggleLabel = document.getElementById('hero-toggle-label');
  const statusText = document.getElementById('hero-status');

  const PLAY_SVG =
    '<svg viewBox="0 0 24 24" fill="currentColor"><path d="M8 5.5v13l11-6.5-11-6.5z"/></svg>';
  const PAUSE_SVG =
    '<svg viewBox="0 0 24 24" fill="currentColor"><rect x="7" y="5.5" width="3.6" height="13" rx="1"/><rect x="13.4" y="5.5" width="3.6" height="13" rx="1"/></svg>';

  if (video && toggleBtn && toggleIcon && toggleLabel && statusText) {
    const reducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)');
    const mobileQuery = window.matchMedia('(max-width: 767px), (pointer: coarse)');
    const connection = navigator.connection || navigator.mozConnection || navigator.webkitConnection;
    const saveData = Boolean(connection && connection.saveData);

    let hasLoaded = false;
    let userPaused = false;
    let isHeroVisible = false;

    const shouldSkipAutoplay = () => reducedMotion.matches || saveData || mobileQuery.matches;

    const getFallbackReason = () => {
      if (saveData) return '省流模式 · 仅显示海报静帧';
      if (reducedMotion.matches) return '减弱动态模式 · 海报静帧';
      if (mobileQuery.matches) return '移动端节能 · 海报静帧';
      return '原创概念场景 · 已暂停';
    };

    const syncUI = (playing) => {
      toggleBtn.setAttribute('aria-pressed', playing ? 'true' : 'false');
      toggleBtn.setAttribute('aria-label', playing ? '暂停首屏背景影像' : '播放首屏背景影像');
      toggleIcon.innerHTML = playing ? PAUSE_SVG : PLAY_SVG;
      toggleLabel.textContent = playing ? '暂停背景影像' : '播放背景影像';
      statusText.textContent = playing ? '原创概念场景 · 静音循环中' : getFallbackReason();
    };

    const startVideo = () => {
      if (!hasLoaded) {
        hasLoaded = true;
        video.load();
      }
      const playPromise = video.play();
      if (playPromise && typeof playPromise.then === 'function') {
        playPromise
          .then(() => syncUI(true))
          .catch(() => syncUI(false));
      } else {
        syncUI(!video.paused);
      }
    };

    const pauseVideo = () => {
      video.pause();
      syncUI(false);
    };

    // Initial state: poster visible immediately, zero video download before IO
    syncUI(false);

    // IntersectionObserver: only load & play when hero is in viewport
    if ('IntersectionObserver' in window) {
      const io = new IntersectionObserver(
        ([entry]) => {
          isHeroVisible = entry.isIntersecting;
          if (entry.isIntersecting) {
            if (!userPaused && !shouldSkipAutoplay()) {
              startVideo();
            }
          } else if (hasLoaded && !video.paused) {
            video.pause();
            syncUI(false);
          }
        },
        { threshold: 0.25 }
      );
      io.observe(video);
    } else if (!shouldSkipAutoplay()) {
      startVideo();
    }

    // Manual Play / Pause toggle (user always retains control, even in fallback modes)
    toggleBtn.addEventListener('click', () => {
      if (video.paused) {
        userPaused = false;
        startVideo();
      } else {
        userPaused = true;
        pauseVideo();
      }
    });

    // React dynamically if OS reduced-motion preference changes
    reducedMotion.addEventListener('change', () => {
      if (reducedMotion.matches) {
        pauseVideo();
      } else if (isHeroVisible && !userPaused && !shouldSkipAutoplay()) {
        startVideo();
      }
    });
  }

  // =========================================================================
  // 3. Super-Resolution Before/After Comparison & Shader Selector
  // =========================================================================
  const comparison = document.getElementById('comparison');
  const slider = document.getElementById('comparison-slider');
  const shaderBadge = document.getElementById('compare-shader-badge');
  const shaderSummary = document.getElementById('shader-summary');
  const shaderTabs = document.querySelectorAll('[data-shader]');
  const shaderCards = document.querySelectorAll('[data-shader-card]');

  const SHADERS = {
    anime4k: {
      badge: 'Anime4K 增强示意',
      summary:
        '<strong>Anime4K（效率 / 质量）</strong> — 面向动画与低码率老番，线条锐利直观；Web 端支持 WebGPU 实时运行。',
    },
    artcnn: {
      badge: 'ArtCNN 增强示意',
      summary:
        '<strong>ArtCNN（C4F16 / C4F32）</strong> — 面向高码率番剧，还原更自然克制，兼顾细节与柔和观感。',
    },
    fsrcnnx: {
      badge: 'FSRCNNX 增强示意',
      summary:
        '<strong>FSRCNNX（8-0-4-1 / 16-0-4-1）</strong> — 面向真人电影与通用实拍，保留皮肤纹理与胶片颗粒。',
    },
  };

  if (comparison && slider) {
    const updateComparison = () => {
      comparison.style.setProperty('--pos', `${slider.value}%`);
    };
    slider.addEventListener('input', updateComparison);
    updateComparison();
  }

  const selectShader = (key) => {
    const spec = SHADERS[key];
    if (!spec) return;
    if (shaderBadge) shaderBadge.textContent = spec.badge;
    if (shaderSummary) shaderSummary.innerHTML = spec.summary;
    shaderTabs.forEach((tab) => {
      const active = tab.dataset.shader === key;
      tab.classList.toggle('is-active', active);
      tab.setAttribute('aria-selected', active ? 'true' : 'false');
    });
    shaderCards.forEach((card) => {
      card.classList.toggle('is-active', card.dataset.shaderCard === key);
    });
  };

  shaderTabs.forEach((tab) => {
    tab.addEventListener('click', () => selectShader(tab.dataset.shader));
  });
  shaderCards.forEach((card) => {
    card.addEventListener('click', () => selectShader(card.dataset.shaderCard));
  });

  // =========================================================================
  // 4. Docker Image Copy Helper
  // =========================================================================
  const copyBtn = document.getElementById('copy-docker-btn');
  if (copyBtn) {
    let resetTimer = null;
    copyBtn.addEventListener('click', async () => {
      const text = copyBtn.dataset.copy || 'ghcr.io/foliagesea/sakuga';
      try {
        await navigator.clipboard.writeText(text);
        copyBtn.textContent = '已复制镜像地址';
      } catch {
        const area = document.createElement('textarea');
        area.value = text;
        area.style.position = 'fixed';
        area.style.opacity = '0';
        document.body.appendChild(area);
        area.select();
        document.execCommand('copy');
        document.body.removeChild(area);
        copyBtn.textContent = '已复制镜像地址';
      }
      if (resetTimer) window.clearTimeout(resetTimer);
      resetTimer = window.setTimeout(() => {
        copyBtn.textContent = '复制镜像地址';
      }, 2200);
    });
  }
})();
