import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import vm from 'node:vm';

const html = readFileSync(new URL('../module/webroot/index.html', import.meta.url), 'utf8');
const source = html.match(/<script>([\s\S]*?)<\/script>/)[1];
new vm.Script(source);
const context = vm.createContext({});
vm.runInContext(source.slice(source.indexOf('var COL_OFF'), source.indexOf('function pct')), context);
const original = new Uint8Array(readFileSync(new URL('../module/base_land.bin', import.meta.url)));
const unit = { r: 1, g: 1, b: 1 };
const z = { lo: unit, mid: unit, hi: unit };
assert.deepEqual(Buffer.from(context.buildTable(original, z)), Buffer.from(original));
assert.equal(context.buildTable(original, { ...z, mid: { ...unit, b: 1.33 } }).length, 39536);
console.log('WebUI syntax and LUT generation passed');
