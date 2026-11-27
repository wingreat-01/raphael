{{flutter_js}}
{{flutter_build_config}}

// - No Flutter service worker: raphael_sw.js handles offline caching and the
//   cross-origin isolation the offline language model needs.
// - Renderer files (CanvasKit / Skwasm) are loaded from this app, not a CDN,
//   so RAPHAEL can start without internet.
_flutter.loader.load({
  config: { canvasKitBaseUrl: 'canvaskit/' },
});
