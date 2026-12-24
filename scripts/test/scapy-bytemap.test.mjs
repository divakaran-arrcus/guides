// The m3 byte-map must show the bytes and numbers the lab printed.
// Checks the page's <script type="application/json" id="bytemap-data"> against three captures:
//   m3.layer-offsets  "Ether 0 14" lines       -> layers' name/offset/length, in order
//   m3.hexdump        hexdump(p) rows          -> hex (every byte, in order)
//   m3.show-vs-show2  the show2() listing      -> each listed field's value, under its own layer
// and checks each field's bytes in `hex` decode to that value (whole bytes, or one nibble of a byte).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..', '..');
const CAP = join(ROOT, 'labs', 'scapy', 'captures');
const cap = (id) => readFileSync(join(CAP, `${id}.txt`), 'utf8');

function pageData() {
  const html = readFileSync(join(ROOT, 'scapy-guide.html'), 'utf8');
  const m = html.match(/<script type="application\/json" id="bytemap-data">([\s\S]*?)<\/script>/);
  assert.ok(m, 'scapy-guide.html has no #bytemap-data');
  return JSON.parse(m[1]);
}

function capturedLayers() {
  return [...cap('m3.layer-offsets').matchAll(/^(\w+) (\d+) (\d+)$/gm)]
    .map((m) => ({ name: m[1], offset: Number(m[2]), length: Number(m[3]) }));
}

function capturedHex() {
  return [...cap('m3.hexdump').matchAll(/^[0-9A-Fa-f]{4}  ((?:[0-9A-Fa-f]{2} ?)+)/gm)]
    .map((m) => m[1].trim().split(/\s+/).join('')).join('').toLowerCase();
}

// show2() output only: "name = value" lines grouped under their ###[ Layer ]### header.
function show2Fields() {
  const text = cap('m3.show-vs-show2');
  const start = text.indexOf('>>> p.show2()');
  assert.ok(start >= 0, 'm3.show-vs-show2 has no p.show2() call');
  const body = text.slice(start).split('\n>>> ')[0];
  const byLayer = {};
  let layer = null;
  for (const line of body.split('\n')) {
    const h = line.match(/^###\[ (\w+) \]###$/);
    if (h) { layer = { Ethernet: 'Ether' }[h[1]] || h[1]; byLayer[layer] = {}; continue; }
    const f = line.match(/^\s+(\w+)\s+= (.*)$/);
    if (f && layer) byLayer[layer][f[1]] = f[2].trim();
  }
  return byLayer;
}

test('byte-map layers equal the captured layer offsets', () => {
  const d = pageData();
  assert.deepEqual(d.layers.map(({ name, offset, length }) => ({ name, offset, length })), capturedLayers());
});

test('byte-map hex equals the captured hexdump', () => {
  const d = pageData();
  assert.equal(d.hex, capturedHex());
  const last = d.layers[d.layers.length - 1];
  assert.equal(d.hex.length / 2, last.offset + last.length, 'layers cover every byte');
});

test('every byte-map field is a show2() value of its layer, and its bytes decode to it', () => {
  const d = pageData();
  const shown = show2Fields();
  let n = 0;
  for (const layer of d.layers) {
    for (const f of layer.fields) {
      n++;
      assert.equal(shown[layer.name]?.[f.name], f.value, `${layer.name}.${f.name}`);
      assert.ok(f.at >= layer.offset && f.at + f.size <= layer.offset + layer.length, `${layer.name}.${f.name} lies inside its layer`);
      const bytes = parseInt(d.hex.slice(f.at * 2, (f.at + f.size) * 2), 16);
      const got = f.nibble === 'high' ? bytes >> 4 : f.nibble === 'low' ? bytes & 0xf : bytes;
      assert.equal(got, Number(f.value), `${layer.name}.${f.name} bytes at ${f.at}`);
    }
  }
  assert.ok(n >= 4, 'the widget lists the computed fields');
});
