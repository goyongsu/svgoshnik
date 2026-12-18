// Run from any directory after: npm ci --prefix Engine/vendor
// Uses the official npm browser distribution; no optimizer changes.
import fs from 'node:fs';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
const here = path.dirname(fileURLToPath(import.meta.url));
const root = path.join(here, '..');
const vendor = path.join(here, 'vendor/node_modules');
const resources = path.join(root, 'SVGoshnik/Resources');
const bundle = fs.readFileSync(path.join(vendor, 'svgo/dist/svgo.browser.js'), 'utf8');
if (!bundle.includes('export{VERSION')) throw new Error('Unexpected SVGO browser export format');
fs.writeFileSync(path.join(resources, 'svgo.js'), '(function(){\n'+bundle.slice(0,bundle.lastIndexOf('export{'))+'globalThis.svgo={VERSION,builtinPlugins,optimize};\n\n})();\n');
fs.copyFileSync(path.join(vendor,'pako/dist/pako_deflate.min.js'),path.join(resources,'pako.js'));
console.log('Engine resources updated. Review release notes and run engine/interactions tests. Regenerate compatibility probes only after reviewing changed behavior.');
