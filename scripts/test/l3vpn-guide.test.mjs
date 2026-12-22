// Checks l3vpn-guide.html against its own structure and against the lab captures in labs/l3vpn/.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync, existsSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..', '..');
const html = readFileSync(join(ROOT, 'l3vpn-guide.html'), 'utf8');
const capture = (id) => readFileSync(join(ROOT, 'labs/l3vpn/captures', `${id}.txt`), 'utf8').split('\n').filter((l) => !/^# (src|cmd) /.test(l));
const json = (id) => JSON.parse(html.match(new RegExp(`<script type="application/json" id="${id}">([\\s\\S]*?)</script>`))[1]);
const sections = [...html.matchAll(/<section id="([\w-]+)"/g)].map((m) => m[1]);
const RUNGS = sections.filter((s) => /^r\d+-/.test(s));

// Labels (outermost first) of the packet seen at each interface in a hops.sh capture.
function hops(id) {
  const lines = capture(id), out = {};
  lines.forEach((l, i) => {
    if (l.startsWith('--- ')) out[l.slice(4)] = [...lines[i + 1].matchAll(/\(label (\d+), tc \d+,(?: \[S\],)? ttl (\d+)\)/g)].map((m) => [Number(m[1]), Number(m[2])]);
  });
  return out;
}
const pairs = (stack) => stack.map((l) => [l.label, l.ttl]);

test('sections are unique, and the sidebar lists each one, in order', () => {
  assert.equal(new Set(sections).size, sections.length);
  assert.deepEqual([...html.matchAll(/class="nav-item[^"]*" onclick="go\('([\w-]+)'\)"/g)].map((m) => m[1]), sections);
  assert.equal(RUNGS.length, 21);
});

test('every internal link has a target', () => {
  const page = html.slice(0, html.lastIndexOf('<script>'));   // the page script mentions go('id') in a comment
  for (const [, id] of page.matchAll(/onclick="go\('([\w-]+)'\)"/g)) assert.ok(sections.includes(id), id);
});

test('every link to another guide has a target there', () => {
  for (const [, file, hash] of html.matchAll(/href="([\w-]+\.html)(?:#([\w-]+))?"/g)) {
    assert.ok(existsSync(join(ROOT, file)), file);
    if (hash) assert.match(readFileSync(join(ROOT, file), 'utf8'), new RegExp(`id="${hash}"`), `${file}#${hash}`);
  }
});

test('every link from another guide has a target here', () => {
  let n = 0;
  for (const file of readdirSync(ROOT).filter((f) => /\.(html|md)$/.test(f) && f !== 'l3vpn-guide.html')) {
    for (const [, id] of readFileSync(join(ROOT, file), 'utf8').matchAll(/l3vpn-guide\.html#([\w-]+)/g)) { assert.ok(sections.includes(id), `${file}: #${id}`); n++; }
  }
  assert.ok(n > 0);
});

test('every highlight matches something in its block', () => {
  for (const [, hl, body] of html.matchAll(/<pre class="term" data-hl="([^"]*)"><code>([\s\S]*?)<\/code>/g)) {
    const un = (s) => s.replace(/&#39;|&#x27;/g, "'").replace(/&quot;/g, '"').replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&amp;/g, '&');
    const text = un(body.replace(/<!--[\s\S]*?-->/g, ''));
    for (const alt of un(hl).split(/\|(?![^(]*\))/)) assert.match(text, new RegExp(alt), `/${alt}/ in: ${text.slice(0, 80)}`);
  }
});

test('the label-stack stepper shows the b5.hops capture', () => {
  const seen = hops('b5.hops');
  const data = json('stack-data').hops;
  assert.deepEqual(data.map((h) => h.at), Object.keys(seen));
  for (const h of data) assert.deepEqual(pairs(h.stack), seen[h.at], h.at);
});

test('the inter-AS stepper shows the b14, b15 and b16 captures', () => {
  const d = json('interas-data');
  for (const [opt, id] of [['A', 'b14.path'], ['B', 'b15.path'], ['C', 'b16.path']]) {
    d.at.forEach((at, i) => assert.deepEqual(pairs(d.options[opt][i].stack), hops(id)[at], `${opt} ${at}`));
  }
});

test('the route-target simulator gives the right tables for its presets', () => {
  const fn = html.match(/\/\*RT-FN\*\/([\s\S]*?)\/\*\/RT-FN\*\//)[1];
  const importedRoutes = new Function(`${fn}; return importedRoutes;`)();
  const d = json('rt-data');
  const via = (preset) => Object.fromEntries(Object.entries(importedRoutes(d.presets[preset], d.prefixes)).map(([v, r]) => [v, r.map((x) => `${x.prefix} ${x.via}`)]));
  assert.deepEqual(via('Full mesh').site1, ['10.2.2.0/24 site2', '10.3.3.0/24 site3']);
  assert.deepEqual(via('Hub and spoke'), {
    site1: ['10.3.3.0/24 site3', '10.2.2.0/24 site3'], site2: ['10.3.3.0/24 site3', '10.1.1.0/24 site3'], site3: ['10.1.1.0/24 site1', '10.2.2.0/24 site2'] });
  assert.deepEqual(via('Shared services'), { site1: ['10.3.3.0/24 site3'], site2: ['10.3.3.0/24 site3'], site3: ['10.1.1.0/24 site1', '10.2.2.0/24 site2'] });
});

test('triage trees: no dead ends or orphans, and every rung but the boss has a leaf', () => {
  const trees = { route: json('tree-route'), fwd: json('tree-fwd') };
  const all = new Map(Object.values(trees).flatMap((t) => t.nodes.map((n) => [n.id, n])));
  for (const [name, t] of Object.entries(trees)) {
    const reached = new Set();
    const walk = (id, path) => {
      assert.ok(!path.includes(id), `cycle at ${id}`);
      const n = all.get(id);
      assert.ok(n, `${name}: no node ${id}`);
      reached.add(id);
      for (const a of n.answers ?? []) {
        for (const s of a.see ?? []) assert.ok(sections.includes(s), s);
        if (a.next) walk(a.next, [...path, id]); else assert.ok(a.end, `${id}: ${a.a}`);
      }
      if (n.jump) assert.ok(all.has(n.jump), n.jump);
      if (n.rung) assert.ok(sections.includes(n.rung) && sections.includes(n.see), id);
    };
    walk(t.start, []);
    assert.deepEqual(t.nodes.map((n) => n.id).filter((id) => !reached.has(id)), [], 'unreachable nodes');
  }
  const leaves = [...all.values()].filter((n) => n.rung);
  assert.deepEqual(leaves.map((n) => n.rung).sort(), RUNGS.filter((r) => r !== 'r21-boss').sort());
  for (const n of leaves) {
    const s = html.slice(html.indexOf(`<section id="${n.rung}"`), html.indexOf('</section>', html.indexOf(`<section id="${n.rung}"`)));
    assert.ok(s.includes(`<code>${n.id}</code>`), `${n.rung} does not name its leaf ${n.id}`);
  }
});

test('every rung has the same steps, and shows its broken and fixed captures', () => {
  for (const r of RUNGS) {
    const at = html.indexOf(`<section id="${r}"`), s = html.slice(at, html.indexOf('</section>', at));
    assert.deepEqual([...s.matchAll(/<h2>([^<]+)<\/h2>/g)].map((m) => m[1]), ['Symptom', 'Run', 'Read', 'Reason', 'Fix', 'Re-check', 'On the wire'], r);
    assert.ok(s.includes(`<!--CAP:${r}.broken`) && s.includes(`<!--CAP:${r}.fixed`) && s.includes(`<!--SRC:faults/${r}.sh`), r);
  }
});

test('every diagram and every lab block is filled in', () => {
  const dia = [...html.matchAll(/<!--DIAGRAM:([\w-]+)-->([\s\S]*?)<!--\/DIAGRAM/g)];
  assert.equal(dia.length, 10);
  for (const [, id, svg] of dia) assert.match(svg, /<svg[\s\S]+<\/svg>/, id);
  for (const [, id, body] of html.matchAll(/<!--(?:CAP|SRC):([\w./-]+)[^>]*-->([\s\S]*?)<!--\//g)) assert.ok(body.trim().length > 20, id);
});

test('no leftover markup in the text', () => {
  const text = html.slice(html.indexOf('<main'), html.lastIndexOf('<script>')).replace(/<(pre|script|svg)[\s\S]*?<\/\1>/g, '').replace(/<code>[\s\S]*?<\/code>/g, '').replace(/<[^>]+>/g, '');
  assert.doesNotMatch(text, /\*\*|`|\]\(|@cap|@src/);
});

test('no G-SID content', () => assert.doesNotMatch(html, /G-SID|REPLACE-C-SID/i));
