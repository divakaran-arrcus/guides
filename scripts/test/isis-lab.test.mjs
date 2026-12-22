// Static consistency of labs/isis/topo.tsv and configs/*.conf (no containers needed).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const LAB = join(dirname(fileURLToPath(import.meta.url)), '..', '..', 'labs', 'isis');
const rows = readFileSync(join(LAB, 'topo.tsv'), 'utf8')
  .split('\n').filter((l) => l && !l.startsWith('#')).map((l) => l.split('\t'));
const routers = rows.filter((r) => r[0] === 'router').map(([, name, level, area]) => ({ name, level, area }));
const conf = (r) => readFileSync(join(LAB, 'configs', `${r}.conf`), 'utf8');

// Interface blocks of a frr.conf: { name -> body }.
function interfaces(text) {
  const out = {};
  for (const m of text.matchAll(/^interface (\S+)\n((?: .*\n)*)exit$/gm)) out[m[1]] = m[2];
  return out;
}

test('topo routers have unique system IDs and loopbacks', () => {
  assert.equal(routers.length, 7);
  const sysids = new Set(), loops = new Set();
  for (const { name, area } of routers) {
    const c = conf(name);
    const net = c.match(/^ net (\S+)$/m)[1];
    assert.ok(net.startsWith(`${area}.`), `${name}: NET ${net} not in area ${area}`);
    sysids.add(net.split('.').slice(2, 5).join('.'));
    loops.add(c.match(/^interface lo\n ip address (\S+)$/m)[1]);
    assert.match(c, new RegExp(`^ ipv6 address 2001:db8::${name.slice(1)}/128$`, 'm'));
  }
  assert.equal(sysids.size, routers.length);
  assert.equal(loops.size, routers.length);
});

test('every link endpoint interface appears in that router\'s config with "ip router isis"', () => {
  const endpoints = [];
  for (const r of rows) {
    if (r[0] === 'link') endpoints.push(r[2], r[3]);
    if (r[0] === 'lan') endpoints.push(...r.slice(2));
  }
  assert.equal(endpoints.length, 3 + 12);
  for (const ep of endpoints) {
    const [router, ifname] = ep.split(':');
    assert.match(ifname, new RegExp(`^${router}-e\\d+$`));
    const body = interfaces(conf(router))[ifname];
    assert.ok(body, `${router}: no interface ${ifname}`);
    assert.match(body, /^ ip router isis LAB$/m, `${ep}: no "ip router isis"`);
  }
});

test('L1-only routers have "is-type level-1", r6 "is-type level-2-only", r3/r4/r7 "is-type level-1-2"', () => {
  const want = { r1: 'level-1', r2: 'level-1', r5: 'level-1', r6: 'level-2-only', r3: 'level-1-2', r4: 'level-1-2', r7: 'level-1-2' };
  for (const { name, level } of routers) {
    assert.equal(level, want[name], `${name} in topo.tsv`);
    assert.match(conf(name), new RegExp(`^ is-type ${want[name]}$`, 'm'), name);
  }
});

