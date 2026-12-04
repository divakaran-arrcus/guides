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
