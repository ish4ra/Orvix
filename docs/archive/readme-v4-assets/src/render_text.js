// Renders a short line of Sinhala text to a transparent PNG with the font bundled in
// assets/fonts, so README artwork shows correctly shaped Sinhala on any viewer.
// usage: node render_text.js <out.png> "<text>" <fontPx>
const { chromium } = require('playwright'); const path = require('path');
(async () => {
  const [out, text, px] = process.argv.slice(2);
  const font = path.resolve(__dirname, '../../../assets/fonts/NotoSansSinhala-Regular.ttf');
  const b = await chromium.launch();
  const p = await b.newPage({ deviceScaleFactor: 2 });
  await p.setContent(`<style>@font-face{font-family:S;src:url(file://${font})}
    body{margin:0;background:transparent}
    span{display:inline-block;padding:6px 10px;font:${px}px/1.25 S;color:#fff;text-shadow:0 2px 8px rgba(0,0,0,.95),0 0 2px #000}</style>
    <span id="t">${text}</span>`);
  await p.evaluate(() => document.fonts.ready);
  await (await p.$('#t')).screenshot({ path: out, omitBackground: true });
  await b.close();
})();