test('only documentation address ranges appear in configs', () => {
  const bad = /\b(10\.\d+\.\d+\.\d+|172\.(1[6-9]|2\d|3[01])\.\d+\.\d+|192\.168\.\d+\.\d+)\b/;
  const doc4 = /^(192\.0\.2|198\.51\.100|203\.0\.113)\./;
  for (const { name } of routers) {
    const c = conf(name);
    assert.doesNotMatch(c, bad, name);
    for (const m of c.matchAll(/ip address (\d+\.\d+\.\d+\.\d+)\//g)) assert.match(m[1], doc4, `${name}: ${m[1]}`);
    for (const m of c.matchAll(/ipv6 address (\S+?)\//g)) assert.match(m[1], /^2001:db8:/, `${name}: ${m[1]}`);
  }
});

// Triage trees (ref-triage): <script type="application/json" id="tree-adj|tree-route"> in isis-guide.html.
// Node kinds: question {id, q, cmd, field, answers: [{a, next} | {a, end}]}, leaf {id, fault, cmd, field, rung},
// jump {id, q, cmd, field, jump}. A jump restarts a walk (on another router, or in the other tree), so it is not
// an edge for the reachability/cycle checks; its target must exist.
const GUIDE = readFileSync(join(LAB, '..', '..', 'isis-guide.html'), 'utf8');
const RUNGS = ['r1-mtu', 'r2-area', 'r3-auth', 'r4-circuit', 'r5-dup-sysid', 'r6-metric-style', 'r7-att', 'r8-overload'];
function treeData(name) {
  const m = GUIDE.match(new RegExp(`<script type="application/json" id="tree-${name}">([\\s\\S]*?)</script>`));
  assert.ok(m, `no <script id="tree-${name}"> in isis-guide.html`);
  return JSON.parse(m[1]);
}
const sectionIds = new Set([...GUIDE.matchAll(/<section id="([^"]+)" class="section/g)].map((m) => m[1]));
// Branch IDs named in Part II's prose (t0-method .. r9-boss), outside any <script>.
function partTwoIds() {
  const start = GUIDE.indexOf('<section id="t0-method"'), end = GUIDE.indexOf('<section id="ref-');
  assert.ok(start > 0 && end > start, 'Part II sections not found');
  const text = GUIDE.slice(start, end).replace(/<script[\s\S]*?<\/script>/g, '');
  return new Set([...text.matchAll(/<code>((?:adj|route)\.[a-z][a-z-]*)<\/code>/g)].map((m) => m[1]));
}

test('triage trees: well-formed, every node reachable from start, no dangling refs, no cycles', () => {
  const all = new Map();
  for (const name of ['adj', 'route']) for (const n of treeData(name).nodes) {
    assert.ok(!all.has(n.id), `duplicate node ${n.id}`);
    all.set(n.id, n);
  }
  for (const name of ['adj', 'route']) {
    const t = treeData(name);
    assert.ok(t.title && t.start === `${name}.start`, `${name}: title and start`);
    const nodes = new Map(t.nodes.map((n) => [n.id, n]));
    for (const n of t.nodes) {
      assert.ok(n.id.startsWith(`${name}.`), `${n.id} is in tree ${name}`);
      assert.ok(n.cmd && n.field, `${n.id}: names a command and a field`);
      assert.match(n.cmd, /`[^`]+`/, `${n.id}: the command is in backticks (rendered as code)`);
      const kinds = [n.answers, n.rung, n.jump].filter((x) => x !== undefined).length;
      assert.equal(kinds, 1, `${n.id}: exactly one of answers / rung / jump`);
      if (n.answers) {
        assert.ok(n.q && n.answers.length >= 2, `${n.id}: question with 2+ answers`);
        for (const a of n.answers) {
          assert.ok(a.a && (a.next === undefined) !== (a.end === undefined), `${n.id}: answer has a label and one of next / end`);
          if (a.next) assert.ok(nodes.has(a.next), `${n.id} -> ${a.next}: dangling`);
          for (const id of a.see || []) assert.ok(sectionIds.has(id), `${n.id}: end answer sees ${id}, not a section`);
        }
      }
      if (n.rung) assert.ok(n.fault, `${n.id}: leaf names its fault`);
      if (n.jump) assert.ok(n.q && n.label && all.has(n.jump), `${n.id}: jump has a question, a label and a target ${n.jump} that exists`);
      if (n.see) assert.ok(sectionIds.has(n.see), `${n.id}: see ${n.see} is a section`);
    }
    // DFS from start: reachability and cycles (grey = on the current path).
    const colour = new Map();
    const visit = (id, path) => {
      assert.notEqual(colour.get(id), 'grey', `cycle: ${[...path, id].join(' -> ')}`);
      if (colour.get(id) === 'black') return;
      colour.set(id, 'grey');
      for (const a of nodes.get(id).answers || []) if (a.next) visit(a.next, [...path, id]);
      colour.set(id, 'black');
    };
    visit(t.start, []);
    for (const id of nodes.keys()) assert.ok(colour.has(id), `${name}: ${id} unreachable from ${t.start}`);
  }
});

test('triage trees: a leaf with "see" but no "note" still renders its link', () => {
  const seeOnly = ['adj', 'route'].flatMap((name) => treeData(name).nodes.filter((n) => n.rung && n.see && !n.note));
  assert.ok(seeOnly.length, 'no see-without-note leaf left; drop this test');
  // The leaf branch of render() must open its paragraph on either field, not on n.note alone.
  assert.match(GUIDE, /if \(n\.note \|\| n\.see\) \{\s*const p = n\.note \? rich\([^)]*\) : el\('p', 'tree-p', 'See '\);\s*if \(n\.see\) p\.append\(sectionLink\(n\.see,/,
    'leaf render drops the "see" link when a leaf has no note');
});

test('triage trees: every leaf rung is a section, and every rung r1-r8 is a leaf', () => {
  const leaves = ['adj', 'route'].flatMap((name) => treeData(name).nodes.filter((n) => n.rung));
  for (const l of leaves) {
    assert.ok(RUNGS.includes(l.rung), `${l.id}: rung ${l.rung} is one of r1-r8`);
    assert.ok(sectionIds.has(l.rung), `${l.id}: no <section id="${l.rung}">`);
  }
  for (const r of RUNGS) assert.ok(leaves.some((l) => l.rung === r), `no leaf reaches ${r}`);
  // The rung's Reason ends on this leaf: Part II bolds the final branch ID, <strong><code>id</code></strong>.
  for (const l of leaves) {
    const start = GUIDE.indexOf(`<section id="${l.rung}"`);
    const body = GUIDE.slice(start, GUIDE.indexOf('</section>', start));
    assert.ok(body.includes(`<strong><code>${l.id}</code></strong>`), `${l.id} -> ${l.rung}: that rung's Reason does not end on ${l.id}`);
  }
});

test('triage trees: node IDs are exactly the branch IDs Part II names', () => {
  const ids = new Set(['adj', 'route'].flatMap((name) => treeData(name).nodes.map((n) => n.id)));
  const prose = partTwoIds();
  assert.equal(prose.size, 18);
  for (const id of prose) assert.ok(ids.has(id), `Part II names ${id}; the tree data does not`);
  for (const id of ids) assert.ok(prose.has(id), `tree node ${id} is not named in Part II`);
  // Any branch ID written anywhere else on the page must exist too.
  const elsewhere = GUIDE.replace(/<script[\s\S]*?<\/script>/g, '');
  for (const m of elsewhere.matchAll(/<code>((?:adj|route)\.[a-z][a-z-]*)<\/code>/g)) assert.ok(ids.has(m[1]), `page names unknown ID ${m[1]}`);
});
