{{flutter_js}}
{{flutter_build_config}}

// Custom bootstrap: serviceWorkerSettings intentionally omitted.
// The default generated bootstrap passes serviceWorkerVersion which causes the
// service worker to reload the page whenever it detects a version mismatch —
// producing a second reload after the explicit post-registration reload in
// login_screen.dart. Without serviceWorkerSettings the SW is not registered
// so only the one explicit reload happens.
_flutter.loader.load({
  onEntrypointLoaded: async function(engineInitializer) {
    const appRunner = await engineInitializer.initializeEngine();
    await appRunner.runApp();
  },
});
