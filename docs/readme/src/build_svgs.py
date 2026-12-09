#!/usr/bin/env python3
"""Generate the Orvix README artwork (docs/readme/*.svg).

Design system: cinematic dark panels, Orvix lime (#B9FF45, from lib/app.dart),
Inter / JetBrains Mono with system fallbacks, film-strip and projector motifs.

Rules every asset follows:
- self-contained: no scripts, no external requests (embedded rasters are data URIs)
- every animation uses fill-mode "both" on a visible base state, so a viewer that
  does not animate still shows a complete, readable image
- prefers-reduced-motion stops CSS animation and hides moving SMIL elements
- the Orvix logo is only ever embedded as pixels from assets/branding, never redrawn

Run from the repository root:  python3 docs/readme/src/build_svgs.py
"""
import base64
import io
import json
import math
import os
from html import escape

from PIL import Image

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..', '..'))
OUT = os.path.join(ROOT, 'docs', 'readme')
ICONS = json.load(open(os.path.join(os.path.dirname(__file__), 'icons.json')))

# ---------------------------------------------------------------- palette ---
LIME, LIME2, LIME3 = '#B9FF45', '#CBFF75', '#E9FFC8'
INK, MUTED, DIM = '#EEF5DC', '#A3B597', '#6E8A5E'
BG0, BG1, CARD, CARD2, LINE = '#030503', '#0A110A', '#0D160B', '#111D0E', '#263B18'
AMBER, CORAL, SKY, VIOLET = '#FFC857', '#FF8A7A', '#7FD4FF', '#B9A6FF'
SANS = "Inter, 'Segoe UI', -apple-system, BlinkMacSystemFont, 'Helvetica Neue', Arial, sans-serif"
DISPLAY = "'Inter Display', Inter, 'Segoe UI', -apple-system, BlinkMacSystemFont, 'Helvetica Neue', Arial, sans-serif"
MONO = "'JetBrains Mono', ui-monospace, SFMono-Regular, 'Cascadia Code', Menlo, Consolas, monospace"

BASE_CSS = f"""
.sans {{ font-family: {SANS}; }} .disp {{ font-family: {DISPLAY}; }} .mono {{ font-family: {MONO}; }}
@media (prefers-reduced-motion: reduce) {{ * {{ animation: none !important; }} .motion {{ display: none; }} }}
"""


def e(s):
    return escape(str(s), quote=True)


def write(name, content):
    path = os.path.join(OUT, name)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'w', encoding='utf-8') as f:
        f.write(content)
    return path


def doc(w, h, body, title, desc='', css='', defs='', radius=24, frame=True, bg=True):
    """Wrap a body in a framed, rounded dark panel."""
    clip = f'<clipPath id="frame"><rect width="{w}" height="{h}" rx="{radius}"/></clipPath>'
    bgfill = ''
    if bg:
        bgfill = (f'<rect width="{w}" height="{h}" fill="url(#panel)"/>'
                  f'<rect width="{w}" height="{h}" fill="url(#grain)" opacity=".55"/>')
    border = (f'<rect x=".75" y=".75" width="{w - 1.5}" height="{h - 1.5}" rx="{radius - .75}" fill="none" '
              f'stroke="{LIME}" stroke-opacity=".18" stroke-width="1.5"/>') if frame else ''
    return f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {w} {h}" width="{w}" height="{h}" role="img" aria-labelledby="t d">
