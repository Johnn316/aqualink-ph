{{flutter_js}}
{{flutter_build_config}}

// Custom bootstrap: serviceWorkerSettings intentionally omitted.
// The default generated bootstrap registers a service worker that reloads the
// page on version mismatch. With no reload in the registration flow, omitting
// serviceWorkerSettings prevents any SW-triggered extra reload entirely.
_flutter.loader.load({
  onEntrypointLoaded: async function(engineInitializer) {
    const appRunner = await engineInitializer.initializeEngine();
    await appRunner.runApp();
  },
});
