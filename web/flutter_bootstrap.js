{{flutter_js}}
{{flutter_build_config}}

// No serviceWorkerSettings: browser requests must always reach the gateway.
_flutter.loader.load({
  config: {
    canvasKitBaseUrl: new URL('canvaskit/', document.baseURI).href,
    fontFallbackBaseUrl: new URL('vendor/flutter-fonts/', document.baseURI).href,
  },
});