<title id="t">{e(title)}</title>
<desc id="d">{e(desc or title)}</desc>
<defs>
{clip}
<linearGradient id="panel" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#0B140A"/><stop offset=".55" stop-color="#060A05"/><stop offset="1" stop-color="#0A1307"/></linearGradient>
<pattern id="grain" width="24" height="24" patternUnits="userSpaceOnUse"><circle cx="2" cy="2" r=".9" fill="{LIME}" fill-opacity=".05"/><circle cx="14" cy="13" r=".7" fill="{LIME}" fill-opacity=".035"/></pattern>
<filter id="glow" x="-50%" y="-50%" width="200%" height="200%"><feGaussianBlur stdDeviation="6"/></filter>
<filter id="soft" x="-50%" y="-50%" width="200%" height="200%"><feGaussianBlur stdDeviation="2.2"/></filter>
{defs}
</defs>
<style>{BASE_CSS}{css}</style>
<g clip-path="url(#frame)">
{bgfill}
{body}
</g>
{border}
</svg>
"""


def icon(slug, x, y, size, fill):
    """Place a 24x24 Simple Icons path at (x, y) scaled to size."""
    p = ICONS[slug]['path']
    s = size / 24
    return f'<path transform="translate({x} {y}) scale({s:.4f})" d="{p}" fill="{fill}"/>'


def png_data_uri(path, size=None, box=None, jpeg=False):
    """Embed authentic artwork as a data URI (cropped and uniformly scaled only)."""
    im = Image.open(path).convert('RGBA')
    if box:
        im = im.crop(box)
    if size:
        im.thumbnail(size, Image.LANCZOS)
    buf = io.BytesIO()
    if jpeg:
        im.convert('RGB').save(buf, 'JPEG', quality=93, optimize=True)
        return 'data:image/jpeg;base64,' + base64.b64encode(buf.getvalue()).decode(), im.size
    im.save(buf, 'PNG', optimize=True)
    return 'data:image/png;base64,' + base64.b64encode(buf.getvalue()).decode(), im.size


def wrap(text, n):
    words, lines, cur = text.split(), [], ''
    for w_ in words:
        if len(cur) + len(w_) + (1 if cur else 0) > n:
            lines.append(cur)
            cur = w_
        else:
            cur = (cur + ' ' + w_).strip()
    if cur:
        lines.append(cur)
    return lines


# ------------------------------------------------------------- nav tiles ---
# A 3 x 3 index of the README's chapters. Static on purpose: no sheen, no motion.
NAV = [
    ('01', 'Get Orvix', 'Downloads · channels · signing'),
    ('02', 'Experience', 'Fourteen features, up close'),
    ('03', 'How it works', 'Pipeline · flows · Free P2P'),
    ('04', 'Platforms', 'Five builds, side by side'),
    ('05', 'Status', 'Shipped · beta · roadmap'),
    ('06', 'Architecture', 'Layers · engines · backend'),
    ('07', 'Developers', 'Build · validate · release'),
    ('08', 'Trust', 'Privacy · security · license'),
    ('09', 'Support', 'Community and support'),
]


def nav_tile(num, label, sub):
    """Compact chapter tile: number, heading and description. No arrow, no motion."""
    w, h = 300, 72
    body = f"""
<rect x=".75" y=".75" width="{w - 1.5}" height="{h - 1.5}" rx="13" fill="url(#tile)" stroke="{LIME}" stroke-opacity=".22" stroke-width="1.5"/>
<rect x="20" y="1" width="{w - 40}" height="1.2" fill="url(#hair)"/>
<text x="20" y="24" class="mono" font-size="12" font-weight="700" letter-spacing="1.8" fill="{LIME}">{num}</text>
<rect x="44" y="19.5" width="16" height="1.4" rx=".7" fill="{LIME}" fill-opacity=".4"/>
<text x="19.5" y="46" class="disp" font-size="22" font-weight="700" letter-spacing="-.4" fill="{INK}">{e(label)}</text>
<text x="20" y="62" class="sans" font-size="12.5" fill="{MUTED}">{e(sub)}</text>
"""
    defs = (f'<linearGradient id="tile" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#111C0D"/><stop offset="1" stop-color="#090F07"/></linearGradient>'
            f'<linearGradient id="hair" x1="0" x2="1"><stop offset="0" stop-color="{LIME}" stop-opacity="0"/><stop offset=".5" stop-color="{LIME}" stop-opacity=".45"/><stop offset="1" stop-color="{LIME}" stop-opacity="0"/></linearGradient>')
    return f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {w} {h}" width="{w}" height="{h}" role="img" aria-label="{e(num + ' ' + label + ': ' + sub)}">
<defs>{defs}</defs><style>.sans {{ font-family: {SANS}; }} .disp {{ font-family: {DISPLAY}; }} .mono {{ font-family: {MONO}; }}</style>
{body}</svg>
"""


