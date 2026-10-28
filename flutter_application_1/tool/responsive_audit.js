// Responsive audit (emulators only). Usage, from flutter_application_1/:
//   1. cd functions && firebase emulators:start --only auth,firestore,functions --project demo-aqualink
//   2. FIRESTORE_EMULATOR_HOST=127.0.0.1:8080 node --import tsx test/e2e/seed_ui.ts
//   3. flutter run -d web-server --web-port 8090 --dart-define=USE_EMULATORS=true
//   4. FLUTTER_ROOT=<sdk> node tool/responsive_audit.js   [ROLE=admin] [ONLY=390x844,...]
// Fresh signed-in context per role × viewport; roles run in parallel. Writes
// screenshots to build/responsive/ and layout errors to build/responsive/report.json.
// CanvasKit and the Firebase JS SDK are served locally (no CDN access needed).
// Zoom Z at W×H == CSS viewport (W/Z)×(H/Z) at deviceScaleFactor Z (that's what browser zoom does).
const { chromium } = require('playwright'); // npm i -g playwright (or NODE_PATH)
const fs = require('fs');
const path = require('path');
const OUT = path.join(__dirname, '..', 'build', 'responsive');
fs.mkdirSync(OUT, { recursive: true });
const base = [[1280,720],[1366,768],[1440,900],[1536,864],[1920,1080]];
const sizes = [];
for (const [w,h] of base) for (const z of [1, 1.25, 1.5]) sizes.push({ name: `${w}x${h}${z>1?'@'+Math.round(z*100):''}`, w: Math.round(w/z), h: Math.round(h/z), z });
sizes.push({ name: '390x844', w: 390, h: 844, z: 3 }, { name: '820x1180', w: 820, h: 1180, z: 2 });
const only = process.env.ONLY ? process.env.ONLY.split(',') : null;
const roles = {
  admin: { url: '/admin?login=admin@e2e.test', screens: ['dashboard','orders','qr','delivery','inventory','customers','inbox','sms','analytics','expenses','logbook','staff','archive','audit','resets','payments'] },
  staff: { url: '/staff?login=staff@e2e.test', screens: ['dashboard','orders','delivery','customers','qr','logbook'] },
  cust:  { url: '/?login=cust@e2e.test', screens: ['home','order','gallons','history','track','rewards','messages','profile'] },
};
const CK = path.join(process.env.FLUTTER_ROOT || '', 'bin/cache/flutter_web_sdk/canvaskit/');
const FB = path.join(__dirname, '..', 'functions/node_modules/firebase/');
async function newCtx(browser, s) {
  const ctx = await browser.newContext({ serviceWorkers: 'block', viewport: { width: s.w, height: s.h }, deviceScaleFactor: Math.min(s.z, 2) });
  await ctx.route(/gstatic\.com\/flutter-canvaskit\//, (r) => {
    const rel = new URL(r.request().url()).pathname.split('/').slice(3).join('/');
    r.fulfill({ path: CK + rel, contentType: rel.endsWith('.wasm') ? 'application/wasm' : 'text/javascript' });
  });
  await ctx.route(/gstatic\.com\/firebasejs\//, (r) => {
    const parts = new URL(r.request().url()).pathname.split('/');
    const body = fs.readFileSync(FB + parts[3], 'utf8').replaceAll('/firebasejs/11.10.0/', '/firebasejs/' + parts[2] + '/');
    r.fulfill({ body, contentType: 'text/javascript' });
  });
  await ctx.route(/fonts\.(googleapis|gstatic)\.com/, (r) => r.abort());
  return ctx;
}
(async () => {
  const browser = await chromium.launch();
  const report = [];
  await Promise.all(Object.entries(roles).map(async ([role, cfg]) => {
    if (process.env.ROLE && process.env.ROLE !== role) return;
    for (const s of sizes) {
      if (only && !only.includes(s.name)) continue;
      const ctx = await newCtx(browser, s);
      const page = await ctx.newPage();
      let errs = [];
      page.on('pageerror', (e) => errs.push('pageerror: ' + String(e).slice(0, 200)));
      await page.goto('http://127.0.0.1:8090' + cfg.url);
      await page.waitForFunction(() => typeof window.__alGo === 'function' && window.__alUid() !== '', null, { timeout: 240000 });
      await page.waitForTimeout(6000);
      for (const scr of cfg.screens) {
        await page.evaluate((id) => window.__alGo(id), scr);
        await page.waitForTimeout(2000);
        errs = errs.concat((await page.evaluate(() => window.__alErrors())).split('\n').filter(Boolean));
        if (!(await page.evaluate(() => window.__alUid()))) errs.push('NOT SIGNED IN');
        await page.screenshot({ path: `${OUT}/${role}-${scr}-${s.name}.png` });
        if (errs.length) report.push({ role, screen: scr, size: s.name, errs: [...new Set(errs)] });
        process.stdout.write(errs.length ? 'X' : '.');
        errs = [];
      }
      await ctx.close();
    }
  }));
  await browser.close();
  fs.writeFileSync(path.join(OUT, 'report.json'), JSON.stringify(report, null, 1));
  console.log('\nissues', report.length);
})();
