const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const zlib = require('node:zlib');
const resources = path.join(__dirname,'../SVGoshnik/Resources');
const sandbox = vm.createContext({});
for(const file of ['svgo.js','pako.js','bridge.js']) vm.runInContext(fs.readFileSync(path.join(resources,file),'utf8'),sandbox,{filename:file});
const config=JSON.parse(fs.readFileSync(path.join(resources,'plugins.json'),'utf8')).plugins;
// Every plugin has offline help. The original warning cases must remain documented.
assert.equal(config.length,47);
assert.equal(new Set(config.map(p=>p.id)).size,47);
for (const p of config) {
  assert.equal(typeof p.enabledByDefault,'boolean',p.id);
  for(const field of ['description','recommendation']) {
    assert.equal(typeof p[field],'string',p.id+' '+field);
    assert.ok(p[field].trim().length>20,p.id+' '+field);
  }
  if ('warning' in p) assert.ok(typeof p.warning==='string' && p.warning.trim().length>20,p.id);
}
for (const id of ['removeXMLNS','cleanupIds','removeRasterImages','removeViewBox','removeTitle','removeDesc','removeDimensions','removeStyleElement','removeScripts','removeOffCanvasPaths','removeXlink']) {
  assert.ok(config.find(p=>p.id===id).warning,id);
}
const iconDir=path.join(__dirname,'../SVGoshnik/Assets.xcassets/AppIcon.appiconset');
const iconSet=JSON.parse(fs.readFileSync(path.join(iconDir,'Contents.json'),'utf8')).images;
assert.equal(iconSet.length,10);
for(const icon of iconSet) {
  const size=Number(icon.size.split('x')[0])*Number(icon.scale[0]);
  const png=fs.readFileSync(path.join(iconDir,icon.filename));
  assert.equal(png.subarray(0,8).toString('hex'),'89504e470d0a1a0a',icon.filename);
  assert.equal(png.readUInt32BE(16),size,icon.filename+' width');
  assert.equal(png.readUInt32BE(20),size,icon.filename+' height');
}
const defaults={plugins:config.filter(p=>p.enabledByDefault).map(p=>p.id),floatPrecision:3,transformPrecision:5,multipass:false,pretty:false};
const run=(input,overrides={})=>JSON.parse(sandbox.svgoshnik(input,JSON.stringify({...defaults,...overrides}),Buffer.from(input).toString('base64')));
assert.equal(sandbox.svgo.VERSION,'4.1.0');
assert.ok(config.every(p=>sandbox.svgo.builtinPlugins.some(q=>q.name===p.id)));
const sample='<svg xmlns="http://www.w3.org/2000/svg" width="100" height="100" viewBox="0 0 100 100"> <!-- test --> <g><rect x="1.123456" y="2" width="10" height="20" fill="#ff0000"/></g> </svg>';
const result=run(sample);
assert.ok(result.data.length<sample.length);
assert.equal(result.width,100);
assert.equal(result.height,100);
assert.ok(!result.data.includes('<!--'));
assert.equal(result.originalGzip,sandbox.pako.gzip(sample).length);
assert.equal(zlib.gunzipSync(Buffer.from(sandbox.pako.gzip(sample))).toString(),sample);
assert.equal(result.optimizedGzip,sandbox.pako.gzip(result.data).length);
assert.ok(run(sample,{plugins:[]}).data.includes('<!--'));
assert.ok(run(sample,{pretty:true}).data.includes('\n'));
assert.ok(run(sample,{plugins:['removeDimensions']}).data.includes('viewBox'));
assert.ok(!run(sample,{plugins:['removeDimensions']}).data.includes('width="100"'));
// Verify several specific behaviors explained in the new help.
const detailed='<svg xmlns="http://www.w3.org/2000/svg" width="100" height="100" viewBox="0 0 100 100"><desc></desc><desc>Accessible explanation</desc><title>Title</title><path d="M1.23456789 2.12345678L3.43210987 4.23456789" transform="scale(.70710678)"/><rect x="1.23456789" y="2.12345678" width="3.43210987" height="4.23456789"/></svg>';
const desc=run(detailed,{plugins:['removeDesc']}).data;
assert.ok(desc.includes('<desc>Accessible explanation</desc>'));
assert.equal((desc.match(/<desc/g)||[]).length,1);
assert.ok(!run(detailed,{plugins:['removeTitle']}).data.includes('<title>'));
assert.ok(!run(detailed,{plugins:['removeViewBox']}).data.includes('viewBox='));
assert.ok(run(detailed,{plugins:['cleanupNumericValues'],floatPrecision:0}).data.includes('x="1.2"'));
assert.ok(run(detailed,{plugins:['cleanupNumericValues'],floatPrecision:3}).data.includes('x="1.235"'));
assert.ok(run(detailed,{plugins:['cleanupNumericValues'],floatPrecision:8}).data.includes('x="1.23456789"'));
assert.ok(!run(detailed,{plugins:['convertTransform'],transformPrecision:0}).data.includes('transform='));
assert.ok(run(detailed,{plugins:['convertTransform'],transformPrecision:8}).data.includes('scale(.70710678)'));
assert.throws(()=>run('<html/>'));
assert.throws(()=>run('<svg>'));
assert.throws(()=>run(''));
assert.ok(!run('<svg xmlns="http://www.w3.org/2000/svg"><script>alert(1)</script><rect onclick="alert(1)" width="10" height="10"/></svg>',{plugins:['removeScripts']}).data.includes('alert'));
for(const feature of config) run(sample,{plugins:[feature.id]});
for(const f of fs.readdirSync(path.join(__dirname,'../Samples')).filter(f=>f.endsWith('.svg'))){
  const source=fs.readFileSync(path.join(__dirname,'../Samples',f),'utf8');
  assert.ok(run(source,{multipass:true}).data.startsWith('<svg'));
}
console.log('PASS: SVGO '+sandbox.svgo.VERSION+'; '+config.length+' individual plugin checks; help metadata, 10 AppIcon sizes, default settings, precision, gzip, malformed input, script removal, multipass.');

// The v4.1.0 parser rejects invalid XML numeric character references.
assert.throws(()=> run('<svg xmlns="http://www.w3.org/2000/svg"><text>&#x1F;</text></svg>',{plugins:[]}), /Invalid character entity/);
assert.ok(run('<svg xmlns="http://www.w3.org/2000/svg"><text>&#x20;</text></svg>',{plugins:[]}).data.includes('<svg'));
const html=run('<svg xmlns="http://www.w3.org/2000/svg"><foreignObject width="20" height="20"><div xmlns="http://www.w3.org/1999/xhtml" onclick="noop()">hello</div></foreignObject></svg>',{plugins:['removeScripts']}).data;
assert.ok(html.includes('hello') && !html.includes('onclick'));
assert.ok(run('<svg xmlns="http://www.w3.org/2000/svg"><path fill="var(--BrandColor)" d="M1 1h2v2z"/></svg>',{plugins:['convertColors']}).data.includes('--BrandColor'));
console.log("PASS: tighter XML validation, foreignObject event removal and CSS variable case preservation.");
