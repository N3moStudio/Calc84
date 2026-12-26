// Regenerate extension-only marks with the same resvg version as Scripts/icon.cjs.
// Original 84 uses the paths of the original two rounded counters and three strokes.
const fs = require('node:fs');
const path = require('node:path');
const { Resvg } = require('@resvg/resvg-js');
const root = path.join(__dirname, '..');
function write(name, svg) {
    const data = new Resvg(svg, { fitTo: { mode: 'width', value: 144 } }).render().asPng();
    fs.writeFileSync(path.join(root, 'Activity', 'Marks', name + '.png'), data);
}
for (const name of ['Division', 'Folded84', 'FourKeys', 'CEquals', 'TwinBars', 'Split84']) {
    const original = fs.readFileSync(path.join(root, 'Icons', 'Vectors', name + '.svg'), 'utf8');
    let svg = original.replace(/<path fill="#[\da-f]+" d="M0 0H\d+V\d+H0Z"\/>/i, '');
    if (svg === original) throw Error('Missing background for ' + name);
    const box = { Division: '155 155 944 944', Folded84: '150 150 954 954',
                  FourKeys: '167 167 690 690', CEquals: '193 193 868 868',
                  TwinBars: '140 140 744 744', Split84: '72 72 880 880' }[name];
    svg = svg.replace(/viewBox="[^"]+"/, 'viewBox="' + box + '"');
    if (name === 'FourKeys') svg = svg.replace('#2a1921', '#ff612e').replace('#ffefdf', '#271b1a');
    write(name, svg);
}
write('Classic', `<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="100 100 824 824">
<defs><linearGradient id="mint" x2="0" y2="1"><stop stop-color="#87f2e1"/><stop offset="1" stop-color="#1ac1ad"/></linearGradient></defs>
<g fill="none" stroke="#deefff"><rect x="188" y="268" width="232" height="234" rx="99" stroke-width="100"/>
<rect x="172" y="498" width="264" height="260" rx="103" stroke-width="104"/></g>
<path d="M726 275L567 585H867M805 437V757" stroke-linecap="round" stroke-linejoin="round" stroke-width="108" stroke="url(#mint)" fill="none"/></svg>`);