def nav_tile_phone(num, label, sub):
    """The same tile for screens under 600 px: same content, larger type, wrapped description."""
    w, h = 300, 186
    if ' · ' in sub:  # break after a separator, never before one
        parts, lines, cur = sub.split(' · '), [], ''
        for part in parts:
            cand = f'{cur} · {part}' if cur else part
            if cur and len(cand) > 19:
                lines.append(cur + ' ·')
                cur = part
            else:
                cur = cand
        lines.append(cur)
    else:
        lines = wrap(sub, 19)
    desc = ''.join(f'<text x="22" y="{134 + k * 28}" class="sans" font-size="23" fill="{MUTED}">{e(l)}</text>' for k, l in enumerate(lines[:2]))
    body = f"""
<rect x="1" y="1" width="{w - 2}" height="{h - 2}" rx="20" fill="url(#tile)" stroke="{LIME}" stroke-opacity=".24" stroke-width="2"/>
<rect x="22" y="1" width="{w - 44}" height="1.6" fill="url(#hair)"/>
<text x="22" y="40" class="mono" font-size="20" font-weight="700" letter-spacing="2" fill="{LIME}">{num}</text>
<text x="21" y="92" class="disp" font-size="35" font-weight="700" letter-spacing="-.6" fill="{INK}">{e(label)}</text>
{desc}
"""
    defs = (f'<linearGradient id="tile" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#111C0D"/><stop offset="1" stop-color="#090F07"/></linearGradient>'
            f'<linearGradient id="hair" x1="0" x2="1"><stop offset="0" stop-color="{LIME}" stop-opacity="0"/><stop offset=".5" stop-color="{LIME}" stop-opacity=".45"/><stop offset="1" stop-color="{LIME}" stop-opacity="0"/></linearGradient>')
    return f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {w} {h}" width="{w}" height="{h}" role="img" aria-label="{e(num + ' ' + label + ': ' + sub)}">
<defs>{defs}</defs><style>.sans {{ font-family: {SANS}; }} .disp {{ font-family: {DISPLAY}; }} .mono {{ font-family: {MONO}; }}</style>
{body}</svg>
"""


# ------------------------------------------------------------- marquee ---
def marquee():
    """Release status panel: two channels side by side, hairline borders, one quiet light."""
    w, h = 1200, 210
    body = f"""
<rect width="{w}" height="{h}" fill="url(#base)"/>
<rect width="{w}" height="{h}" fill="url(#grain)" opacity=".5"/>
<rect x="0" y="0" width="{w}" height="1.5" fill="url(#topline)"/>
<rect x="0" y="0" width="{w}" height="{h}" fill="url(#lift)"/>

<text x="48" y="50" class="mono" font-size="12.5" font-weight="700" letter-spacing="4.2" fill="{DIM}">RELEASE CHANNELS</text>
<text x="{w - 48}" y="50" text-anchor="end" class="mono" font-size="12" letter-spacing="2.4" fill="{DIM}">SNAPSHOT · DECEMBER 2026</text>
<line x1="48" y1="66" x2="{w - 48}" y2="66" stroke="{LIME}" stroke-opacity=".12"/>

<g transform="translate(48 0)">
  <circle cx="7" cy="104" r="5" fill="{LIME}"/>
  <circle cx="7" cy="104" r="5" fill="none" stroke="{LIME}" stroke-width="1.5" class="ring"/>
  <text x="24" y="109" class="mono" font-size="13" font-weight="700" letter-spacing="3.4" fill="{LIME}">NOW SHOWING</text>
  <text x="0" y="158" class="disp" font-size="46" font-weight="760" letter-spacing="-1.4" fill="{INK}">Orvix v0.7.9</text>
  <rect x="430" y="89" width="84" height="30" rx="15" fill="{LIME}" fill-opacity=".12" stroke="{LIME}" stroke-opacity=".55"/>
  <text x="472" y="109" text-anchor="middle" class="mono" font-size="12.5" font-weight="800" letter-spacing="2" fill="{LIME}">STABLE</text>
  <text x="0" y="188" class="sans" font-size="15" fill="{MUTED}">Released 11 Oct 2026 · all ten files, all five platforms</text>
</g>

<line x1="604" y1="88" x2="604" y2="190" stroke="{LIME}" stroke-opacity=".14"/>

<g transform="translate(646 0)">
  <circle cx="7" cy="104" r="5" fill="none" stroke="{AMBER}" stroke-width="1.6"/>
  <text x="24" y="109" class="mono" font-size="13" font-weight="700" letter-spacing="3.4" fill="{AMBER}">IN PREVIEW</text>
  <text x="0" y="158" class="disp" font-size="46" font-weight="760" letter-spacing="-1.4" fill="{INK}">v0.7.10-beta.4</text>
  <rect x="378" y="89" width="128" height="30" rx="15" fill="{AMBER}" fill-opacity=".10" stroke="{AMBER}" stroke-opacity=".55"/>
  <text x="442" y="109" text-anchor="middle" class="mono" font-size="12.5" font-weight="800" letter-spacing="2" fill="{AMBER}">PUBLIC BETA</text>
  <text x="0" y="188" class="sans" font-size="15" fill="{MUTED}">Released 14 Oct 2026 · Android TV redesign, rebuilt updater</text>
