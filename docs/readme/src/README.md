# README artwork sources

Everything in `docs/readme/` is generated from this folder. Run from the repository root.

| Output | Source | Command |
|---|---|---|
| `nav/`, `chapters/`, `posters/`, `support/` and the other `*.svg` | `build_svgs.py`, `build_svgs_2.py`, `build_svgs_3.py`, `icons.json` | `python3 docs/readme/src/build_svgs.py` |
| `hero.webp`, `hero-still.webp` | `hero.html` | `cd docs/readme/src && node render_raster.js hero.html ../hero.webp ../hero-still.webp 1600 860 6000 15 2200` |
| `sinhala-cue.png` (embedded in the AI Sinhala poster) | `render_text.js` with `assets/fonts/NotoSansSinhala-Regular.ttf` | `cd docs/readme/src && node render_text.js sinhala-cue.png "ඔයා කොහෙද යන්නේ?" 30` |
| `ai-sinhala.webp`, `ai-sinhala-still.webp` | `ai-sinhala.html` | `cd docs/readme/src && Q=80 node render_raster.js ai-sinhala.html ../ai-sinhala.webp ../ai-sinhala-still.webp 1400 640 8000 12 5200` |

Requirements: Python 3 with Pillow, Node.js with Playwright (Chromium), and ffmpeg built with libwebp.

Rules the artwork follows:

- Earlier versions of the README and all of its artwork are kept verbatim in `docs/archive/` (`readme-v1-assets/`, `readme-v2-assets/`).
- The Orvix logo is never redrawn. It only appears as pixels from `assets/branding/tv_banner.png` and `assets/branding/orvix_logo.png`, cropped and scaled uniformly.
- SVGs are self-contained: no scripts and no external requests. Animations start from a visible state, so a viewer that does not animate still shows a complete image, and `prefers-reduced-motion` stops them.
- Every animation in the raster scenes divides the loop length, so the WebP files loop seamlessly.
- Platform logos in `icons.json` come from Simple Icons 13.21.0 (CC0-1.0). Brand names and logos belong to their owners.
- Release facts drawn into the artwork (versions, dates, counts) are a December 2026 snapshot; update them with the README.
