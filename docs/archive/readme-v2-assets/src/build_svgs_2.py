"""Feature posters for the Orvix README (imported by build_svgs.py)."""
import math


def build(g):
    e, doc, write, wrap, icon = g['e'], g['doc'], g['write'], g['wrap'], g['icon']
    LIME, LIME2, LIME3, INK, MUTED, DIM = g['LIME'], g['LIME2'], g['LIME3'], g['INK'], g['MUTED'], g['DIM']
    AMBER, SKY, CORAL, VIOLET, BG0 = g['AMBER'], g['SKY'], g['CORAL'], g['VIOLET'], g['BG0']

    # ---------------------------------------------------- illustrations ---
    def ill_discover():
        cards = ''
        for i in range(6):
            col, row = i % 3, i // 3
            x, y = 92 + col * 76, 44 + row * 86
            cards += (f'<rect x="{x}" y="{y}" width="62" height="78" rx="9" fill="url(#p{i % 3})" stroke="{LIME}" stroke-opacity=".25"/>'
                      f'<rect x="{x + 8}" y="{y + 58}" width="34" height="5" rx="2.5" fill="{INK}" opacity=".45"/>'
                      f'<rect x="{x + 8}" y="{y + 67}" width="22" height="4" rx="2" fill="{INK}" opacity=".25"/>')
        return f"""
<defs>
<linearGradient id="p0" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#2E5A10"/><stop offset="1" stop-color="#0F1C0A"/></linearGradient>
<linearGradient id="p1" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#1D3A0D"/><stop offset="1" stop-color="#0B1308"/></linearGradient>
<linearGradient id="p2" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#4C8A16"/><stop offset="1" stop-color="#14240C"/></linearGradient>
</defs>
<g transform="rotate(-6 200 120)">{cards}</g>
<g class="lens"><circle cx="0" cy="0" r="34" fill="{BG0}" fill-opacity=".35" stroke="{LIME}" stroke-width="5"/>
<circle cx="0" cy="0" r="34" fill="none" stroke="{LIME3}" stroke-opacity=".5" stroke-width="1"/>
<line x1="24" y1="24" x2="48" y2="48" stroke="{LIME}" stroke-width="9" stroke-linecap="round"/></g>"""

    def ill_library():
        return f"""
<rect x="120" y="58" width="190" height="118" rx="14" fill="#13210E" stroke="{LIME}" stroke-opacity=".2" transform="rotate(7 215 117)"/>
<rect x="104" y="52" width="190" height="118" rx="14" fill="#16260F" stroke="{LIME}" stroke-opacity=".3" transform="rotate(3 199 111)"/>
<rect x="90" y="48" width="200" height="124" rx="14" fill="url(#lib)" stroke="{LIME}" stroke-opacity=".55"/>
<circle cx="190" cy="104" r="22" fill="{BG0}" fill-opacity=".45" stroke="{LIME}" stroke-width="2"/>
<path d="M184 93 L200 104 L184 115 Z" fill="{LIME}"/>
<rect x="106" y="150" width="168" height="6" rx="3" fill="#2A3D1F"/>
<rect x="106" y="150" width="168" height="6" rx="3" fill="{LIME}" class="prog"/>
<path d="M262 48 v26 l-9 -7 l-9 7 v-26 z" fill="{AMBER}"/>
<defs><linearGradient id="lib" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#2C5211"/><stop offset="1" stop-color="#0E1A0A"/></linearGradient></defs>"""

    def ill_sources():
        rows = [('4K · REMUX', 1.0, True), ('1080p · WEB-DL', .86, False), ('1080p · x265', .74, False), ('720p · WEBRip', .6, False)]
        out = ''
        for i, (lab, wd, top) in enumerate(rows):
            y = 46 + i * 40
            out += (f'<rect x="80" y="{y}" width="{240 * wd:.0f}" height="30" rx="8" fill="{"url(#hot)" if top else "#14220F"}" stroke="{LIME}" stroke-opacity="{.7 if top else .22}" class="{"rank" if top else ""}"/>'
                    f'<text x="94" y="{y + 20}" class="mono" font-size="12" font-weight="700" fill="{BG0 if top else MUTED}">{lab}</text>')
        out += (f'<g transform="translate(300 50)"><circle r="15" fill="{AMBER}"/><path d="M2 -9 L-6 2 H0 L-2 9 L6 -2 H0 Z" fill="{BG0}"/></g>'
                f'<g transform="translate(330 64)"><circle r="12" fill="#14220F" stroke="{LIME}"/><path d="M-3 -5 h6 l-1 5 l3 3 h-10 l3 -3 z M0 3 v6" stroke="{LIME}" stroke-width="1.6" fill="{LIME}" stroke-linecap="round"/></g>')
        return out + f'<defs><linearGradient id="hot" x1="0" y1="0" x2="1" y2="0"><stop offset="0" stop-color="{LIME}"/><stop offset="1" stop-color="{LIME2}"/></linearGradient></defs>'

    def ill_clouds():
        cloud = 'M150 140 a32 32 0 0 1 6 -63 a44 44 0 0 1 84 -8 a36 36 0 0 1 14 71 z'
        nodes = [('PP', 0), ('TB', 90), ('RD', 180), ('PM', 270)]
        orb = ''.join(f'<g transform="rotate({a} 200 112) translate(200 22)"><g transform="rotate({-a})"><circle r="17" fill="#132010" stroke="{LIME}" stroke-width="1.6"/>'
                      f'<text y="4" text-anchor="middle" class="mono" font-size="10.5" font-weight="700" fill="{LIME}">{n}</text></g></g>' for n, a in nodes)
        return f"""
<circle cx="200" cy="112" r="90" fill="none" stroke="{LIME}" stroke-opacity=".18" stroke-dasharray="3 6"/>
<path d="{cloud}" fill="url(#cl)" stroke="{LIME}" stroke-width="2"/>
<path d="M200 96 v28 m-11 -11 l11 11 l11 -11" stroke="{BG0}" stroke-width="4" fill="none" stroke-linecap="round" stroke-linejoin="round"/>
<g class="orbit">{orb}</g>
<defs><linearGradient id="cl" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="{LIME2}"/><stop offset="1" stop-color="#6FB31A"/></linearGradient></defs>"""

    def ill_p2p():
        peers = [(200 + 118 * math.cos(a), 116 + 82 * math.sin(a)) for a in [i * math.pi / 4 + .3 for i in range(8)]]
        lines = ''.join(f'<path id="pp{i}" d="M{x:.1f} {y:.1f} L200 116" stroke="{LIME}" stroke-opacity=".25" stroke-dasharray="3 5"/>' for i, (x, y) in enumerate(peers))
        nodes = ''.join(f'<circle cx="{x:.1f}" cy="{y:.1f}" r="9" fill="#132010" stroke="{LIME}" stroke-width="1.5"/>' for x, y in peers)
        dots = ''.join(f'<circle r="3.4" fill="{LIME3}"><animateMotion dur="2.4s" begin="{-i * .3:.1f}s" repeatCount="indefinite"><mpath href="#pp{i}"/></animateMotion></circle>' for i in range(8))
        return f"""{lines}{nodes}<g class="motion">{dots}</g>
<rect x="176" y="92" width="48" height="48" rx="12" fill="url(#dev)" stroke="{LIME}" stroke-width="2"/>
<path d="M194 106 L210 116 L194 126 Z" fill="{BG0}"/>
<defs><linearGradient id="dev" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="{LIME2}"/><stop offset="1" stop-color="#6FB31A"/></linearGradient></defs>"""

    def ill_playback():
        return f"""
<rect x="70" y="40" width="260" height="150" rx="14" fill="#0A1208" stroke="{LIME}" stroke-opacity=".5"/>
<rect x="70" y="40" width="260" height="150" rx="14" fill="url(#scr)"/>
<circle cx="200" cy="105" r="26" fill="{LIME}" class="pulse"/><path d="M192 92 L213 105 L192 118 Z" fill="{BG0}"/>
<rect x="88" y="168" width="224" height="4" rx="2" fill="#2A3D1F"/>
<rect x="88" y="168" width="224" height="4" rx="2" fill="{LIME}" class="prog"/>
<g class="mono" font-size="11" font-weight="700">
<rect x="96" y="54" width="46" height="20" rx="10" fill="{LIME}"/><text x="119" y="68" text-anchor="middle" fill="{BG0}">MPV</text>
<rect x="148" y="54" width="82" height="20" rx="10" fill="none" stroke="{LIME}"/><text x="189" y="68" text-anchor="middle" fill="{LIME}">ExoPlayer</text></g>
<defs><radialGradient id="scr" cx=".5" cy=".4" r=".7"><stop offset="0" stop-color="#2C5211" stop-opacity=".6"/><stop offset="1" stop-color="#000" stop-opacity="0"/></radialGradient></defs>"""

    def ill_subtitles():
        return f"""
<rect x="60" y="34" width="280" height="160" rx="14" fill="#0A1208" stroke="{LIME}" stroke-opacity=".4"/>
<path d="M60 150 L150 90 L210 130 L260 100 L340 150 V180 a14 14 0 0 1 -14 14 H74 a14 14 0 0 1 -14 -14 Z" fill="#14240C"/>
<g class="subs"><rect x="110" y="146" width="180" height="12" rx="4" fill="{INK}" opacity=".85"/>
<rect x="136" y="164" width="128" height="12" rx="4" fill="{INK}" opacity=".85"/></g>
<rect x="290" y="46" width="38" height="24" rx="5" fill="none" stroke="{LIME}" stroke-width="2"/>
<text x="309" y="63" text-anchor="middle" class="mono" font-size="12" font-weight="800" fill="{LIME}">CC</text>
<g class="mono" font-size="10" font-weight="700" fill="{LIME}"><text x="76" y="58">SRT · VTT · ASS · SSA · PGS</text></g>"""

    def ill_ai():
        return f"""
<rect x="62" y="78" width="96" height="70" rx="16" fill="#132010" stroke="{LIME}" stroke-opacity=".5"/>
<text x="110" y="124" text-anchor="middle" class="disp" font-size="30" font-weight="800" fill="{INK}">EN</text>
<rect x="242" y="78" width="96" height="70" rx="16" fill="url(#si)"/>
<text x="290" y="124" text-anchor="middle" class="disp" font-size="30" font-weight="800" fill="{BG0}">SI</text>
<path d="M170 113 H230" stroke="{LIME}" stroke-width="3" stroke-dasharray="6 6" class="flow"/>
<path d="M222 105 L232 113 L222 121" fill="none" stroke="{LIME}" stroke-width="3" stroke-linecap="round"/>
<g class="spark" fill="{AMBER}"><path d="M200 70 l4 10 l10 4 l-10 4 l-4 10 l-4 -10 l-10 -4 l10 -4 z"/>
<path d="M232 52 l2 5 l5 2 l-5 2 l-2 5 l-2 -5 l-5 -2 l5 -2 z"/><path d="M172 150 l2 5 l5 2 l-5 2 l-2 5 l-2 -5 l-5 -2 l5 -2 z"/></g>
<text x="200" y="196" text-anchor="middle" class="mono" font-size="11" letter-spacing="2" fill="{DIM}">ENGLISH TIMING → SINHALA CUES</text>
<defs><linearGradient id="si" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="{AMBER}"/><stop offset="1" stop-color="#F59E0B"/></linearGradient></defs>"""

    def ill_skip():
        return f"""
<rect x="60" y="112" width="280" height="10" rx="5" fill="#1C2B15"/>
<rect x="60" y="112" width="62" height="10" rx="5" fill="{AMBER}" opacity=".85"/>
<rect x="128" y="112" width="34" height="10" rx="5" fill="{SKY}" opacity=".8"/>
<rect x="296" y="112" width="44" height="10" rx="5" fill="{VIOLET}" opacity=".8"/>
<g class="mono" font-size="10" font-weight="700"><text x="60" y="104" fill="{AMBER}">INTRO</text><text x="128" y="104" fill="{SKY}">RECAP</text><text x="296" y="104" fill="{VIOLET}">OUTRO</text></g>
<circle cx="140" cy="117" r="9" fill="{INK}" class="head"/>
<g class="btn"><rect x="214" y="146" width="126" height="40" rx="20" fill="{LIME}"/>
<text x="262" y="171" text-anchor="middle" class="sans" font-size="14" font-weight="750" fill="{BG0}">Skip Intro</text>
<path d="M312 158 l9 8 l-9 8 z M322 158 v16" fill="{BG0}" stroke="{BG0}" stroke-width="2"/></g>"""

    def ill_accounts():
        qr = ''
        cells = [(0, 0), (1, 0), (2, 0), (0, 1), (2, 1), (0, 2), (1, 2), (2, 2), (4, 0), (5, 1), (3, 3), (4, 4), (5, 3), (3, 5), (5, 5), (4, 2), (1, 4), (0, 5)]
        for cx_, cy_ in cells:
            qr += f'<rect x="{274 + cx_ * 7}" y="{58 + cy_ * 7}" width="6" height="6" fill="{LIME}"/>'
        return f"""
<rect x="72" y="62" width="58" height="104" rx="12" fill="#132010" stroke="{LIME}" stroke-width="2"/>
<rect x="84" y="78" width="34" height="58" rx="4" fill="#1D3A0D"/>
<rect x="246" y="46" width="96" height="64" rx="8" fill="#132010" stroke="{LIME}" stroke-width="2"/>
<line x1="294" y1="110" x2="294" y2="124" stroke="{LIME}" stroke-width="2"/><line x1="276" y1="124" x2="312" y2="124" stroke="{LIME}" stroke-width="2"/>
{qr}
<path d="M170 92 a26 26 0 0 1 48 -8 a20 20 0 0 1 6 39 h-48 a18 18 0 0 1 -6 -31 z" fill="url(#ac)" stroke="{LIME}" stroke-width="1.5"/>
<path d="M134 112 C150 112 150 104 168 104" stroke="{LIME}" stroke-width="2" fill="none" stroke-dasharray="4 4" class="flow"/>
<path d="M226 96 C236 96 236 84 244 84" stroke="{LIME}" stroke-width="2" fill="none" stroke-dasharray="4 4" class="flow"/>
<text x="200" y="188" text-anchor="middle" class="mono" font-size="11" letter-spacing="2" fill="{DIM}">PHONE ⇄ ACCOUNT ⇄ TV</text>
<defs><linearGradient id="ac" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#2C5211"/><stop offset="1" stop-color="#132010"/></linearGradient></defs>"""

    def ill_tv():
        tiles = ''.join(f'<rect x="{96 + c * 54}" y="{58 + r * 44}" width="46" height="36" rx="5" fill="#1A2E11"/>' for r in range(2) for c in range(4))
        return f"""
<rect x="80" y="40" width="240" height="140" rx="12" fill="#0A1208" stroke="{LIME}" stroke-width="2.5"/>
{tiles}
<rect x="94" y="56" width="50" height="40" rx="7" fill="none" stroke="{LIME}" stroke-width="3" class="focus"/>
<path d="M176 180 L168 196 H232 L224 180" fill="#132010" stroke="{LIME}" stroke-width="1.5"/>
<g transform="translate(200 210)"><circle r="0"/></g>"""

    def ill_updates():
        return f"""
<rect x="140" y="98" width="120" height="86" rx="12" fill="url(#bx)" stroke="{LIME}" stroke-width="2"/>
<path d="M140 120 H260" stroke="{BG0}" stroke-opacity=".4" stroke-width="2"/>
<g class="drop"><path d="M200 34 V88 M182 70 L200 88 L218 70" stroke="{LIME}" stroke-width="6" fill="none" stroke-linecap="round" stroke-linejoin="round"/></g>
<g class="mono" font-size="11" font-weight="700">
<rect x="58" y="120" width="66" height="22" rx="11" fill="none" stroke="{LIME}"/><text x="91" y="135" text-anchor="middle" fill="{LIME}">.apk</text>
<rect x="276" y="120" width="66" height="22" rx="11" fill="none" stroke="{LIME}"/><text x="309" y="135" text-anchor="middle" fill="{LIME}">.exe</text>
<rect x="58" y="152" width="66" height="22" rx="11" fill="none" stroke="{LIME}"/><text x="91" y="167" text-anchor="middle" fill="{LIME}">.zip</text>
<rect x="276" y="152" width="66" height="22" rx="11" fill="none" stroke="{LIME}"/><text x="309" y="167" text-anchor="middle" fill="{LIME}">.ipa</text></g>
<defs><linearGradient id="bx" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="{LIME2}"/><stop offset="1" stop-color="#6FB31A"/></linearGradient></defs>"""


    ILL_CSS = f"""
.lens {{ animation: lens 6s ease-in-out infinite both; }}
@keyframes lens {{ 0%,100% {{ transform: translate(150px,96px); }} 50% {{ transform: translate(250px,126px); }} }}
.prog {{ transform-box: fill-box; transform-origin: left center; animation: prog 6s ease-in-out infinite both; }}
@keyframes prog {{ 0% {{ transform: scaleX(.15); }} 80%,100% {{ transform: scaleX(.72); }} }}
.rank {{ animation: rank 3s ease-in-out infinite both; }}
@keyframes rank {{ 0%,100% {{ filter: none; }} 50% {{ filter: drop-shadow(0 0 8px rgba(185,255,69,.7)); }} }}
.orbit {{ transform-origin: 200px 112px; animation: orbit 18s linear infinite both; }}
.orbit > g > g {{ animation: counter 18s linear infinite both; transform-box: fill-box; transform-origin: center; }}
@keyframes orbit {{ to {{ transform: rotate(360deg); }} }} @keyframes counter {{ to {{ transform: rotate(-360deg); }} }}
.pulse {{ transform-box: fill-box; transform-origin: center; animation: pulse 2.4s ease-in-out infinite both; }}
@keyframes pulse {{ 0%,100% {{ transform: scale(1); }} 50% {{ transform: scale(1.08); }} }}
.subs {{ animation: subs 4s ease-in-out infinite both; }}
@keyframes subs {{ 0%,100% {{ opacity: 1; }} 45%,55% {{ opacity: .25; }} }}
.flow {{ animation: flow 1.2s linear infinite both; }} @keyframes flow {{ to {{ stroke-dashoffset: -24; }} }}
.spark {{ animation: spark 2s ease-in-out infinite both; }} @keyframes spark {{ 0%,100% {{ opacity: 1; }} 50% {{ opacity: .35; }} }}
.head {{ animation: head 6s linear infinite both; }} @keyframes head {{ from {{ transform: translateX(-70px); }} to {{ transform: translateX(190px); }} }}
.btn {{ animation: btn 2s ease-in-out infinite both; }} @keyframes btn {{ 0%,100% {{ opacity: 1; }} 50% {{ opacity: .7; }} }}
.focus {{ animation: focus 6s steps(1) infinite both; }}
@keyframes focus {{ 0% {{ transform: translate(0,0); }} 25% {{ transform: translate(54px,0); }} 50% {{ transform: translate(108px,44px); }} 75% {{ transform: translate(162px,0); }} }}
.drop {{ animation: drop 2.4s ease-in-out infinite both; }} @keyframes drop {{ 0%,100% {{ transform: translateY(-6px); }} 50% {{ transform: translateY(6px); }} }}
"""

    POSTERS = [
        ('discover', 'DISCOVERY', 'Discover', 'A cinematic catalog for movies and series.',
         ['Instant search where exact titles beat remakes and spin-offs',
          'Seasons, episodes, cast, artwork and IMDb episode ratings',
          'Live IMDb charts, Top 250 shelves and UPCOMING labels'],
         'METADATA · AIO METADATA · CINEMETA V3 · IMDB', ('ALL PLATFORMS', LIME), ill_discover),
        ('library', 'LIBRARY', 'Your library', 'Personal state that never depends on a cloud.',
         ['Library, Watchlist and Continue Watching',
          'Resume points, next episode and per-episode progress',
          'Customize Home: toggle and drag-reorder every row'],
         'LOCAL-FIRST · OPTIONAL ACCOUNT SYNC', ('ALL PLATFORMS', LIME), ill_library),
        ('sources', 'SOURCE ENGINE', 'Source Engine', 'Every provider, merged into one honest list.',
         ['Stremio-compatible providers queried in parallel',
          'Priority, Smooth mode, cached badges, pins, release groups',
          'Torrentio-compatible, Comet and MediaFusion out of the box'],
         'PLUS AIOSTREAMS AND YOUR OWN MANIFESTS', ('ALL PLATFORMS', LIME), ill_sources),
        ('clouds', 'CLOUD & DEBRID', 'Clouds & debrid', 'Your accounts, resolved into a playable file.',
         ['Preferred cloud and a source-to-cloud transfer bridge',
          'Task polling and exact-file routing in season packs',
          'Tokens in secure storage, optional account sync'],
         'STARRING PIKPAK · TORBOX · REAL-DEBRID · PREMIUMIZE', ('ALL PLATFORMS', LIME), ill_clouds),
        ('p2p', 'FREE P2P', 'Free P2P', 'Torrent playback without a cloud account.',
         ['A local stream engine on your device (127.0.0.1)',
          'Live checks of first byte, throughput and peers',
          'Patient startup and a redacted playback report'],
         'STREMIO NATIVE ENGINE · ORVIX STREAM-SERVER MOD', ('ANDROID · TV · WINDOWS', SKY), ill_p2p),
        ('playback', 'PLAYBACK', 'Native playback', 'Two engines, tuned for each platform.',
         ['media_kit / libmpv everywhere, with pinned Debrify patches',
          'ExoPlayer on Android as a selectable engine',
          'Tracks, speed, resume, fullscreen, Fit / Fill / Zoom'],
         'MPV · EXOPLAYER · FFMPEG', ('ALL PLATFORMS', LIME), ill_playback),
        ('subtitles', 'SUBTITLES', 'Subtitles', 'The right track, matched to the right file.',
         ['Embedded text and PGS tracks, local subtitle files',
          'OpenSubtitles v3 in your preferred language',
          'Exact-file hash matching with a SubDL fallback'],
         'OPENSUBTITLES · SUBDL · FFMPEGKIT · NOTO SANS SINHALA', ('ALL PLATFORMS', LIME), ill_subtitles),
        ('ai-sinhala', 'AI SINHALA', 'AI Sinhala', 'English subtitles in natural Sri Lankan Sinhala.',
         ['Timing taken from the video\'s own English track',
          'A sliding translation window that follows seeks',
          'Needs an Orvix account and your own Gemini key'],
         'TRANSLATED WITH GOOGLE GEMINI VIA THE ORVIX BACKEND', ('BETA', AMBER), ill_ai),
        ('skip', 'SKIP & RESUME', 'Skip the intro', 'Community timestamps, one press away.',
         ['Skip intro, recap and outro with IntroDB',
          'On by default, switchable in Settings',
          'Resume exactly where you stopped'],
         'TIMESTAMPS · INTRODB', ('ALL PLATFORMS', LIME), ill_skip),
        ('account', 'ORVIX ACCOUNT', 'Orvix account', 'Optional, local-first, and yours to delete.',
         ['Six-digit verification and password recovery codes',
          'Sync library, progress, Home layout and settings',
          'Android TV QR sign-in and permanent deletion'],
         'SUPABASE AUTH · EDGE FUNCTIONS', ('OPTIONAL', LIME), ill_accounts),
        ('tv', 'ANDROID TV', 'Built for the big screen', 'A dedicated TV build, not a stretched phone app.',
         ['Its own shell, theme and D-pad focus system',
          'TV source browser with Re-check live and pins',
          'Launcher banner and remote-friendly controls'],
         'BUILT WITH --dart-define=ORVIX_TV=true', ('ANDROID TV', SKY), ill_tv),
        ('updates', 'UPDATES', 'In-app updates', 'The right file for every device.',
         ['APK, installer, ZIP or release page per platform',
          'Downloaded APKs are checked before installing',
          'v0.7.10 beta: stable auto-offers, betas on request'],
         'PUBLISHED ONLY ON GITHUB RELEASES', ('ALL PLATFORMS', LIME), ill_updates),
    ]

    def poster(i, slug, kicker, title, tagline, bullets, credits, status, ill):
        w, h = 400, 600
        stext, scol = status
        sw = 18 + len(stext) * 7.4
        y = 286
        tl = ''.join(f'<text x="28" y="{y + 52 + j * 21}" class="sans" font-size="15.5" fill="{MUTED}">{e(l)}</text>' for j, l in enumerate(wrap(tagline, 42)))
        by = y + 52 + len(wrap(tagline, 42)) * 21 + 22
        bl = ''
        for b in bullets:
            lines = wrap(b, 40)
            bl += f'<rect x="28" y="{by - 9}" width="10" height="3" rx="1.5" fill="{LIME}"/>'
            bl += ''.join(f'<text x="48" y="{by + k * 19}" class="sans" font-size="14.5" fill="{INK}" fill-opacity=".92">{e(l)}</text>' for k, l in enumerate(lines))
            by += len(lines) * 19 + 11
        body = f"""
<rect width="{w}" height="{h}" fill="url(#panel)"/>
<rect width="{w}" height="250" fill="url(#stage)"/>
<rect width="{w}" height="{h}" fill="url(#grain)" opacity=".6"/>
<g transform="translate(0 10)">{ill()}</g>
<line x1="28" y1="262" x2="{w - 28}" y2="262" stroke="{LIME}" stroke-opacity=".18"/>
<rect x="{w - 20 - sw:.1f}" y="18" width="{sw:.1f}" height="24" rx="12" fill="{BG0}" fill-opacity=".7" stroke="{scol}" stroke-opacity=".8"/>
<text x="{w - 20 - sw / 2:.1f}" y="34.5" text-anchor="middle" class="mono" font-size="11" font-weight="800" letter-spacing="1.2" fill="{scol}">{e(stext)}</text>
<text x="28" y="{y}" class="mono" font-size="12" font-weight="700" letter-spacing="3.2" fill="{LIME}">{i:02d} · {e(kicker)}</text>
<text x="27" y="{y + 32}" class="disp" font-size="31" font-weight="780" letter-spacing="-.8" fill="{INK}">{e(title)}</text>
{tl}{bl}
<line x1="28" y1="{h - 62}" x2="{w - 28}" y2="{h - 62}" stroke="{LIME}" stroke-opacity=".14"/>
""" + ''.join(f'<text x="{w / 2}" y="{h - 40 + k * 15}" text-anchor="middle" class="mono" font-size="10" font-weight="700" letter-spacing="1.1" fill="{DIM}">{e(l)}</text>' for k, l in enumerate(wrap(credits, 44)))
        defs = f'<radialGradient id="stage" cx=".5" cy=".45" r=".6"><stop offset="0" stop-color="{LIME}" stop-opacity=".16"/><stop offset="1" stop-color="{LIME}" stop-opacity="0"/></radialGradient>'
        return doc(w, h, body, f'{title}: {tagline}', f'{kicker}. {tagline} ' + ' '.join(bullets) + f' {credits}.', ILL_CSS, defs, radius=22)

    out = []
    for i, p in enumerate(POSTERS, 1):
        out.append(write(f'posters/{i:02d}-{p[0]}.svg', poster(i, *p)))
    try:
        import build_svgs_3
        out += build_svgs_3.build(g)
    except ImportError:
        pass
    return out
