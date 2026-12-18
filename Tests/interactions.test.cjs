const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const resources = path.join(__dirname, '../SVGoshnik/Resources');
const sandbox = vm.createContext({});
for (const f of ['svgo.js', 'pako.js', 'bridge.js']) {
    vm.runInContext(fs.readFileSync(path.join(resources, f), 'utf8'), sandbox, {filename: f});
}
const {plugins, interactions, interactionVersion} = JSON.parse(fs.readFileSync(path.join(resources, 'plugins.json'), 'utf8'));
assert.equal(interactionVersion, sandbox.svgo.VERSION);
const ids = plugins.map(p => p.id);
const kinds = ['conflict', 'risk', 'overlap', 'dependency'];
const general = ['@floatPrecision', '@transformPrecision', '@multipass'];
assert.equal(new Set(interactions.map(r => r.id)).size, interactions.length);
for (const r of interactions) {
    assert.ok(kinds.includes(r.kind), r.id);
    assert.ok(r.participants.filter(x => ids.includes(x)).length >= 2, r.id);
    assert.equal(new Set(r.participants).size, r.participants.length, r.id);
    assert.ok(r.participants.every(x => ids.includes(x) || general.includes(x)), r.id);
    for (const [field, key] of [['maxFloatPrecision','@floatPrecision'], ['maxTransformPrecision','@transformPrecision']]) {
        assert.equal(r[field] !== undefined, r.participants.includes(key), r.id);
        if (r[field] !== undefined) assert.ok(Number.isInteger(r[field]) && r[field] >= 0 && r[field] <= 8);
    }
    assert.ok(r.title && r.explanation.length > 40 && r.recommendation.length > 20, r.id);
}
// Mirror the native patch constraints for portable catalog validation.
// The native smoke test separately exercises the actual Swift implementation.
function active(rule, settings) {
    return rule.participants.every(id => {
        if(id === '@multipass') return settings.multipass;
        if(id === '@floatPrecision') return settings.floatPrecision <= rule.maxFloatPrecision;
        if(id === '@transformPrecision') return settings.transformPrecision <= rule.maxTransformPrecision;
        return settings.plugins.includes(id);
    });
}
function applyOption(rule, option, settings) {
    assert.ok(active(rule, settings), rule.id);
    const out = {...settings, plugins: settings.plugins.filter(p=>!(option.disablePlugins||[]).includes(p))};
    if(option.minimumFloatPrecision !== undefined) out.floatPrecision=Math.max(out.floatPrecision,option.minimumFloatPrecision);
    if(option.minimumTransformPrecision !== undefined) out.transformPrecision=Math.max(out.transformPrecision,option.minimumTransformPrecision);
    if(option.disableMultipass) out.multipass=false;
    assert.ok(!active(rule, out), rule.id+'/'+option.id+' must deactivate rule');
    return out;
}
let optionCount = 0, recommendedCount = 0;
for(const r of interactions) {
    assert.ok(Array.isArray(r.resolutions) && r.resolutions.length, r.id);
    assert.equal(new Set(r.resolutions.map(o=>o.id)).size,r.resolutions.length,r.id);
    assert.ok(r.resolutions.filter(o=>o.recommended===true).length<=1,r.id);
    if(r.kind==='dependency') assert.ok(!r.resolutions.some(o=>o.recommended),r.id);
    const settings = {plugins:ids, floatPrecision:r.maxFloatPrecision??3,
        transformPrecision:r.maxTransformPrecision??5,multipass:true,pretty:true};
    for(const o of r.resolutions) {
        optionCount++;
        recommendedCount+=o.recommended===true?1:0;
        assert.ok(o.id && o.title && o.detail.length>20,r.id);
        assert.ok((o.disablePlugins||[]).every(id=>ids.includes(id)&&r.participants.includes(id)),r.id);
        for(const [field,key] of [['minimumFloatPrecision','@floatPrecision'],['minimumTransformPrecision','@transformPrecision']]) {
            if(o[field]!==undefined) assert.ok(r.participants.includes(key)&&Number.isInteger(o[field])&&o[field]>=0&&o[field]<=8,r.id);
        }
        if(o.disableMultipass) assert.ok(r.participants.includes('@multipass'),r.id);
        const result=applyOption(r,o,settings);
        assert.ok(ids.filter(id=>!r.participants.includes(id)).every(id=>result.plugins.includes(id)),r.id);
        assert.ok(result.pretty && result.floatPrecision>=settings.floatPrecision && result.transformPrecision>=settings.transformPrecision,r.id);
    }
}
assert.equal(optionCount,45);
assert.equal(recommendedCount,10);
const tested = new Set();
const standardAttrs = 'width="24" height="24" viewBox="0 0 24 24"';
const svg = (inner, attrs=standardAttrs) => '<svg xmlns="http://www.w3.org/2000/svg" '+attrs+'>'+inner+'</svg>';
// These exact outputs are the offline runtime regression corpus. It is
// generated ONLY with an explicit flag after all semantic assertions pass.
const probes = [];
function run(input, selected, overrides={}, ruleID, resolutionID) {
    const config={plugins: ids.filter(id=>selected.includes(id)),
        floatPrecision:3, transformPrecision:5, multipass:false, pretty:false, ...overrides};
    const output=JSON.parse(sandbox.svgoshnik(input, JSON.stringify(config), Buffer.from(input).toString('base64'))).data;
    if(ruleID) {
        const probe={ruleID,...(resolutionID?{resolutionID}:{}),input,...config,expected:output};
        if(!probes.some(p=>JSON.stringify(p)===JSON.stringify(probe))) probes.push(probe);
    }
    return output;
}
function check(id, input, test, overrides={}) {
    const rule = interactions.find(r=>r.id===id);
    assert.ok(rule, id);
    const selected = rule.participants.filter(x=>ids.includes(x));
    const settings = {multipass:rule.participants.includes('@multipass'), ...overrides};
    test(run(input, selected, settings,id), (...p)=>run(input, p, settings,id),
        (changes)=>run(input, selected, {...settings, ...changes},id));
    for(const option of rule.resolutions) {
        const current={plugins:selected,floatPrecision:3,transformPrecision:5,multipass:false,pretty:false,...settings};
        const updated=applyOption(rule,option,current);
        const {plugins: chosen, ...params}=updated;
        assert.ok(run(input, chosen, params,id,option.id).startsWith('<svg'),rule.id+'/'+option.id);
    }
    tested.add(id);
}
check('viewbox-dimensions', svg('<path d="M0 0h24v24z"/>'), (both, one)=>{
    assert.ok(!one('removeViewBox').includes('viewBox='));
    assert.ok(both.includes('viewBox="0 0 24 24"') && !both.includes('width='));
    assert.equal(both, one('removeDimensions'));
});
check('inline-remove-css', svg('<style>.a{fill:red}</style><path class="a" d="M1 1h2v2z"/><path class="a" d="M4 4h2v2z"/>'), (both, one)=>{
    assert.ok(one('inlineStyles').includes('<style>'));
    assert.ok(!both.includes('fill:red') && !both.includes('<style>'));
});
check('attrs-remove-css', svg('<style>.a:hover{fill:red}</style><path class="a" style="stroke:blue" d="M1 1h2v2z"/>'), (both, one)=>{
    assert.ok(one('convertStyleToAttrs').includes(':hover'));
    assert.ok(both.includes('stroke="blue"') && !both.includes(':hover'));
});
check('merge-remove-css', svg('<style>.a{fill:red}</style><style>.b{fill:blue}</style><path class="a" d="M1 1h2v2z"/>'), (both, one)=>{
    assert.equal((one('mergeStyles').match(/<style>/g)||[]).length,1);
    assert.ok(!both.includes('<style>'));
});
check('minify-remove-css', svg('<style>.a { fill: red; }</style><path class="a" style="stroke: blue; stroke-width: 1;" d="M0 0h2v2z"/>'), (both, one)=>{
    assert.ok(one('minifyStyles').includes('<style>'));
    assert.ok(!both.includes('<style>') && both.includes('style="stroke:#00f;stroke-width:1"'));
});
check('defs-ids', svg('<defs><path id="external" d="M0 0h2v2z"/></defs><path d="M2 2h2v2z"/>'), (both, one)=>{
    assert.ok(one('cleanupIds').includes('<defs>'));
    assert.ok(one('removeUselessDefs').includes('id="external"'));
    assert.ok(!both.includes('<defs>'));
});
for (const element of ['<rect width=".004" height="3"/>','<path opacity=".004" d="M1 1h2v2z"/>']) {
    check('round-hidden', svg(element), (both, one, changed)=>{
        assert.ok(one('cleanupNumericValues').includes('<rect') || one('cleanupNumericValues').includes('<path'));
        assert.ok(one('removeHiddenElems').includes('.004'));
        assert.ok(!both.includes('<rect') && !both.includes('<path'));
        assert.ok(changed({floatPrecision:5}).includes('.004'));
    }, {floatPrecision:2});
}
check('round-stroke', svg('<path stroke="red" stroke-width=".004" fill="none" d="M0 0h24"/>'), (both, one, changed)=>{
    assert.ok(one('cleanupNumericValues').includes('stroke-width="0"'));
    assert.ok(one('removeUselessStrokeAndFill').includes('stroke="red"'));
    assert.ok(!both.includes('stroke='));
    assert.ok(changed({floatPrecision:5}).includes('stroke-width=".004"'));
}, {floatPrecision:2});
check('list-zero', svg('<rect width=".4" height=".4"/>','viewBox="0 0 .4 .4"'), (both, one, changed)=>{
    assert.ok(one('cleanupNumericValues').includes('viewBox="0 0 0.4 0.4"'));
    assert.ok(both.includes('viewBox="0 0 0 0"'));
    assert.ok(!changed({floatPrecision:3}).includes('viewBox="0 0 0 0"'));
}, {floatPrecision:0});
check('ids-scripts', svg('<path id="external" d="M0 0h2v2z"/><script>console.log(1)</script>'), (both, one, changed)=>{
    assert.ok(one('cleanupIds').includes('id="external"'));
    assert.ok(one('removeScripts').includes('id="external"'));
    assert.ok(!both.includes('id="external"'));
    assert.ok(changed({multipass:false}).includes('id="external"'));
});
check('ids-css', svg('<style>.a:hover{fill:red}</style><path id="external" class="a" d="M0 0h2v2z"/>'), (both, one, changed)=>{
    assert.ok(one('cleanupIds').includes('id="external"'));
    assert.ok(!both.includes('id="external"'));
    assert.ok(changed({multipass:false}).includes('id="external"'));
});
check('raster-xlink', svg('<image href="data:image/png;base64,abc"/><image xlink:href="data:image/png;base64,abc"/>','xmlns:xlink="http://www.w3.org/1999/xlink" width="24" height="24"'), (both, one)=>{
    assert.equal((one('removeXlink').match(/<image/g)||[]).length,2);
    assert.equal((both.match(/<image/g)||[]).length,1);
    assert.ok(both.includes('href="data:image/png;base64,abc"'));
});
check('shape-offcanvas', svg('<rect x="30" y="30" width="3" height="3"/>'), (both, one)=>{
    assert.ok(one('removeOffCanvasPaths').includes('<rect'));
    assert.ok(one('convertShapeToPath').includes('<path'));
    assert.ok(!both.includes('<rect') && !both.includes('<path'));
});
const grouped = svg('<g transform="translate(2 2)"><path fill="red" d="M0 0h2v2z"/><path fill="red" d="M3 3h2v2z"/></g>');
check('group-directions', grouped, (both)=>{
    assert.ok(both.includes('<g fill="red">'));
    assert.equal((both.match(/transform="translate\(2 2\)"/g)||[]).length,2);
});
check('shape-path', svg('<rect width="3" height="2"/>'), (both, one)=>{
    assert.ok(one('convertPathData').includes('<rect'));
    assert.ok(one('convertShapeToPath').includes('<path'));
    assert.ok(both.includes('<path') && both !== one('convertShapeToPath'));
});
check('group-transform-path', grouped, (both)=>{
    assert.ok(!both.includes('transform=') && both.includes('d="M2 2h2v2z"'));
});
const repeated = svg('<path d="M1 1h2v2z"/><path d="M1 1h2v2z" transform="translate(6 6)"/>');
check('reuse-xlink', repeated, (both, one)=>{
    assert.ok(one('reusePaths').includes('xlink:href="#reuse-0"'));
    assert.ok(both.includes('href="#reuse-0"') && !both.includes('xlink:href'));
});
check('reuse-ids', repeated, (both, one, changed)=>{
    assert.ok(one('reusePaths').includes('id="reuse-0"'));
    assert.ok(both.includes('id="a"') && both.includes('xlink:href="#a"'));
    assert.ok(changed({multipass:false}).includes('id="reuse-0"'));
});
check('transform-mixed', svg('<path transform="scale(.004)" d="M0 0h24v24z"/><g transform="scale(.004)"><path d="M0 0h24v24z"/></g>'), (both, one, changed)=>{
    assert.ok(both.includes('h.096v.096') && both.includes('scale(0)'));
    assert.ok(one('convertPathData').includes('scale(.004)'));
    assert.ok(!changed({transformPrecision:5}).includes('scale(0)'));
}, {floatPrecision:3, transformPrecision:2});
// Verify actual output of the most important recommended actions, not just
// the fact that their rule gets deactivated.
function resolve(id, choice, input, overrides={}) {
    const rule=interactions.find(r=>r.id===id);
    const option=rule.resolutions.find(o=>o.id===choice);
    const current={plugins:rule.participants.filter(x=>ids.includes(x)),floatPrecision:3,
        transformPrecision:5,multipass:rule.participants.includes('@multipass'),pretty:false,...overrides};
    const {plugins:selected,...next}=applyOption(rule,option,current);
    return run(input,selected,next,id,choice);
}
const box=svg('<path d="M0 0h24v24z"/>');
const preserved=resolve('viewbox-dimensions','preserve',box);
assert.ok(preserved.includes('viewBox="0 0 24 24"') && preserved.includes('width="24"') && preserved.includes('height="24"'));
const responsive=resolve('viewbox-dimensions','responsive',box);
assert.ok(responsive.includes('viewBox=') && !responsive.includes('width='));
const fixed=resolve('viewbox-dimensions','fixed',box);
assert.ok(fixed.includes('width="24"') && !fixed.includes('viewBox='));
assert.ok(resolve('round-hidden','precision',svg('<rect width=".004" height="3"/>'),{floatPrecision:2}).includes('width=".004"'));
assert.ok(resolve('round-stroke','precision',svg('<path stroke="red" stroke-width=".004" fill="none" d="M0 0h24"/>'),{floatPrecision:2}).includes('stroke-width=".004"'));
assert.ok(!resolve('list-zero','precision',svg('<rect width=".4" height=".4"/>','viewBox="0 0 .4 .4"'),{floatPrecision:0}).includes('viewBox="0 0 0 0"'));
assert.ok(!resolve('transform-mixed','precision',svg('<path transform="scale(.004)" d="M0 0h24v24z"/><g transform="scale(.004)"><path d="M0 0h24v24z"/></g>'),{transformPrecision:2}).includes('scale(0)'));
assert.equal(tested.size, interactions.length, 'Every documented rule has an engine fixture');
console.log('PASS: '+tested.size+' documented SVGO '+interactionVersion+' interactions verified with actual SVG output.');

console.log("PASS: "+optionCount+" resolution choices ("+recommendedCount+" recommended); exact participant scope and real engine execution.");

const catalogPath=path.join(resources,'plugins.json');
const catalog=JSON.parse(fs.readFileSync(catalogPath,'utf8'));
if(process.argv.includes('--write-probes')) {
    catalog.compatibilityProbes=probes;
    fs.writeFileSync(catalogPath,JSON.stringify(catalog,null,2)+'\n');
    console.log("Wrote "+probes.length+" reviewed regression probes.");
} else {
    assert.deepEqual(catalog.compatibilityProbes,probes,"Probe data differs; review the change before explicitly regenerating");
    console.log("PASS: "+probes.length+" exact runtime probes match the reviewed SVGO "+interactionVersion+" corpus.");
}
