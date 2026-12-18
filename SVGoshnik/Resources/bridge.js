/* Engine configuration follows SVGOMG (MIT; see Licenses/SVGOMG.txt).
   SVGoshnik bridge, no DOM or Node APIs required. */
globalThis.console = globalThis.console || {warn:()=>{},log:()=>{},error:()=>{}};
globalThis.svgoshnik = function(input, settingsJSON, originalBase64) {
  const settings = JSON.parse(settingsJSON);
  const bytes = s => {
    const alphabet='ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
    let value=0, bits=0, result=[];
    for(const c of s){if(c==='=')break;const n=alphabet.indexOf(c);if(n<0)continue;value=(value<<6)|n;bits+=6;if(bits>=8){bits-=8;result.push((value>>bits)&255);}}
    return new Uint8Array(result);
  };
  const makeDimensionsPlugin = (dimensions) => ({
    name:'svgoshnik-extract-dimensions',
    fn:()=>({element:{enter(node,parent){
      if(parent.type!=='root') return;
      if(node.name!=='svg' && !node.name.endsWith(':svg')) throw new Error('Root element is not SVG');
      dimensions.found=true;
      const a=node.attributes;
      const vb=(a.viewBox||'').trim().split(/[\s,]+/).map(Number);
      dimensions.width = parseFloat(a.width) || vb[2] || 0;
      dimensions.height = parseFloat(a.height) || vb[3] || 0;
    }}})
  });
  const resultDims={};
  const sourceDims={};
  const plugins=settings.plugins.map(name=>({name,params:{
    floatPrecision:name==='cleanupNumericValues' && settings.floatPrecision===0 ? 1 : settings.floatPrecision,
    transformPrecision:settings.transformPrecision
  }}));
  // Validate source independently: distinguish malformed input from a plugin failure.
  svgo.optimize(input,{plugins:[makeDimensionsPlugin(sourceDims)]});
  if(!sourceDims.found) throw new Error('No SVG root element');
  let output=svgo.optimize(input,{
    multipass: settings.multipass,
    plugins:[...plugins, makeDimensionsPlugin(resultDims)],
    js2svg:{indent:2,pretty:settings.pretty}
  }).data;
  if(!resultDims.found) throw new Error('Optimization removed the SVG root');
  // Swift writes UTF-8. Keep declaration consistent if it was retained.
  output=output.replace(/^(\s*<\?xml\s+[^?]*?encoding\s*=\s*)(["'])[^"']+\2/i,'$1"UTF-8"');
  return JSON.stringify({
    data:output,
    originalGzip:pako.gzip(bytes(originalBase64)).length,
    optimizedGzip:pako.gzip(output).length,
    width:resultDims.width||sourceDims.width||0,
    height:resultDims.height||sourceDims.height||0
  });
};