</g>
<rect x="0" y="0" width="420" height="{h}" fill="url(#sheen)" class="sheen"/>
"""
    css = f"""
.ring {{ transform-box: fill-box; transform-origin: center; animation: ring 4s ease-out infinite both; }}
@keyframes ring {{ 0% {{ transform: scale(1); opacity: .7; }} 70%,100% {{ transform: scale(2.6); opacity: 0; }} }}
.sheen {{ animation: sheen 14s ease-in-out infinite both; }}
@keyframes sheen {{ 0%,70% {{ transform: translateX(-460px); }} 100% {{ transform: translateX(1260px); }} }}
"""
    defs = (f'<linearGradient id="base" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#0D160B"/><stop offset="1" stop-color="#070B06"/></linearGradient>'
            f'<linearGradient id="topline" x1="0" x2="1"><stop offset="0" stop-color="{LIME}" stop-opacity="0"/><stop offset=".5" stop-color="{LIME}" stop-opacity=".7"/><stop offset="1" stop-color="{LIME}" stop-opacity="0"/></linearGradient>'
            f'<radialGradient id="lift" cx=".25" cy="0" r=".8"><stop offset="0" stop-color="{LIME}" stop-opacity=".07"/><stop offset="1" stop-color="{LIME}" stop-opacity="0"/></radialGradient>'
            '<linearGradient id="sheen" x1="0" x2="1"><stop offset="0" stop-color="#fff" stop-opacity="0"/><stop offset=".5" stop-color="#fff" stop-opacity=".025"/><stop offset="1" stop-color="#fff" stop-opacity="0"/></linearGradient>')
    return doc(w, h, body, 'Now showing: Orvix v0.7.9 stable; in preview: v0.7.10-beta.4 public beta',
               'Release status panel. Stable v0.7.9 released 11 October 2026 with all ten files on all five platforms; public beta v0.7.10-beta.4 released 14 October 2026 with the Android TV redesign and rebuilt updater. Snapshot as of December 2026.',
               css, defs, radius=20)


# -------------------------------------------------------- chapter cards ---
CHAPTERS = [
    ('01', 'GET ORVIX', 'Get Orvix', 'Ten official files, five screens, one trusted source.'),
    ('02', 'THE EXPERIENCE', 'Everything Orvix does', 'From "what should I watch?" to the first frame, and every subtitle after.'),
    ('03', 'UNDER THE HOOD', 'How it works', 'Catalog → source → resolver → player, as separate, testable layers.'),
    ('04', 'EVERY SCREEN', 'Platforms', 'One Flutter codebase. Five shipping builds. Five regression surfaces.'),
    ('05', 'PRODUCTION BOARD', 'Project status', 'What has shipped, what is in beta, what is being built and what is next.'),
    ('06', 'BLUEPRINTS', 'Architecture', 'Separate services, so a failure can be traced to one stage.'),
    ('07', 'BEHIND THE SCENES', 'For developers', 'Build, validate and release exactly the way CI does.'),
    ('08', 'FINE PRINT', 'Trust, privacy & licensing', 'What leaves your device, who signs what, and what you are responsible for.'),
    ('09', 'THE AUDIENCE', 'Community & support', 'Follow along, report what breaks, and help keep the projector running.'),
    ('10', 'APPENDIX', 'Reference', 'Every document, every era, and where to find it.'),
]


def chapter(num, kicker, title, tagline):
    w, h = 1200, 236
    holes = ''.join(f'<rect x="{x}" y="8" width="16" height="11" rx="2.5" fill="{BG0}"/>'
                    f'<rect x="{x}" y="{h - 19}" width="16" height="11" rx="2.5" fill="{BG0}"/>' for x in range(-40, w + 60, 34))
    body = f"""
