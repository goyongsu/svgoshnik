const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const root = path.join(__dirname, '../SVGoshnik/Assets.xcassets');
const modes = ['light', 'dark', 'light-high', 'dark-high'];
const tags = ['Red','Orange','Amber','Yellow','Lime','Green','Teal','Cyan','Blue','Indigo','Purple','Pink'];
const rgb = hex => { if(hex.length===3) hex=[...hex].map(x=>x+x).join(""); return [0,2,4].map(i=>parseInt(hex.slice(i,i+2),16)/255); };
const linear = v => v <= 0.04045 ? v/12.92 : ((v+0.055)/1.055)**2.4;
const luminance = ([r,g,b])=>0.2126*linear(r)+0.7152*linear(g)+0.0722*linear(b);
const contrast = (a,b) => {
    const values=[luminance(a),luminance(b)].sort((x,y)=>y-x);
    return (values[0]+0.05)/(values[1]+0.05);
};
function colors(name) {
    const contents=JSON.parse(fs.readFileSync(path.join(root,name+'.colorset','Contents.json')));
    const result={};
    for (const entry of contents.colors) {
        const appearance=entry.appearances||[];
        const dark=appearance.some(x=>x.appearance==='luminosity'&&x.value==='dark');
        const increased=appearance.some(x=>x.appearance==='contrast'&&x.value==='high');
        const key=(dark?'dark':'light')+(increased?'-high':'');
        assert.equal(entry.color['color-space'],'srgb',name);
        const c=entry.color.components;
        assert.equal(Number(c.alpha),1,name+' must be opaque');
        assert.ok(!result[key],name+' duplicate '+key);
        result[key]=[c.red,c.green,c.blue].map(Number);
        assert.ok(result[key].every(x=>Number.isFinite(x)&&x>=0&&x<=1),name);
    }
    assert.deepEqual(Object.keys(result).sort(),[...modes].sort(),name+' variants');
    return result;
}
let minNormal=Infinity,minIncreased=Infinity;
function pair(ink,fill) {
    const fg=colors(ink), bg=colors(fill);
    for(const mode of modes) {
        const ratio=contrast(fg[mode],bg[mode]);
        if(mode.endsWith('-high')) minIncreased=Math.min(minIncreased,ratio);
        else minNormal=Math.min(minNormal,ratio);
        assert.ok(ratio>=(mode.endsWith('-high')?7:4.5),ink+' '+mode+' contrast '+ratio.toFixed(2));
    }
}
for(const tag of tags) pair('Tag'+tag+'Ink','Tag'+tag+'Fill');
pair('OriginManualInk','OriginManualFill');
pair('NounCanvasInk','NounCanvas');
// Representative ordinary and selected macOS-style surfaces: check our
// custom status text and sidebar swatches independently of actual material.
const lightSurfaces=['FFFFFF','F2F2F5','D6E4FC'].map(rgb);
const darkSurfaces=['1E1E20','303034','25344C'].map(rgb);
for(const name of [...tags.map(t=>'Tag'+t+'Ink'),'StatusSuccess','StatusWarning','StatusError']){
    const c=colors(name);
    for(const mode of modes) {
        const surfaces=mode.startsWith('dark')?darkSurfaces:lightSurfaces;
        for(const surface of surfaces) {
            const ratio=contrast(c[mode],surface);
            assert.ok(ratio>=4.5,name+' contrast on representative '+mode+' surface '+ratio.toFixed(2));
        }
    }
}
// Inspector surface has its own neutral colors in all appearance variants.
const inspector=colors('InspectorSurface');
for(const mode of modes) {
    const isDark=mode.startsWith('dark');
    const bg=inspector[mode];
    assert.ok(contrast(bg,isDark?[1,1,1]:[0,0,0])>=7,'inspector primary text contrast');
    for(const name of ['StatusSuccess','StatusWarning','StatusError']) {
        assert.ok(contrast(colors(name)[mode],bg)>=4.5,name+' contrast on inspector '+mode);
    }
    assert.ok(Math.max(...bg)-Math.min(...bg)<0.02,'neutral inspector surface');
}
const toolbar=fs.readFileSync(path.join(__dirname,'../SVGoshnik/ContentView.swift'),'utf8');
assert.ok(toolbar.includes('ControlGroup {') && toolbar.includes('.menuIndicator(.hidden)'),'split export group with exactly one chevron');
assert.ok(toolbar.includes('workspace.export(selectedOnly: true, zip: false)'),'primary export is selected SVGs to folder');
const sidebar=toolbar.slice(toolbar.indexOf('private var sidebar:'),toolbar.indexOf('private func tagRow'));
assert.ok(!sidebar.includes('.scrollContentBackground(.hidden)') && !sidebar.includes('.background(Color(nsColor: .windowBackgroundColor))'),'restore native sidebar material');
const models=fs.readFileSync(path.join(__dirname,'../SVGoshnik/Models.swift'),'utf8');
const colorsUsed = [...models.matchAll(/conic-gradient\(#([0-9a-f]{6}|[0-9a-f]{3}) 25%,#([0-9a-f]{6}|[0-9a-f]{3})/gi)].map(m=>[m[1],m[2]]);
assert.equal(colorsUsed.length,2,'two chessboard palettes');
for(const color of colorsUsed[0]) {
    const square=rgb(color);
    assert.ok(contrast(rgb('000000'),square)>=3.5 && contrast(rgb('FFFFFF'),square)>=3.5,'balanced dark checker');
}
const preview=fs.readFileSync(path.join(__dirname,'../SVGoshnik/Preview.swift'),'utf8');
assert.ok(preview.includes('lastCanvasCSS != canvasCSS'),'the cache refreshes on canvas changes');
assert.ok(!/filter:\s*invert/i.test(preview),'do not invert artwork');
console.log('PASS: 12 adaptive tag pairs, source markers, status/preview colors; min chip contrast '+minNormal.toFixed(2)+':1, increased contrast '+minIncreased.toFixed(2)+':1; adaptive checker and cache key.');
