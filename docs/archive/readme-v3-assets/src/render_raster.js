// Renders an animated HTML scene to an animated WebP plus a still frame.
// usage: node render_raster.js <scene.html> <out.webp> <still.webp> <width> <height> <loopMs> <fps> <stillMs> [scale]
// Requires Playwright (Chromium) and ffmpeg with libwebp.
const { chromium } = require('playwright');
const { execFileSync } = require('child_process');
const fs = require('fs'), path = require('path'), os = require('os');
(async () => {
  const [scene, out, still, w, h, loopMs, fps, stillMs, scale = '1'] = process.argv.slice(2);
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'orvix-frames-'));
  const browser = await chromium.launch();
  const page = await browser.newPage({ viewport: { width: +w, height: +h }, deviceScaleFactor: +scale });
  await page.goto('file://' + path.resolve(scene));
  await page.evaluate(() => document.fonts.ready);
  await page.waitForTimeout(300);
  const n = Math.round(+loopMs / 1000 * +fps);
  for (let i = 0; i < n; i++) {
    await page.evaluate(ms => window.setFrame(ms), i * (+loopMs / n));
    await page.screenshot({ path: path.join(tmp, `f${String(i).padStart(4, '0')}.png`) });
  }
  await page.evaluate(ms => window.setFrame(ms), +stillMs);
  await page.screenshot({ path: path.join(tmp, 'still.png') });
  await browser.close();
  execFileSync('ffmpeg', ['-y', '-loglevel', 'error', '-framerate', fps, '-i', path.join(tmp, 'f%04d.png'),
    '-c:v', 'libwebp_anim', '-loop', '0', '-quality', process.env.Q || '82', '-compression_level', '6', '-preset', 'picture', out]);
  execFileSync('ffmpeg', ['-y', '-loglevel', 'error', '-i', path.join(tmp, 'still.png'), '-c:v', 'libwebp', '-quality', '90', still]);
  fs.rmSync(tmp, { recursive: true, force: true });
  console.log(out, fs.statSync(out).size, still, fs.statSync(still).size, 'frames', n);
})();
