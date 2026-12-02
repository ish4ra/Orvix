"""Large storytelling diagrams for the Orvix README (imported by build_svgs_2.py)."""
import math
import os


def build(g):
    e, doc, write, wrap, icon = g['e'], g['doc'], g['write'], g['wrap'], g['icon']
    png_data_uri, ROOT = g['png_data_uri'], g['ROOT']
    LIME, LIME2, LIME3, INK, MUTED, DIM = g['LIME'], g['LIME2'], g['LIME3'], g['INK'], g['MUTED'], g['DIM']
    AMBER, SKY, CORAL, VIOLET, BG0, LINE = g['AMBER'], g['SKY'], g['CORAL'], g['VIOLET'], g['BG0'], g['LINE']
    brand = lambda f: os.path.join(ROOT, 'assets', 'branding', f)  # noqa: E731
    out = []

    # authentic artwork, embedded as pixels (never redrawn)
    app_icon, _ = png_data_uri(brand('orvix_logo.png'), size=(132, 132))

    # ---------------------------------------------------------- platforms ---
    def screen_icon(cx, cy, s):
        return (f'<circle cx="{cx}" cy="{cy}" r="{s * .55}" fill="{LIME}" opacity=".18" filter="url(#glow)" class="scr"/>'
                f'<image x="{cx - s / 2}" y="{cy - s / 2}" width="{s}" height="{s}" href="{app_icon}"/>')

    devs = [
        dict(name='Android Mobile', file='…-Android-Mobile.apk', req='Android 7.0+ · universal + 3 ABIs', x=110),
        dict(name='Android TV', file='…-Android-TV.apk', req='Dedicated TV build · D-pad', x=355),
        dict(name='Windows', file='Orvix-Setup-…-Windows-x64.exe', req='x64 · installer or portable ZIP', x=620),
        dict(name='macOS', file='…-macOS.zip', req='macOS 10.15+ · not notarized', x=865),
        dict(name='iPhone & iPad', file='…-iOS-15.5-Plus.ipa / -iOS-12-Legacy.ipa', req='Unsigned IPAs for sideloading', x=1090),
    ]
    art = f"""
<g class="dev d0"><rect x="66" y="96" width="88" height="176" rx="16" fill="#0A1208" stroke="{LIME}" stroke-width="2.2"/>
<rect x="74" y="110" width="72" height="146" rx="8" fill="url(#scrbg)"/>{screen_icon(110, 182, 46)}<rect x="98" y="101" width="24" height="4" rx="2" fill="{LIME}" opacity=".5"/></g>
<g class="dev d1"><rect x="230" y="104" width="250" height="150" rx="10" fill="#0A1208" stroke="{LIME}" stroke-width="2.2"/>
<rect x="240" y="114" width="230" height="130" rx="5" fill="url(#scrbg)"/>{screen_icon(355, 179, 56)}
<path d="M330 254 l-10 18 h70 l-10 -18" fill="#132010" stroke="{LIME}" stroke-width="1.5"/>
<rect x="452" y="226" width="22" height="50" rx="11" fill="#132010" stroke="{LIME}" stroke-width="1.5"/><circle cx="463" cy="242" r="6" fill="none" stroke="{LIME}"/></g>
<g class="dev d2"><rect x="520" y="98" width="200" height="140" rx="9" fill="#0A1208" stroke="{LIME}" stroke-width="2.2"/>
<rect x="529" y="107" width="182" height="118" rx="4" fill="url(#scrbg)"/>{screen_icon(620, 166, 52)}
<path d="M600 238 v22 h40 v-22" fill="#132010" stroke="{LIME}" stroke-width="1.5"/><rect x="580" y="260" width="80" height="8" rx="4" fill="#132010" stroke="{LIME}" stroke-width="1.5"/></g>
<g class="dev d3"><rect x="780" y="112" width="170" height="116" rx="9" fill="#0A1208" stroke="{LIME}" stroke-width="2.2"/>
<rect x="788" y="120" width="154" height="98" rx="4" fill="url(#scrbg)"/>{screen_icon(865, 169, 48)}
<path d="M760 228 h210 l-12 18 h-186 z" fill="#132010" stroke="{LIME}" stroke-width="1.5"/></g>
<g class="dev d4"><rect x="1030" y="104" width="104" height="146" rx="13" fill="#0A1208" stroke="{LIME}" stroke-width="2.2"/>
<rect x="1038" y="112" width="88" height="130" rx="6" fill="url(#scrbg)"/>{screen_icon(1082, 177, 44)}
<rect x="1110" y="168" width="54" height="104" rx="11" fill="#0A1208" stroke="{LIME}" stroke-width="2"/>
<rect x="1115" y="178" width="44" height="86" rx="5" fill="url(#scrbg)"/>{screen_icon(1137, 221, 26)}</g>
"""
    labels = ''
    for d in devs:
        labels += (f'<text x="{d["x"]}" y="320" text-anchor="middle" class="disp" font-size="21" font-weight="760" fill="{INK}">{e(d["name"])}</text>'
                   + ''.join(f'<text x="{d["x"]}" y="{344 + k * 16}" text-anchor="middle" class="mono" font-size="11" fill="{LIME}">{e(l)}</text>' for k, l in enumerate(wrap(d['file'], 26)))
                   + f'<text x="{d["x"]}" y="390" text-anchor="middle" class="sans" font-size="12.5" fill="{MUTED}">{e(d["req"])}</text>')
    plat = f"""
<rect width="1200" height="430" fill="url(#floor)"/>
<text x="40" y="52" class="mono" font-size="14" font-weight="700" letter-spacing="4" fill="{LIME}">ONE FLUTTER CODEBASE · FIVE SHIPPING BUILDS</text>
<text x="1160" y="52" text-anchor="end" class="mono" font-size="13" letter-spacing="2" fill="{DIM}">OFFICIAL FILES: GITHUB RELEASES ONLY</text>
<ellipse cx="600" cy="282" rx="560" ry="18" fill="{LIME}" opacity=".06"/>
{art}{labels}"""
    css = ''.join(f'.d{i} .scr {{ animation: lit 7.5s ease-in-out {-7.5 + i * 1.5:.1f}s infinite both; }}' for i in range(5))
    css += '@keyframes lit { 0%,100% { opacity: .15; } 10% { opacity: .9; } 25% { opacity: .15; } }'
    defs = (f'<linearGradient id="scrbg" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#1A300C"/><stop offset="1" stop-color="#050905"/></linearGradient>'
            f'<radialGradient id="floor" cx=".5" cy=".75" r=".7"><stop offset="0" stop-color="{LIME}" stop-opacity=".07"/><stop offset="1" stop-color="{LIME}" stop-opacity="0"/></radialGradient>')
    out.append(write('platforms.svg', doc(1200, 430, plat, 'Orvix on five screens',
                                          'Android Mobile (APK, Android 7.0+), Android TV (TV APK), Windows (x64 installer or portable ZIP), macOS (ZIP, 10.15+), iPhone and iPad (unsigned Modern and Legacy IPAs). Each device shows the Orvix app icon.',
                                          css, defs)))

    # ------------------------------------------------------- playback reel ---
    frames = ['CATALOG', 'SEARCH', 'DETAILS', 'SOURCES', 'RANKING', 'ROUTE', 'PLAYER', 'SUBTITLES']
    fw = 150
    strip = ''
    for rep in range(2):
        for i, f in enumerate(frames):
            x = rep * fw * len(frames) + i * fw
            strip += (f'<rect x="{x + 10}" y="74" width="{fw - 20}" height="62" rx="6" fill="url(#fr)" stroke="{LIME}" stroke-opacity=".3"/>'
                      f'<text x="{x + fw / 2}" y="111" text-anchor="middle" class="mono" font-size="13" font-weight="700" letter-spacing="2" fill="{LIME}">{f}</text>')
    sprockets = ''.join(f'<rect x="{x}" y="58" width="14" height="9" rx="2" fill="#020302"/><rect x="{x}" y="143" width="14" height="9" rx="2" fill="#020302"/>' for x in range(0, 2400, 30))

    def stage(x, y, w, h, num, title, items, accent=LIME):
        it = ''.join(f'<text x="{x + 20}" y="{y + 92 + k * 25}" class="sans" font-size="15" fill="{INK}" fill-opacity=".9">{e(t)}</text>' for k, t in enumerate(items))
        return (f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="16" fill="url(#card)" stroke="{accent}" stroke-opacity=".45"/>'
                f'<text x="{x + 20}" y="{y + 32}" class="mono" font-size="12" font-weight="700" letter-spacing="3" fill="{accent}">{num}</text>'
                f'<text x="{x + 20}" y="{y + 62}" class="disp" font-size="23" font-weight="760" fill="{INK}">{e(title)}</text>{it}')

    reel = f"""
<g class="belt"><rect x="0" y="50" width="2400" height="110" fill="#0A0F08"/>{sprockets}{strip}</g>
<rect x="0" y="50" width="1200" height="110" fill="url(#vig)"/>
<text x="40" y="34" class="mono" font-size="13" font-weight="700" letter-spacing="4" fill="{LIME}">HOW A TITLE BECOMES PLAYBACK</text>
<text x="1160" y="34" text-anchor="end" class="mono" font-size="12" letter-spacing="2" fill="{DIM}">CATALOG → SOURCE → RESOLVER → PLAYER</text>
{stage(30, 200, 260, 318, '01 · DISCOVER', 'Catalog', ['AIO Metadata', 'Cinemeta v3 fallback', 'Live IMDb charts', 'Seasons · episodes · cast', 'Library · Watchlist', 'Continue Watching', 'Custom Home rows'])}
{stage(320, 200, 270, 318, '02 · RESOLVE', 'Source Engine', ['Torrentio-compatible', 'Comet · MediaFusion', 'AIOStreams (optional)', 'Your own manifests', 'Priority · Smooth · cache', 'Pins · release groups', 'Live P2P checks'])}
<g>
<rect x="620" y="200" width="270" height="94" rx="14" fill="url(#card)" stroke="{LIME}" stroke-opacity=".45"/>
<text x="640" y="228" class="mono" font-size="12" font-weight="700" letter-spacing="3" fill="{LIME}">CLOUD &amp; DEBRID</text>
<text x="640" y="254" class="sans" font-size="15.5" font-weight="650" fill="{INK}">PikPak · TorBox</text><text x="640" y="276" class="sans" font-size="15" fill="{MUTED}">Real-Debrid · Premiumize</text>
<rect x="620" y="312" width="270" height="94" rx="14" fill="url(#card)" stroke="{SKY}" stroke-opacity=".55"/>
<text x="640" y="340" class="mono" font-size="12" font-weight="700" letter-spacing="3" fill="{SKY}">FREE P2P</text>
<text x="640" y="366" class="sans" font-size="15.5" font-weight="650" fill="{INK}">Local stream engine</text><text x="640" y="388" class="sans" font-size="15" fill="{MUTED}">Android · Android TV · Windows</text>
<rect x="620" y="424" width="270" height="94" rx="14" fill="url(#card)" stroke="{VIOLET}" stroke-opacity=".55"/>
<text x="640" y="452" class="mono" font-size="12" font-weight="700" letter-spacing="3" fill="{VIOLET}">DIRECT</text>
<text x="640" y="478" class="sans" font-size="15.5" font-weight="650" fill="{INK}">HTTP(S) links</text><text x="640" y="500" class="sans" font-size="15" fill="{MUTED}">from your providers</text>
<text x="755" y="546" text-anchor="middle" class="mono" font-size="12" letter-spacing="3" fill="{DIM}">03 · ROUTE</text></g>
{stage(920, 200, 250, 318, '04 · PLAY', 'Player', ['MPV · media_kit / libmpv', 'ExoPlayer · Android', 'Embedded + online subtitles', 'AI Sinhala (beta)', 'Skip intro · IntroDB', 'Resume · next episode', 'Playback report'])}
<g fill="none" stroke-width="2" stroke-dasharray="6 8" class="wire">
<path id="w1" d="M290 359 H320" stroke="{LIME}"/><path id="w2" d="M590 359 C605 359 605 247 620 247" stroke="{LIME}"/>
<path id="w3" d="M590 359 H620" stroke="{SKY}"/><path id="w4" d="M590 359 C605 359 605 471 620 471" stroke="{VIOLET}"/>
<path id="w5" d="M890 247 C905 247 905 359 920 359" stroke="{LIME}"/><path id="w6" d="M890 359 H920" stroke="{SKY}"/><path id="w7" d="M890 471 C905 471 905 359 920 359" stroke="{VIOLET}"/>
</g>
<g class="motion">{''.join(f'<circle r="5" fill="{c}"><animateMotion dur="3s" begin="{b}s" repeatCount="indefinite"><mpath href="#{w}"/></animateMotion></circle>' for w, c, b in [('w2', LIME, 0), ('w3', SKY, .4), ('w4', VIOLET, .8), ('w5', LIME, 1.5), ('w6', SKY, 1.9), ('w7', VIOLET, 2.3)])}</g>
<text x="600" y="590" text-anchor="middle" class="sans" font-size="15" fill="{MUTED}">Catalog data is independent from cloud state: a title is discoverable whether or not any provider holds it.</text>
"""
    css = ('.belt { animation: belt 24s linear infinite both; } @keyframes belt { to { transform: translateX(-1200px); } }'
           '.wire path { animation: dash 1.2s linear infinite both; } @keyframes dash { to { stroke-dashoffset: -28; } }')
    defs = (f'<linearGradient id="fr" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#1B2E10"/><stop offset="1" stop-color="#0C1509"/></linearGradient>'
            f'<linearGradient id="card" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#121F0E"/><stop offset="1" stop-color="#0A1108"/></linearGradient>'
            '<linearGradient id="vig" x1="0" x2="1"><stop offset="0" stop-color="#060A05"/><stop offset=".08" stop-color="#060A05" stop-opacity="0"/><stop offset=".92" stop-color="#060A05" stop-opacity="0"/><stop offset="1" stop-color="#060A05"/></linearGradient>')
    out.append(write('playback-reel.svg', doc(1200, 620, reel, 'How a title becomes playback',
                                              'A film strip of stages (catalog, search, details, sources, ranking, route, player, subtitles) runs above four stages: Discover (catalog), Resolve (Source Engine), Route (cloud and debrid, Free P2P or direct links) and Play (MPV or ExoPlayer with subtitles, AI Sinhala and IntroDB).',
                                              css, defs)))

    # ----------------------------------------------------------- p2p swarm ---
    cx, cy = 250, 230
    peers = [(cx + 165 * math.cos(a), cy + 140 * math.sin(a)) for a in [i * 2 * math.pi / 10 + .2 for i in range(10)]]
    pl = ''.join(f'<path id="sp{i}" d="M{x:.1f} {y:.1f} L{cx} {cy}" stroke="{SKY}" stroke-opacity=".28" stroke-dasharray="3 6"/>' for i, (x, y) in enumerate(peers))
    pn = ''.join(f'<circle cx="{x:.1f}" cy="{y:.1f}" r="11" fill="#0E1A14" stroke="{SKY}" stroke-width="1.6"/><circle cx="{x:.1f}" cy="{y:.1f}" r="3" fill="{SKY}"/>' for x, y in peers)
    pd = ''.join(f'<rect width="7" height="7" rx="1.5" fill="{LIME3}"><animateMotion dur="{2 + (i % 3) * .5}s" begin="{-i * .37:.2f}s" repeatCount="indefinite"><mpath href="#sp{i}"/></animateMotion></rect>' for i in range(10))
    steps = [
        ('1', 'Providers answer', 'The source list opens at once. Opening a title starts no torrent.'),
        ('2', 'You choose', 'Quick Play, a tapped row or OK on TV starts any source, checked or not.'),
        ('3', 'Engine joins the swarm', 'A local stream engine on 127.0.0.1 fetches the exact file index.'),
        ('4', 'Still connecting to peers…', 'Slow starts are given time, never recorded as a failed source.'),
        ('5', 'First frame', 'The same player keeps going. Back always works; sessions are cleaned up.'),
    ]
    st = ''
    for i, (n, t, d) in enumerate(steps):
        y = 78 + i * 72
        st += (f'<g class="st s{i}"><circle cx="520" cy="{y}" r="17" fill="#0E1A14" stroke="{SKY if i < 4 else LIME}" stroke-width="2"/>'
               f'<text x="520" y="{y + 5}" text-anchor="middle" class="mono" font-size="14" font-weight="800" fill="{SKY if i < 4 else LIME}">{n}</text>'
               f'<text x="552" y="{y - 2}" class="disp" font-size="19" font-weight="740" fill="{INK}">{e(t)}</text>'
               f'<text x="552" y="{y + 20}" class="sans" font-size="14" fill="{MUTED}">{e(d)}</text></g>')
        if i < 4:
            st += f'<line x1="520" y1="{y + 19}" x2="520" y2="{y + 53}" stroke="{SKY}" stroke-opacity=".35" stroke-dasharray="3 4"/>'
    swarm = f"""
<text x="40" y="44" class="mono" font-size="13" font-weight="700" letter-spacing="4" fill="{SKY}">FREE P2P · ANDROID MOBILE · ANDROID TV · WINDOWS</text>
<circle cx="{cx}" cy="{cy}" r="190" fill="url(#halo)"/>
{pl}{pn}<g class="motion">{pd}</g>
<rect x="{cx - 38}" y="{cy - 38}" width="76" height="76" rx="18" fill="url(#dev)" stroke="{LIME}" stroke-width="2"/>
<path d="M{cx - 10} {cy - 16} L{cx + 16} {cy} L{cx - 10} {cy + 16} Z" fill="{BG0}"/>
<text x="{cx}" y="{cy + 64}" text-anchor="middle" class="mono" font-size="12" font-weight="700" fill="{LIME}">127.0.0.1</text>
{st}
<text x="40" y="446" class="sans" font-size="13" fill="{DIM}">As with any BitTorrent client, your IP address and the torrent are visible to peers, trackers and the DHT. Whether a torrent plays depends on its swarm at that moment.</text>
"""
    css = ''.join(f'.s{i} {{ animation: step 10s ease-in-out {-10 + i * 2:.0f}s infinite both; }}' for i in range(5))
    css += '@keyframes step { 0%,100% { opacity: .55; } 8%,20% { opacity: 1; } 30% { opacity: .55; } }'
    defs = (f'<radialGradient id="halo" cx=".5" cy=".5" r=".5"><stop offset="0" stop-color="{SKY}" stop-opacity=".14"/><stop offset="1" stop-color="{SKY}" stop-opacity="0"/></radialGradient>'
            f'<linearGradient id="dev" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="{LIME2}"/><stop offset="1" stop-color="#6FB31A"/></linearGradient>')
    out.append(write('p2p-lifecycle.svg', doc(1200, 470, swarm, 'The Free P2P lifecycle',
                                              'A local engine on 127.0.0.1 receives pieces from peers. Steps: providers answer and the list opens at once; you choose any source; the engine joins the swarm for the exact file index; slow starts wait with Still connecting to peers; the first frame plays in the same player.',
                                              css, defs)))

    # ------------------------------------------------------ status board ---
    cols = [
        ('SHIPPED', 'stable v0.7.9', LIME, ['Five builds + iOS sideload', 'Free P2P overhaul', 'Account recovery, deletion', 'Provider credential sync', 'Android TV UI rebuild', 'Supabase hardening']),
        ('PUBLIC BETA', 'v0.7.10-beta.4', AMBER, ['ExoPlayer default on TV', 'TV source picker redesign', 'Phone QR sign-in scanner', 'Clearer provider sync', 'Rebuilt update checker', '"Later" remembered 24 h']),
        ('IN PRODUCTION', 'ongoing', SKY, ['Real-device validation', 'Free P2P on real devices', 'SignPath code signing', 'ExoPlayer on phones', 'Exact-file subs, Android', 'Backend portability', 'Watch Party (draft PR #97)']),
        ('ON THE HORIZON', 'planned', VIOLET, ['Free P2P on iOS', 'Free P2P on macOS', 'Signed Windows releases', 'Media session / PiP', 'Linux desktop target', 'Stable cross-platform v1']),
        ('KNOWN LIMITS', 'today', CORAL, ['Unsigned Win + macOS', 'iOS re-sign every 7 days', 'PikPak API undocumented', 'P2P relies on the swarm', 'AI Sinhala: Free P2P only', 'Analytics always on']),
    ]
    stripes = ''.join(f'<path d="M{x} 0 h40 l-30 54 h-40 z" fill="{"#EEF5DC" if i % 2 == 0 else "#0A0F08"}"/>' for i, x in enumerate(range(0, 1300, 40)))
    board = f"""
<g class="clap"><rect x="0" y="0" width="1200" height="54" fill="#0A0F08"/>{stripes}</g>
<rect x="0" y="54" width="1200" height="6" fill="{LIME}" opacity=".85"/>
<g class="mono" font-size="13" font-weight="700" letter-spacing="2">
<text x="40" y="96" fill="{DIM}">PRODUCTION</text><text x="40" y="122" fill="{INK}" font-size="20">ORVIX</text>
<text x="300" y="96" fill="{DIM}">STABLE</text><text x="300" y="122" fill="{LIME}" font-size="20">v0.7.9</text>
<text x="560" y="96" fill="{DIM}">PUBLIC BETA</text><text x="560" y="122" fill="{AMBER}" font-size="20">v0.7.10-beta.4</text>
<text x="880" y="96" fill="{DIM}">BOARD UPDATED</text><text x="880" y="122" fill="{INK}" font-size="20">DEC 2026</text></g>
<line x1="30" y1="142" x2="1170" y2="142" stroke="{LIME}" stroke-opacity=".2"/>
"""
    for i, (t, sub, c, items) in enumerate(cols):
        x = 24 + i * 232
        board += (f'<rect x="{x}" y="160" width="222" height="372" rx="14" fill="#0B1209" stroke="{c}" stroke-opacity=".5"/>'
                  f'<rect x="{x}" y="160" width="222" height="46" rx="14" fill="{c}" fill-opacity=".14"/>'
                  f'<text x="{x + 16}" y="183" class="mono" font-size="13" font-weight="800" letter-spacing="2" fill="{c}">{t}</text>'
                  f'<text x="{x + 16}" y="200" class="mono" font-size="11" fill="{MUTED}">{e(sub)}</text>')
        for k, it in enumerate(items):
            y = 238 + k * 41
            board += (f'<g class="it" style="animation-delay:{-(i * 6 + k) * .35:.2f}s"><circle cx="{x + 20}" cy="{y - 5}" r="3.5" fill="{c}"/>'
                      f'<text x="{x + 32}" y="{y}" class="sans" font-size="13.5" fill="{INK}" fill-opacity=".92">{e(it)}</text></g>')
    css = ('.clap { transform-origin: 0 54px; animation: clap 6s ease-in-out infinite both; } @keyframes clap { 0%,8%,100% { transform: rotate(0); } 4% { transform: rotate(-4deg); } }'
           '.it { animation: it 10.5s ease-in-out infinite both; } @keyframes it { 0%,100% { opacity: .82; } 5% { opacity: 1; } 12% { opacity: .82; } }')
    out.append(write('status-board.svg', doc(1200, 562, board, 'Orvix production board',
                                             'Shipped in stable v0.7.9, in public beta v0.7.10-beta.4, in production (ongoing, including Watch Party in draft PR #97), on the horizon (planned) and known limits, as of December 2026.', css)))

    # ---------------------------------------------------------- timeline ---
    eras = [('v0.2', 'Go prototype', 'Pikora roots'), ('v0.3', 'Flutter MVP', 'PikPak + libmpv'), ('v0.4', 'Library &', 'custom Home'),
            ('v0.5', 'Orvix rebrand', '+ TorBox'), ('v0.5.9', 'Free streaming', 'ranking'), ('v0.6', 'Accounts &', 'local-first sync'),
            ('v0.7.0', 'AI Sinhala', 'beta begins'), ('v0.7.5', 'First stable', '+ Android & TV'), ('v0.7.7', 'New identity', '+ macOS'),
            ('v0.7.9', 'Stable today', '+ iPhone & iPad'), ('v0.7.10β', 'Public beta', 'in progress')]
    fw2, x0 = 102, 39
    tl = f'<rect x="0" y="70" width="1200" height="200" fill="#080C07"/>'
    tl += ''.join(f'<rect x="{x}" y="80" width="14" height="10" rx="2.5" fill="#020302"/><rect x="{x}" y="250" width="14" height="10" rx="2.5" fill="#020302"/>' for x in range(8, 1200, 27))
    for i, (v, a, b) in enumerate(eras):
        x = x0 + i * fw2
        now = i == len(eras) - 1
        cur = v == 'v0.7.9'
        stroke = AMBER if now else (LIME if cur else LIME)
        tl += (f'<g class="fr f{i}"><rect x="{x}" y="100" width="{fw2 - 8}" height="140" rx="6" fill="url(#frm)" stroke="{stroke}" stroke-opacity="{.9 if (now or cur) else .35}" stroke-width="{2 if (now or cur) else 1}"/>'
               f'<text x="{x + (fw2 - 8) / 2}" y="140" text-anchor="middle" class="mono" font-size="14" font-weight="800" fill="{AMBER if now else LIME}">{e(v)}</text>'
               f'<text x="{x + (fw2 - 8) / 2}" y="184" text-anchor="middle" class="sans" font-size="11.5" font-weight="650" fill="{INK}">{e(a)}</text>'
               f'<text x="{x + (fw2 - 8) / 2}" y="203" text-anchor="middle" class="sans" font-size="10.5" fill="{MUTED}">{e(b)}</text></g>')
    tl = (f'<text x="40" y="44" class="mono" font-size="13" font-weight="700" letter-spacing="4" fill="{LIME}">THE STORY SO FAR</text>'
          f'<text x="1160" y="44" text-anchor="end" class="mono" font-size="12" letter-spacing="2" fill="{DIM}">190+ PUBLIC RELEASES · 160+ OF THEM BETAS</text>' + tl
          + f'<text x="600" y="300" text-anchor="middle" class="sans" font-size="14" fill="{MUTED}">Windows first, then Android Mobile and Android TV (v0.7.5), macOS (v0.7.7) and iPhone and iPad (v0.7.9).</text>')
    css = ''.join(f'.f{i} {{ animation: lite 11s ease-in-out {-11 + i:.0f}s infinite both; }}' for i in range(len(eras)))
    css += '@keyframes lite { 0%,100% { opacity: .8; } 4% { opacity: 1; filter: drop-shadow(0 0 10px rgba(185,255,69,.55)); } 12% { opacity: .8; filter: none; } }'
    out.append(write('timeline.svg', doc(1200, 330, tl, 'The Orvix story so far',
                                         'v0.2 Go prototype (Pikora roots), v0.3 Flutter MVP, v0.4 Library and custom Home, v0.5 Orvix rebrand and TorBox, v0.5.9 free streaming ranking, v0.6 accounts and local-first sync, v0.7.0 AI Sinhala beta, v0.7.5 first stable with Android and Android TV, v0.7.7 new identity and macOS, v0.7.9 stable with iPhone and iPad, v0.7.10 public beta in progress.',
                                         css, f'<linearGradient id="frm" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#16260F"/><stop offset="1" stop-color="#0B1309"/></linearGradient>')))

    # ----------------------------------------------------------- roadmap ---
    lanes = [
        ('NOW', 'in progress', SKY, ['Real-device validation of v0.7.10', 'Free P2P reliability on devices', 'ExoPlayer ↔ MPV fallback hardening', 'Android TV focus and navigation', 'AI Sinhala sync correctness']),
        ('NEXT', 'planned', VIOLET, ['Signed Windows releases (SignPath)', 'Exact-file embedded subs on Android', 'Free P2P on macOS and iOS', 'Richer cloud/debrid task views', 'Backend portability boundaries']),
        ('LATER', 'direction', AMBER, ['Stable cross-platform v1', 'Production-quality TV experience', 'Broader provider ecosystem', 'Media session and PiP research', 'Linux desktop target']),
    ]
    rm = (f'<text x="40" y="44" class="mono" font-size="13" font-weight="700" letter-spacing="4" fill="{LIME}">COMING SOON</text>'
          f'<text x="1160" y="44" text-anchor="end" class="mono" font-size="12" letter-spacing="2" fill="{DIM}">DIRECTION FROM THE REPOSITORY · NOT COMMITMENTS</text>')
    for i, (t, sub, c, items) in enumerate(lanes):
        x = 30 + i * 384
        rm += (f'<rect x="{x}" y="70" width="372" height="310" rx="18" fill="#0B1209" stroke="{c}" stroke-opacity=".5"/>'
               f'<text x="{x + 24}" y="122" class="disp" font-size="40" font-weight="850" letter-spacing="-1" fill="{c}">{t}</text>'
               f'<text x="{x + 26}" y="146" class="mono" font-size="12" letter-spacing="2" fill="{MUTED}">{e(sub.upper())}</text>'
               f'<line x1="{x + 24}" y1="162" x2="{x + 348}" y2="162" stroke="{c}" stroke-opacity=".3"/>')
        for k, it in enumerate(items):
            y = 198 + k * 37
            rm += (f'<path d="M{x + 24} {y - 9} l9 5 l-9 5 z" fill="{c}"/>'
                   f'<text x="{x + 44}" y="{y}" class="sans" font-size="16" fill="{INK}" fill-opacity=".92">{e(it)}</text>')
        rm += f'<rect x="{x}" y="70" width="372" height="310" rx="18" fill="url(#sweep)" class="sw" style="animation-delay:{-i * 1.6:.1f}s"/>'
    css = '.sw { animation: sw 4.8s ease-in-out infinite both; } @keyframes sw { 0%,100% { opacity: 0; } 50% { opacity: 1; } }'
    defs = f'<linearGradient id="sweep" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#fff" stop-opacity="0"/><stop offset=".5" stop-color="#fff" stop-opacity=".035"/><stop offset="1" stop-color="#fff" stop-opacity="0"/></linearGradient>'
    out.append(write('roadmap.svg', doc(1200, 410, rm, 'Orvix roadmap direction',
                                        'Now: real-device validation, Free P2P reliability, ExoPlayer and MPV fallback, Android TV focus, AI Sinhala sync. Next: signed Windows releases, exact-file subtitles on Android, Free P2P on macOS and iOS, richer cloud task views, backend portability. Later: stable cross-platform v1, production-quality TV, broader provider ecosystem, media session and picture-in-picture research, Linux desktop.',
                                        css, defs)))

    # ------------------------------------------------------ architecture ---
    layers = [
        ('PRESENTATION', 'Flutter UI · lib/screens · lib/tv · lib/widgets', ['Home', 'Search', 'Details', 'Library', 'Clouds', 'Sources', 'Player', 'Settings', 'Account', 'TV shell'], LIME),
        ('DOMAIN & SERVICES', 'lib/services', ['Catalog', 'Media state', 'Source providers', 'Ranking', 'PikPak · TorBox', 'Real-Debrid · Premiumize', 'Playback', 'Subtitles · AI', 'Account', 'Telemetry · updater'], LIME2),
        ('RESOLUTION & PLAYBACK', 'cloud-resolved, direct and P2P media', ['Cloud-resolved HTTP', 'Direct HTTP', 'Free P2P on 127.0.0.1', 'MPV', 'ExoPlayer'], SKY),
        ('NATIVE ENGINES', 'pinned on purpose', ['media_kit / libmpv', 'ExoPlayer bridge', 'Stream server', 'orvix-media-engine (Go)', 'FFmpeg / FFmpegKit'], VIOLET),
        ('PLATFORM & BACKEND', 'storage, backend and delivery', ['Secure storage', 'Shared preferences', 'Supabase Auth', 'Edge Functions', 'GitHub Releases', 'GitHub Actions'], AMBER),
    ]
    ar = f'<text x="40" y="44" class="mono" font-size="13" font-weight="700" letter-spacing="4" fill="{LIME}">THE ORVIX CLIENT, LAYER BY LAYER</text>'
    for i, (t, sub, items, c) in enumerate(layers):
        y = 74 + i * 118
        sk = 26
        ar += (f'<path d="M{60 + sk} {y} H1160 L{1160 - sk} {y + 92} H60 Z" fill="url(#slab{i})" stroke="{c}" stroke-opacity=".55" class="slab" style="animation-delay:{-i * .8:.1f}s"/>'
               f'<text x="{92}" y="{y + 38}" class="mono" font-size="13" font-weight="800" letter-spacing="2.5" fill="{c}">{e(t)}</text>'
               f'<text x="{92}" y="{y + 62}" class="sans" font-size="13" fill="{MUTED}">{e(sub)}</text>')
        cx_, ry = 380, y + 14
        for it in items:
            wd = 14 + len(it) * 7.3
            if cx_ + wd > 1110:
                cx_, ry = 380, ry + 36
            ar += (f'<rect x="{cx_}" y="{ry}" width="{wd:.0f}" height="26" rx="13" fill="{BG0}" fill-opacity=".55" stroke="{c}" stroke-opacity=".45"/>'
                   f'<text x="{cx_ + wd / 2:.0f}" y="{ry + 17}" text-anchor="middle" class="sans" font-size="12.5" font-weight="600" fill="{INK}">{e(it)}</text>')
            cx_ += wd + 8
        if len(items) > 5 and i < 2:
            pass
        if i < len(layers) - 1:
            ar += f'<path id="up{i}" d="M{300 + i * 120} {y + 92} V{y + 118}" stroke="{c}" stroke-opacity=".5" stroke-width="2" stroke-dasharray="3 4"/>'
    ar += '<g class="motion">' + ''.join(f'<circle r="4" fill="{LIME3}"><animateMotion dur="1.6s" begin="{i * .3:.1f}s" repeatCount="indefinite"><mpath href="#up{i}"/></animateMotion></circle>' for i in range(4)) + '</g>'
    defs = ''.join(f'<linearGradient id="slab{i}" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="{c}" stop-opacity=".16"/><stop offset=".6" stop-color="#0B1209" stop-opacity=".9"/><stop offset="1" stop-color="#0B1209"/></linearGradient>' for i, (_, _, _, c) in enumerate(layers))
    css = '.slab { animation: slab 4s ease-in-out infinite both; } @keyframes slab { 0%,100% { stroke-opacity: .45; } 50% { stroke-opacity: .95; } }'
    out.append(write('architecture.svg', doc(1200, 670, ar, 'Orvix architecture layers',
                                             'Presentation (Flutter UI), domain and services, resolution and playback (cloud-resolved HTTP, direct HTTP, Free P2P, MPV, ExoPlayer), native engines (media_kit/libmpv, ExoPlayer bridge, stream server, orvix-media-engine, FFmpeg) and platform and backend (secure storage, shared preferences, Supabase Auth and Edge Functions, GitHub Releases and Actions).',
                                             css, defs)))

    # ------------------------------------------------------- end credits ---
    credits = [
        ('flutter', 'User interface', 'Flutter · Dart · Material 3'),
        ('mpv', 'Player on every platform', 'media_kit / libmpv (Debrify fork)'),
        ('kotlin', 'Android player bridge', 'ExoPlayer via Kotlin'),
        ('ffmpeg', 'Media tools', 'FFmpeg · FFmpegKit HTTPS 2.6.2'),
        ('go', 'Media engine', 'orvix-media-engine in Go'),
        ('stremio', 'Sources and P2P engine', 'Stremio add-ons · stream-server'),
        ('supabase', 'Backend', 'Supabase Auth · Postgres · Edge Functions'),
        ('deno', 'Edge Function runtime', 'Deno / TypeScript'),
        ('android', 'Android builds', 'generated in CI, patched by tools/'),
        ('apple', 'Apple builds', 'macOS ZIP · unsigned iOS IPAs'),
        ('githubactions', 'Automation', 'GitHub Actions · CI + release'),
        ('renovate', 'Dependencies', 'Renovate · reviewed like any PR'),
    ]
    cr = (f'<text x="600" y="58" text-anchor="middle" class="mono" font-size="14" font-weight="700" letter-spacing="8" fill="{LIME}">THE CAST &amp; CREW</text>'
          f'<text x="600" y="86" text-anchor="middle" class="sans" font-size="14" fill="{DIM}">Technologies Orvix is built with. Brand names and logos belong to their owners.</text>')
    for i, (slug, role, tech) in enumerate(credits):
        col, row = i % 2, i // 2
        x = 70 + col * 560
        y = 122 + row * 68
        hexc = '#' + g['ICONS'][slug]['hex']
        fillc = INK if hexc.lower() in ('#000000', '#691f69', '#007808', '#02569b', '#0175c2') else hexc
        cr += (f'<g class="cr" style="animation-delay:{-i * .5:.1f}s"><rect x="{x}" y="{y}" width="500" height="56" rx="14" fill="#0B1209" stroke="{LIME}" stroke-opacity=".16"/>'
               f'<circle cx="{x + 30}" cy="{y + 28}" r="19" fill="{BG0}"/>{icon(slug, x + 18, y + 16, 24, fillc)}'
               f'<text x="{x + 62}" y="{y + 24}" class="mono" font-size="11" font-weight="700" letter-spacing="2" fill="{DIM}">{e(role.upper())}</text>'
               f'<text x="{x + 62}" y="{y + 44}" class="sans" font-size="16" font-weight="650" fill="{INK}">{e(tech)}</text></g>')
    css = '.cr { animation: cr 6s ease-in-out infinite both; } @keyframes cr { 0%,100% { opacity: .85; } 8% { opacity: 1; } 20% { opacity: .85; } }'
    out.append(write('credits.svg', doc(1200, 540, cr, 'Technologies Orvix is built with',
                                        '; '.join(f'{r}: {t}' for _, r, t in credits), css)))

    # ---------------------------------------------------------- terminal ---
    lines = [
        ('$', 'flutter pub get', ''),
        ('', 'Got dependencies!', 'ok'),
        ('$', 'flutter analyze lib --no-fatal-warnings --no-fatal-infos', ''),
        ('', 'analysis finished', 'ok'),
        ('$', 'flutter test', ''),
        ('', 'regression suite: playback · P2P · subtitles · AI Sinhala · TV · accounts', 'ok'),
        ('$', 'cd tools/orvix-media-engine && go test ./...', ''),
        ('', 'ok    orvix-media-engine', 'ok'),
        ('$', 'deno test --allow-read --no-remote supabase/functions/orvix-admin/ supabase/functions/orvix-telemetry/', ''),
        ('', 'Control Center and telemetry suites', 'ok'),
    ]
    tm = (f'<rect x="0" y="0" width="1200" height="44" fill="#0E150C"/>'
          f'<circle cx="28" cy="22" r="7" fill="#FF5F57"/><circle cx="52" cy="22" r="7" fill="#FEBC2E"/><circle cx="76" cy="22" r="7" fill="#28C840"/>'
          f'<text x="600" y="27" text-anchor="middle" class="mono" font-size="13" fill="{DIM}">orvix — validate like CI (illustrative output)</text>')
    for i, (p, t, kind) in enumerate(lines):
        y = 80 + i * 30
        if p:
            tm += (f'<g class="ln" style="animation-delay:{i * .6:.1f}s"><text x="32" y="{y}" class="mono" font-size="15" fill="{LIME}">❯</text>'
                   f'<text x="54" y="{y}" class="mono" font-size="15" fill="{INK}">{e(t)}</text></g>')
        else:
            tm += (f'<g class="ln" style="animation-delay:{i * .6:.1f}s"><text x="54" y="{y}" class="mono" font-size="14" fill="{LIME2}">✓</text>'
                   f'<text x="76" y="{y}" class="mono" font-size="14" fill="{MUTED}">{e(t)}</text></g>')
    tm += f'<rect x="54" y="{80 + len(lines) * 30 - 14}" width="10" height="18" fill="{LIME}" class="cur"/>'
    css = ('.ln { animation: ln 9s steps(1) infinite both; } @keyframes ln { 0% { opacity: 1; } }'
           '.cur { animation: cur 1s steps(2) infinite both; } @keyframes cur { 50% { opacity: 0; } }')
    out.append(write('terminal.svg', doc(1200, 420, tm, 'Validate like CI',
                                         'Terminal running flutter pub get, flutter analyze lib --no-fatal-warnings --no-fatal-infos, flutter test, go test for the media engine and deno test for the Control Center and telemetry functions. Output is illustrative.',
                                         css, radius=16)))

    # ------------------------------------------------------ release line ---
    st_ = [('develop', 70, LIME), ('release branch', 230, LIME), ('metadata', 390, LIME), ('validate', 540, LIME)]
    builds = [('Windows', 100), ('macOS', 152), ('iOS Modern', 204), ('iOS Legacy', 256), ('Android Mobile', 308), ('Android TV', 360)]
    rl = (f'<text x="40" y="44" class="mono" font-size="13" font-weight="700" letter-spacing="4" fill="{LIME}">RELEASE ASSEMBLY LINE · prerelease.yml</text>'
          f'<path id="belt" d="M70 230 H1130" stroke="{LINE}" stroke-width="14" stroke-linecap="round"/>'
          f'<path d="M70 230 H1130" stroke="{LIME}" stroke-opacity=".35" stroke-width="2" stroke-dasharray="8 10" class="bl"/>')
    for name, x, c in st_:
        rl += (f'<circle cx="{x}" cy="230" r="24" fill="#0B1209" stroke="{c}" stroke-width="2"/><circle cx="{x}" cy="230" r="7" fill="{c}"/>'
               f'<text x="{x}" y="282" text-anchor="middle" class="sans" font-size="15" font-weight="650" fill="{INK}">{e(name)}</text>')
    rl += (f'<text x="230" y="302" text-anchor="middle" class="mono" font-size="11" fill="{DIM}">+ pubspec bump</text>'
           f'<text x="390" y="302" text-anchor="middle" class="mono" font-size="11" fill="{DIM}">version · platforms</text>'
           f'<text x="540" y="302" text-anchor="middle" class="mono" font-size="11" fill="{DIM}">analyze · tests · smoke</text>')
    for name, y in builds:
        rl += (f'<path d="M564 230 C640 230 640 {y} 700 {y}" fill="none" stroke="{LIME}" stroke-opacity=".3" stroke-width="1.5"/>'
               f'<rect x="700" y="{y - 18}" width="170" height="36" rx="10" fill="#0B1209" stroke="{LIME}" stroke-opacity=".45"/>'
               f'<text x="785" y="{y + 5}" text-anchor="middle" class="sans" font-size="14" font-weight="600" fill="{INK}">{e(name)}</text>'
               f'<path d="M870 {y} C930 {y} 930 230 990 230" fill="none" stroke="{LIME}" stroke-opacity=".3" stroke-width="1.5"/>')
    rl += (f'<rect x="990" y="176" width="180" height="108" rx="16" fill="url(#pub)" stroke="{LIME}" stroke-width="2"/>'
           f'<text x="1080" y="210" text-anchor="middle" class="mono" font-size="12" font-weight="800" letter-spacing="2" fill="{BG0}">PUBLISH SCRIPT</text>'
           f'<text x="1080" y="236" text-anchor="middle" class="sans" font-size="14" font-weight="700" fill="{BG0}">draft → verify</text>'
           f'<text x="1080" y="256" text-anchor="middle" class="sans" font-size="14" font-weight="700" fill="{BG0}">every asset → publish</text>'
           f'<text x="600" y="420" text-anchor="middle" class="sans" font-size="14" fill="{MUTED}">Non-stable pushes stay private drafts; a public prerelease needs distribution: public; stable branches publish a full release.</text>')
    rl += f'<g class="motion"><rect width="16" height="12" rx="3" y="-6" x="-8" fill="{LIME3}"><animateMotion dur="5s" repeatCount="indefinite"><mpath href="#belt"/></animateMotion></rect></g>'
    css = '.bl { animation: bl 1s linear infinite both; } @keyframes bl { to { stroke-dashoffset: -18; } }'
    defs = f'<linearGradient id="pub" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="{LIME2}"/><stop offset="1" stop-color="#7FC21E"/></linearGradient>'
    out.append(write('release-line.svg', doc(1200, 450, rl, 'Release assembly line',
                                             'develop, release branch with a pubspec bump, metadata (version and platforms), validate (analyze, tests, smoke tests), then Windows, macOS, iOS Modern, iOS Legacy, Android Mobile and Android TV builds, then the publish script uploads a draft, verifies every asset and publishes.',
                                             css, defs)))

    # ----------------------------------------------------------- end card ---
    lock, (lw, lh) = png_data_uri(brand('tv_banner.png'), size=(1200, 1200), box=(70, 90, 1925, 690), jpeg=True)
    dw = 760
    dh = dw * lh / lw
    ec = f"""
<rect width="1200" height="420" fill="#010201"/>
<rect width="1200" height="420" fill="url(#ecg)"/>
<g mask="url(#lm)"><image x="{600 - dw / 2:.1f}" y="18" width="{dw}" height="{dh:.1f}" href="{lock}"/></g>
<text x="600" y="{18 + dh + 28:.0f}" text-anchor="middle" class="mono" font-size="16" font-weight="700" letter-spacing="9" fill="{LIME}">DISCOVER · RESOLVE · PLAY</text>
<text x="600" y="{18 + dh + 62:.0f}" text-anchor="middle" class="sans" font-size="15" fill="{MUTED}">An independent open-source project, built in the open by @ish4ra · AGPL-3.0-only · official builds only on GitHub Releases</text>
"""
    defs = (f'<radialGradient id="ecg" cx=".5" cy=".4" r=".6"><stop offset="0" stop-color="{LIME}" stop-opacity=".06"/><stop offset="1" stop-color="{LIME}" stop-opacity="0"/></radialGradient>'
            f'<radialGradient id="lmg" cx=".5" cy=".5" r=".5"><stop offset=".72" stop-color="#fff"/><stop offset="1" stop-color="#000"/></radialGradient>'
            f'<mask id="lm"><rect x="{600 - dw / 2:.1f}" y="18" width="{dw}" height="{dh:.1f}" fill="url(#lmg)"/></mask>')
    out.append(write('end-card.svg', doc(1200, 420, ec, 'Orvix: discover, resolve, play',
                                         'The Orvix logo with the line Discover, Resolve, Play. An independent open-source project built in the open by ish4ra, AGPL-3.0-only, official builds only on GitHub Releases.',
                                         defs=defs, radius=22)))
    return out