<rect width="{w}" height="{h}" fill="url(#panel)"/>
<rect width="{w}" height="{h}" fill="url(#grain)" opacity=".6"/>
<circle cx="1110" cy="118" r="210" fill="none" stroke="{LIME}" stroke-opacity=".10" stroke-width="2"/>
<circle cx="1110" cy="118" r="150" fill="none" stroke="{LIME}" stroke-opacity=".07" stroke-width="18"/>
<circle cx="1110" cy="118" r="210" fill="none" stroke="url(#arc)" stroke-width="3" pathLength="1000" class="orbit"/>
<rect x="0" y="0" width="{w}" height="27" fill="#020302"/><rect x="0" y="{h - 27}" width="{w}" height="27" fill="#020302"/>
<g class="strip">{holes}</g>
<text x="44" y="186" class="disp num" font-size="168" font-weight="800" letter-spacing="-6" fill="url(#numfill)" stroke="{LIME}" stroke-opacity=".55" stroke-width="1.4">{num}</text>
<line x1="296" y1="62" x2="296" y2="176" stroke="{LIME}" stroke-opacity=".35"/>
<text x="324" y="84" class="mono" font-size="15" font-weight="700" letter-spacing="5" fill="{LIME}">CHAPTER {num} · {e(kicker)}</text>
<text x="322" y="140" class="disp" font-size="52" font-weight="750" letter-spacing="-1.2" fill="{INK}">{e(title)}</text>
<text x="324" y="178" class="sans" font-size="20" fill="{MUTED}">{e(tagline)}</text>
<rect x="0" y="27" width="260" height="{h - 54}" fill="url(#leak)" class="leak"/>
"""
    css = f"""
.strip {{ animation: roll 2.4s linear infinite both; }}
@keyframes roll {{ from {{ transform: translateX(0); }} to {{ transform: translateX(-34px); }} }}
.orbit {{ stroke-dasharray: 90 910; animation: orbit 9s linear infinite both; }}
@keyframes orbit {{ from {{ stroke-dashoffset: 1000; }} to {{ stroke-dashoffset: 0; }} }}
.leak {{ mix-blend-mode: screen; animation: leak 9s ease-in-out infinite both; }}
@keyframes leak {{ 0%, 60% {{ transform: translateX(-320px); }} 100% {{ transform: translateX(1300px); }} }}
"""
    defs = f"""
<linearGradient id="numfill" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="{LIME}" stop-opacity=".30"/><stop offset="1" stop-color="{LIME}" stop-opacity="0"/></linearGradient>
<linearGradient id="arc" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="{LIME3}"/><stop offset="1" stop-color="{LIME}" stop-opacity="0"/></linearGradient>
<linearGradient id="leak" x1="0" y1="0" x2="1" y2="0"><stop offset="0" stop-color="{LIME}" stop-opacity="0"/><stop offset=".5" stop-color="{LIME3}" stop-opacity=".08"/><stop offset="1" stop-color="{LIME}" stop-opacity="0"/></linearGradient>
"""
    return doc(w, h, body, f'Chapter {num}: {title}', f'{kicker}. {tagline}', css, defs, radius=22, bg=False)


# ------------------------------------------------------------ stats band ---
STATS = [
    ('5', 'shipping builds', 'Android, Android TV, Windows, macOS, iOS'),
    ('1', 'Flutter codebase', 'shared services and domain layer'),
    ('4', 'cloud & debrid providers', 'PikPak, TorBox, Real-Debrid, Premiumize'),
    ('2', 'player engines', 'MPV everywhere, ExoPlayer on Android'),
    ('190+', 'public releases', 'stable and beta, since v0.3'),
    ('90+', 'regression test files', 'plus Go, Deno and Python suites'),
]


def stats():
    w, h = 1200, 200
    tw = w / len(STATS)
    tiles = ''
    for i, (n, label, sub) in enumerate(STATS):
        x = i * tw
        cx = x + tw / 2
        sep = f'<line x1="{x:.1f}" y1="38" x2="{x:.1f}" y2="{h - 38}" stroke="{LIME}" stroke-opacity=".16"/>' if i else ''
        tiles += f"""{sep}
