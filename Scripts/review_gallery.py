"""Build an offline comparison from validated review files. Never stage raw XCTest output."""
from pathlib import Path
import argparse
import hashlib
import html
import json
import re
import zipfile

from review_gates import SOURCE_30, SCREEN_NAMES, SCIENTIFIC_NAMES, BASE, ORIGINAL, require

ROUTES = {
    'calculator': ('Calculator', 'Launch the app. Enter 128 + 36 and tap Equals.'),
    'scientific': ('Scientific', 'Keep 128 + 36 on screen and switch to Scientific Calculator.'),
    'scientific-wide': ('Scientific in landscape', 'Rotate the scientific calculator to landscape.'),
    'long': ('Long entry', 'Tap Clear all and enter 1234567890123.'),
    'error': ('Calculation error', 'Clear the entry, enter 1 ÷ 0 and tap Equals.'),
    'empty': ('Empty library', 'Open a newly configured disposable library.'),
    'import': ('File import', 'Tap Add to Library and Import from Files.'),
    'library': ('Populated library', 'Add the sample image through Photos & Videos and keep the original.'),
    'selection': ('Selection', 'Press and hold the sample thumbnail.'),
    'viewer': ('Viewer', 'Cancel selection and open the sample image.'),
    'details': ('Item details', 'Swipe up on the open image.'),
    'metadata': ('Capture metadata', 'Open Details and choose Date & Location.'),
    'settings': ('Settings', 'Tap Collections, then the Settings gear.'),
    'appearance': ('Appearance', 'Open Settings from Collections and tap Appearance.'),
    'backup': ('Backups', 'Open Settings from Collections and tap Backups.'),
    'restore': ('Restore', 'Choose Import Backup from Backups.'),
    'verify': ('Recovery check', 'Open Backups and choose Check a Backup.'),
}
VARIANTS = ('original', 'A', 'B')
MODES = ('light','dark')
TEMPLATE = """<!doctype html>
<html lang="en"><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src 'self' data:; style-src 'unsafe-inline'; script-src 'unsafe-inline'; base-uri 'none'">
<title>Calc84 • Native review</title>
<style>
*{box-sizing:border-box}body{margin:auto;padding:24px clamp(14px,4vw,72px);background:#0b141b;color:#f4fafc;
font:16px/1.5 system-ui,sans-serif;max-width:1500px}header,nav,.filters{display:flex;align-items:center;
justify-content:space-between;gap:12px;flex-wrap:wrap}h1{font-size:clamp(24px,4vw,38px);letter-spacing:-.04em;
line-height:1.1;margin:10px 0}h2{font-size:21px;letter-spacing:-.02em;margin:0}
small,p{color:#bbced9}p{margin:8px 0 20px}strong{color:#78ebd3}
button,select{font:inherit;min-height:44px;padding:6px 14px;border:1px solid #486171;border-radius:16px;
background:#152630;color:inherit}button[aria-pressed=true]{background:#89ead9;color:#092128}
:focus-visible{outline:3px solid #ffda8b;outline-offset:3px}
.strip{display:flex;gap:20px;overflow-x:auto;scroll-snap-type:x mandatory;padding:12px 2px 22px}
figure{margin:0;flex:1 0 27%;scroll-snap-align:center;text-align:center}
img{background:#162934;border:1px solid #374f60;width:100%;max-height:71vh;object-fit:contain;
border-radius:18px;display:block;margin-top:12px}a{color:#96eadd}figcaption small{display:block}
section[hidden],figure[hidden]{display:none}footer{border-top:1px solid #344a56;padding-top:16px}
@media(max-width:820px){figure{flex:0 0 90%}.strip{gap:10px}body{padding:16px}img{max-height:65vh}}
</style>
<header><div><strong>CALC84 / iOS</strong><h1>Native comparison</h1></div>
<div class="filters"><button id="light" aria-pressed="true">Light</button><button id="dark" aria-pressed="false">Dark</button></div></header>
<p>iPhone 17 Pro Max Simulator · iOS 26.2 · synthetic media. Swipe across the designs or open an image at full size.</p>
<nav><button id="prev">← Previous</button><select id="screen" aria-label="Screen">OPTIONS</select><button id="next">Next →</button></nav>
<main aria-live="polite">ROWS</main>
<footer><strong>Display modes</strong>
<p>A and B use System display mode. Light and Dark show the two simulator appearances. B has an alternate Settings layout.</p>
<small>Original 0.17.0 (37) · BASE_REV<br>Review 0.17.0 (42) · HEAD_REV<br>Images show simulator builds. The separate device package uses design A.</small></footer>
<script>
const s=document.querySelector('#screen'), sections=Array.from(document.querySelectorAll('section'));
let mode='light';
function draw(){sections.forEach((el,i)=>{el.hidden=i!==s.selectedIndex});
const panel=sections[s.selectedIndex];panel.querySelectorAll('figure').forEach(el=>el.hidden=el.dataset.mode!==mode);
for(const t of ['light','dark'])document.getElementById(t).setAttribute('aria-pressed',String(mode===t));
panel.querySelector('.strip').scrollLeft=0}
function step(n){s.selectedIndex=(s.selectedIndex+n+sections.length)%sections.length;draw()}
s.onchange=draw;document.querySelector('#prev').onclick=()=>step(-1);document.querySelector('#next').onclick=()=>step(1);
for(const t of ['light','dark'])document.getElementById(t).onclick=()=>{mode=t;draw()};
document.addEventListener('keydown',e=>{if(e.target===s||e.altKey||e.ctrlKey||e.metaKey)return;
if(e.key==='ArrowLeft'||e.key==='ArrowRight'){e.preventDefault();step(e.key==='ArrowLeft'?-1:1)}});draw()
</script></html>"""


