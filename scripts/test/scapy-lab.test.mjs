// Static consistency of labs/scapy (topology, configs, capture rows, session files). No containers needed.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync, existsSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const LAB = join(dirname(fileURLToPath(import.meta.url)), '..', '..', 'labs', 'scapy');
const read = (p) => readFileSync(join(LAB, p), 'utf8');
const tsv = (p) => read(p).split('\n').filter((l) => l.trim() && !l.startsWith('#')).map((l) => l.split('\t'));
const conf = (r) => read(join('configs', `${r}.conf`));
const captures = () => tsv('captures.tsv').map(([id, srcs, cmd]) => ({ id, srcs: srcs === '-' ? [] : srcs.split(','), cmd }));
const sessions = () => (existsSync(join(LAB, 'sessions')) ? readdirSync(join(LAB, 'sessions')).filter((f) => f.endsWith('.py')) : []);

test('configs use only documentation ranges', () => {
  const bad = /\b(10\.\d+\.\d+\.\d+|172\.(1[6-9]|2\d|3[01])\.\d+\.\d+|192\.168\.\d+\.\d+)\b/;
  const doc4 = /^(192\.0\.2|198\.51\.100|203\.0\.113)\./;
  for (const f of ['configs/r1.conf', 'configs/r2.conf', 'topo.tsv', 'lab.sh']) {
    const c = read(f);
    assert.doesNotMatch(c, bad, f);
    for (const m of c.matchAll(/\b(\d+\.\d+\.\d+\.\d+)\/\d+/g)) assert.match(m[1], doc4, `${f}: ${m[1]}`);
  }
});

test('r1 and r2 are L1 in area 49.0001 with system IDs 0000.0000.0001/0002', () => {
  for (const [r, id] of [['r1', '0000.0000.0001'], ['r2', '0000.0000.0002']]) {
    const c = conf(r);
    assert.match(c, new RegExp(`^ net 49\\.0001\\.${id.replace(/\./g, '\\.')}\\.00$`, 'm'), r);
    assert.match(c, /^ is-type level-1$/m, r);
    assert.match(c, /^ metric-style wide$/m, r);
    assert.match(c, new RegExp(`^hostname ${r}$`, 'm'), r);
  }
  // r1-e0 faces the Scapy host: a broadcast circuit (no point-to-point) where r1 is the preferred DIS.
  const r1e0 = conf('r1').match(/^interface r1-e0\n((?: .*\n)*)exit$/m)[1];
  assert.match(r1e0, /^ isis priority 64$/m);
  assert.doesNotMatch(r1e0, /point-to-point/);
});

test('topology: s1 is a host with one link, to r1', () => {
  const rows = tsv('topo.tsv');
  const hosts = rows.filter((r) => r[0] === 'host');
  assert.deepEqual(hosts.map((r) => r[1]), ['s1']);
  const s1links = rows.filter((r) => r[0] === 'link' && r.slice(2, 4).some((e) => e.startsWith('s1:')));
  assert.equal(s1links.length, 1);
  assert.deepEqual(s1links[0].slice(2, 4).sort(), ['r1:r1-e0', 's1:s1-e0']);
});

test('every captures.tsv source path exists in labs/scapy', () => {
  for (const { id, srcs } of captures()) for (const s of srcs) assert.ok(existsSync(join(LAB, s)), `${id}: ${s}`);
});

test('every captures.tsv id has at least one expect.tsv row', () => {
  const ids = new Set(tsv('expect.tsv').map((r) => r[0]));
  const seen = new Set();
  for (const { id } of captures()) {
    assert.ok(!seen.has(id), `duplicate capture id ${id}`);
    seen.add(id);
    assert.ok(ids.has(id), `${id}: no expect.tsv row`);
  }
  for (const id of ids) assert.ok(seen.has(id), `expect.tsv names unknown capture ${id}`);
});

test('every sessions/*.py is a source of at least one capture, and every capture whose command runs lab.sh py lists exactly one session', () => {
  const caps = captures();
  for (const f of sessions()) assert.ok(caps.some((c) => c.srcs.includes(`sessions/${f}`)), `sessions/${f}: no capture uses it`);
  for (const c of caps) {
    if (!/\.\/lab\.sh py /.test(c.cmd)) continue;
    const listed = c.srcs.filter((s) => s.startsWith('sessions/'));
    assert.equal(listed.length, 1, `${c.id}: lists ${listed.length} session files`);
    assert.ok(c.cmd.includes(listed[0]), `${c.id}: command does not run ${listed[0]}`);
    assert.ok(c.srcs.includes('repl.py'), `${c.id}: runs a session through repl.py but does not list it as a source`);
  }
});

test('sessions keep REPL formatting', () => {
  // repl.py pushes lines into code.InteractiveConsole: a blank line ends a block, so a blank line
  // followed by an indented line would split one compound statement into two.
  for (const f of sessions()) {
    const lines = read(join('sessions', f)).split('\n');
    lines.forEach((l, i) => {
      if (i > 0 && lines[i - 1].trim() === '' && /^\s+\S/.test(l)) assert.fail(`sessions/${f}:${i + 1}: blank line inside a block`);
    });
  }
});

// The body check.sh sees: the capture without its leading # src / # cmd header.
const captureBody = (id) => {
  const lines = read(join('captures', `${id}.txt`)).split('\n');
  let k = 0;
  while (k < lines.length && /^# (src|cmd) /.test(lines[k])) k++;
  return lines.slice(k);
};

// check.sh's expect rows, run here too, so a capture copied back without check.sh (remote.sh,
// a hand edit) cannot reach the guide missing what its rows require. grep -E matches line by
// line; the only POSIX class the rows use is [[:space:]].
test('every expect.tsv row matches a line of its capture, as check.sh does', () => {
  for (const [id, re] of tsv('expect.tsv')) {
    const rx = new RegExp(re.replace(/\[\[:space:\]\]/g, '\\s'));
    assert.ok(existsSync(join(LAB, 'captures', `${id}.txt`)), `captures/${id}.txt missing`);
    assert.ok(captureBody(id).some((l) => rx.test(l)), `${id}: missing /${re}/`);
  }
});

// The same rule as check.sh, so a capture copied back without check.sh still cannot reach the
// guide carrying a kit error.
test('no capture contains a kit error unless an expect row marks it as the lesson', () => {
  const kitError = /^(lab\.sh|run-capture|wait-converged|bg-wait):|% Unknown command/;
  const lesson = new Set(tsv('expect.tsv').filter(([, re]) => re.startsWith('^lab\\.sh:')).map(([id]) => id));
  for (const f of readdirSync(join(LAB, 'captures')).filter((x) => x.endsWith('.txt'))) {
    const id = f.replace(/\.txt$/, '');
    if (lesson.has(id)) continue;
    assert.ok(!captureBody(id).some((l) => kitError.test(l)), `captures/${f}: kit error (add a ^lab\\.sh: expect row if it is the lesson)`);
  }
});