<g class="tile" style="animation-delay:{-i * 0.9:.1f}s">
<text x="{cx:.1f}" y="92" text-anchor="middle" class="disp" font-size="56" font-weight="800" letter-spacing="-2" fill="{LIME}">{e(n)}</text>
</g>
<text x="{cx:.1f}" y="124" text-anchor="middle" class="sans" font-size="16" font-weight="650" fill="{INK}">{e(label)}</text>
""" + ''.join(f'<text x="{cx:.1f}" y="{148 + j * 16}" text-anchor="middle" class="sans" font-size="12" fill="{DIM}">{e(l)}</text>' for j, l in enumerate(wrap(sub, 24)))
    css = '.tile { animation: tg 5.4s ease-in-out infinite both; } @keyframes tg { 0%,100% { opacity: .8; } 12% { opacity: 1; filter: drop-shadow(0 0 10px rgba(185,255,69,.6)); } 30% { opacity: .8; } }'
    return doc(w, h, tiles, 'Orvix at a glance',
               '5 shipping builds, 1 Flutter codebase, 4 cloud and debrid providers, 2 player engines, 190+ public releases, 90+ regression test files.',
               css, radius=22)


# ------------------------------------------------------ support buttons ---
SUPPORT = {
    'buymeacoffee': dict(label='Buy Me a Coffee', sub='buymeacoffee.com/ish4ra', bg1='#FFE433', bg2='#FFD000',
                         fg='#0D0C22', sub_fg='#3B3510', logo_bg='#0D0C22', logo_fg='#FFDD00', ring='#0D0C22'),
    'kofi': dict(label='Support on Ko-fi', sub='ko-fi.com/ish4ra', bg1='#FF7A4D', bg2='#FF5A2E',
                 fg='#FFFFFF', sub_fg='#FFE3D8', logo_bg='#FFFFFF', logo_fg='#FF6433', ring='#FFFFFF'),
    'patreon': dict(label='Join on Patreon', sub='patreon.com/ish4ra', bg1='#1C1C1C', bg2='#050505',
                    fg='#FFFFFF', sub_fg='#C9C9C9', logo_bg='#FFFFFF', logo_fg='#000000', ring='#FF424D'),
}


def support_button(slug):
    c = SUPPORT[slug]
    w, h = 340, 88
    body = f"""
<rect width="{w}" height="{h}" rx="22" fill="url(#bg)"/>
<rect x="1" y="1" width="{w - 2}" height="{h - 2}" rx="21" fill="url(#hl)"/>
<circle cx="50" cy="44" r="29" fill="{c['logo_bg']}"/>
<circle cx="50" cy="44" r="29" fill="none" stroke="{c['ring']}" stroke-opacity=".35" stroke-width="2"/>
{icon(slug, 36, 30, 28, c['logo_fg'])}
<text x="96" y="42" class="sans" font-size="21" font-weight="750" letter-spacing="-.2" fill="{c['fg']}">{e(c['label'])}</text>
<text x="96" y="64" class="mono" font-size="13" fill="{c['sub_fg']}">{e(c['sub'])}</text>
<path d="M{w - 40} 34 l10 10 l-10 10" fill="none" stroke="{c['fg']}" stroke-width="2.6" stroke-linecap="round" stroke-linejoin="round" opacity=".85"/>
<rect x="0" y="0" width="70" height="{h}" fill="url(#shine)" class="shine"/>
"""
    css = '.shine { animation: s 5s ease-in-out infinite both; } @keyframes s { 0%,65% { transform: translateX(-90px) skewX(-18deg); } 100% { transform: translateX(400px) skewX(-18deg); } }'
    defs = (f'<linearGradient id="bg" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="{c["bg1"]}"/><stop offset="1" stop-color="{c["bg2"]}"/></linearGradient>'
            '<linearGradient id="hl" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#fff" stop-opacity=".16"/><stop offset=".5" stop-color="#fff" stop-opacity="0"/></linearGradient>'
            '<linearGradient id="shine" x1="0" y1="0" x2="1" y2="0"><stop offset="0" stop-color="#fff" stop-opacity="0"/><stop offset=".5" stop-color="#fff" stop-opacity=".28"/><stop offset="1" stop-color="#fff" stop-opacity="0"/></linearGradient>')
    return f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {w} {h}" width="{w}" height="{h}" role="img" aria-label="{e(c['label'])} ({e(c['sub'])})">
<defs>{defs}<clipPath id="c"><rect width="{w}" height="{h}" rx="22"/></clipPath></defs><style>{BASE_CSS}{css}</style>
<g clip-path="url(#c)">{body}</g></svg>
"""


def main():
    written = []
    for num, label, sub in NAV:
        written.append(write(f'nav/{num}.svg', nav_tile(num, label, sub)))
        written.append(write(f'nav-phone/{num}.svg', nav_tile_phone(num, label, sub)))
    written.append(write('marquee.svg', marquee()))
    for c in CHAPTERS:
        written.append(write(f'chapters/{c[0]}.svg', chapter(*c)))
    written.append(write('stats.svg', stats()))
    for slug in SUPPORT:
        written.append(write(f'support/{slug}.svg', support_button(slug)))
    try:
        import build_svgs_2
        written += build_svgs_2.build(globals())
    except ImportError:
        pass
    for p in written:
        print(os.path.relpath(p, ROOT), os.path.getsize(p))


if __name__ == '__main__':
    main()