def build(input_dir, report, out):
    require(re.fullmatch('[0-9a-f]{40}', report['sha']), 'Invalid candidate revision')
    historical = 'baseline' in report
    if historical:
        require(report['baseline'] == BASE and report['directUpdates']['37'] == ORIGINAL, 'Invalid revisions')
    elif report.get('scope') == 'current-only':
        require(not report.get('journeyUpdates') and report.get('installed', {}).get('name') == 'Calc84',
                'Missing current installation evidence')
    else:
        require(report.get('journeyUpdates') == {'30': SOURCE_30}, 'Missing build 30 upgrade evidence')
    variants = list(zip(VARIANTS, ('Original · 37','A · 42','B · 42')))
    if not historical:
        variants = variants[1:]
    require(SCREEN_NAMES | SCIENTIFIC_NAMES == {'review-'+s for s in ROUTES}, 'Route list differs from screenshot allowlist')
    require(not out.exists() and not out.with_suffix('.zip').exists(), 'Choose a new output path')
    options, sections, verified = [], [], {}
    for index, (page, (name, taps)) in enumerate(ROUTES.items(), 1):
        options.append(f'<option>{index} / {len(ROUTES)} · {html.escape(name)}</option>')
        cells = []
        for mode in MODES:
            for variant, caption in variants:
                group = variant + '-' + mode
                scientific = 'review-' + page in SCIENTIFIC_NAMES
                if scientific:
                    group = 'calculator-' + group
                filename = 'review-' + page + '.png'
                source = input_dir / group / filename
                expected = report['extraScreens' if scientific else 'captures'][group]['review-' + page]
                data = source.read_bytes()
                require(data[:8] == b'\x89PNG\r\n\x1a\n' and hashlib.sha256(data).hexdigest() == expected,
                        'Unverified capture ' + group + '/' + filename)
                relative = 'screens/' + group + '/' + filename
                verified[relative] = data
                alt = html.escape(name + ', ' + caption + ', ' + mode + ' appearance')
                cells.append(f'<figure data-mode="{mode}"><figcaption><b>{caption}</b><small>{mode}</small></figcaption>'
                             f'<a href="{relative}"><img loading="lazy" src="{relative}" alt="{alt}"></a></figure>')
        sections.append('<section hidden><p>' + html.escape(taps) + '</p><div class="strip">' + ''.join(cells) + '</div></section>')
    page = TEMPLATE.replace('OPTIONS', ''.join(options)).replace('ROWS', ''.join(sections))
    if not historical:
        page = page.replace('Original 0.17.0 (37) · BASE_REV<br>', '')
    page = page.replace('BASE_REV', ORIGINAL[:12]).replace('HEAD_REV', report['sha'][:12])
    out.mkdir(parents=True)
    for dest, data in verified.items():
        (out/dest).parent.mkdir(parents=True, exist_ok=True)
        (out/dest).write_bytes(data)
    (out/'index.html').write_text(page, encoding='utf-8')
    with zipfile.ZipFile(out.with_suffix('.zip'), 'x', zipfile.ZIP_DEFLATED) as z:
        for name in sorted([*verified, 'index.html']):
            z.write(out/name, name)
    print('Comparison verified', len(verified), 'original PNGs')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('screens', type=Path, help='Merged extracted native QA screenshots')
    parser.add_argument('report', type=Path, help='Verified native-review.json from the same revision')
    parser.add_argument('out', type=Path)
    args = parser.parse_args()
    build(args.screens, json.loads(args.report.read_text()), args.out)
