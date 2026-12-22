// The b5 SPF step-through must end where the lab ends.
// Parses r1's "IS-IS L1 IPv4 routing table" from labs/isis/captures/b5.route.txt, maps next-hop IPs to
// routers through topo.tsv + configs/*.conf, and checks the page's <script id="spf-data"> against it:
//   (a) `final` deep-equals the parsed table;
//   (b) Dijkstra over `edges`/`prefixes` from `root` reproduces `final` (metrics and ECMP first-hop sets);
//   (c) the last step's PATHS set is that Dijkstra's result, and every step moves a closest TENT vertex.
//
// Modelling choices, mirrored from what FRR shows in the capture:
//   - TENT starts from the root's adjacencies (ISO/IEC 10589): a point-to-point neighbor at the link metric,
//     each LAN member at the root's LAN metric (PN → member is 0). The root's own pseudonode is not entered
//     from the root, so it is reached later through the other LAN members, as `show isis topology` lists it.
//   - Edges are used only if both directions are present (the two-way check).
//   - Root-attached prefixes: a prefix only r1 advertises (its loopback) stays at metric 0 with no next hop.
//     A prefix r1 shares with another router (lan1, the r1-r7 link) appears at its best path through that
//     router, which is what FRR's table prints; the kernel's connected route wins for forwarding anyway.
//   - The default route is computed, not advertised: metric = distance to the nearest router with ATT set,
//     next hops = that router's first hops.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, existsSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..', '..');
const LAB = join(ROOT, 'labs', 'isis');

// Interface address → router, from every router in topo.tsv and its config.
function addressMap() {
  const map = new Map();
  const routers = readFileSync(join(LAB, 'topo.tsv'), 'utf8').split('\n')
    .filter((l) => l && !l.startsWith('#')).map((l) => l.split('\t'))
    .filter((r) => r[0] === 'router').map((r) => r[1]);
  for (const r of routers) {
    const conf = join(LAB, 'configs', `${r}.conf`);
    if (!existsSync(conf)) continue;
    for (const m of readFileSync(conf, 'utf8').matchAll(/^ ip address ([\d.]+)\/\d+$/gm)) map.set(m[1], r);
  }
  return map;
}

// Rows of the "IS-IS L1 IPv4 routing table" block: [{prefix, metric, nexthops:[router]}] in capture order.
function parseRouteTable() {
  const lines = readFileSync(join(LAB, 'captures', 'b5.route.txt'), 'utf8').split('\n')
    .filter((l) => !/^# (src|cmd) /.test(l));
  const start = lines.findIndex((l) => l.trim() === 'IS-IS L1 IPv4 routing table:');
  assert.ok(start >= 0, 'b5.route.txt: no "IS-IS L1 IPv4 routing table:" block');
  const addr = addressMap();
  const rows = [];
  for (const l of lines.slice(start + 1)) {
    if (/^\s*(Prefix\s|-+$)/.test(l) || (!l.trim() && !rows.length)) continue;
    if (!l.trim()) break;
    const f = l.trim().split(/\s+/);
    let nh;
    if (/^[\d.]+\/\d+$/.test(f[0])) {
      rows.push({ prefix: f[0], metric: Number(f[1]), nexthops: [] });
      nh = f[3];
    } else {
      nh = f[1];                                  // ECMP continuation: blank Prefix and Metric columns
    }
    if (nh === '-') continue;
    const r = addr.get(nh);
    assert.ok(r, `next hop ${nh} is no router's interface address`);
    const row = rows.at(-1);
    if (!row.nexthops.includes(r)) row.nexthops.push(r);
  }
  for (const r of rows) r.nexthops.sort();
  return rows;
}

function spfData() {
  const html = readFileSync(join(ROOT, 'isis-guide.html'), 'utf8');
  const m = html.match(/<script type="application\/json" id="spf-data">([\s\S]*?)<\/script>/);
  assert.ok(m, 'isis-guide.html: no <script type="application/json" id="spf-data">');
  return JSON.parse(m[1]);
}

// Dijkstra as described above. Returns {paths: {id: {d, nh:[sorted]}}, routes: [{prefix, metric, nexthops}]}.
function dijkstra({ nodes, edges, prefixes, root }) {
  const byId = Object.fromEntries(nodes.map((n) => [n.id, n]));
  const has = new Set(edges.map(([a, b]) => `${a}>${b}`));
  const out = {};
  for (const [a, b, m] of edges) if (has.has(`${b}>${a}`)) (out[a] ||= []).push([b, m]);
  const paths = { [root]: { d: 0, nh: [] } };
  const tent = {};
  const offer = (w, d, nh) => {
    if (paths[w]) return;
    const t = tent[w];
    if (!t || d < t.d) tent[w] = { d, nh: [...nh] };
    else if (d === t.d) tent[w].nh = [...new Set([...t.nh, ...nh])];
  };
  for (const [x, m] of out[root] || []) {
    if (byId[x]?.pn) for (const [y, m2] of out[x] || []) { if (y !== root) offer(y, m + m2, [y]); }
    else offer(x, m, [x]);
  }
  while (Object.keys(tent).length) {
    const v = Object.keys(tent).sort((p, q) => tent[p].d - tent[q].d)[0];
    paths[v] = tent[v];
    delete tent[v];
    for (const [w, m] of out[v] || []) offer(w, paths[v].d + m, paths[v].nh);
  }
  for (const p of Object.values(paths)) p.nh.sort();

  const best = new Map();
  const add = (prefix, d, nh) => {
    const b = best.get(prefix);
    if (!b || d < b.metric) best.set(prefix, { prefix, metric: d, nexthops: [...nh] });
    else if (d === b.metric) b.nexthops = [...new Set([...b.nexthops, ...nh])];
  };
  for (const [r, prefix, m] of prefixes) if (r !== root && paths[r]) add(prefix, paths[r].d + m, paths[r].nh);
  for (const [r, prefix] of prefixes) if (r === root && !best.has(prefix)) add(prefix, 0, []);
  // Nearest ATT router(s): add() keeps the minimum distance and merges the next hops of ties.
  for (const n of nodes) if (n.att && n.id !== root && paths[n.id]) add('0.0.0.0/0', paths[n.id].d, paths[n.id].nh);
  const routes = [...best.values()];
  for (const r of routes) r.nexthops.sort();
  return { paths, routes };
}

const key = (rows) => Object.fromEntries(rows.map((r) => [r.prefix, { metric: r.metric, nexthops: r.nexthops }]));

test('b5.route.txt parses to r1\'s IPv4 table with ECMP next-hop sets', () => {
  const rows = parseRouteTable();
  assert.ok(rows.length >= 10, `only ${rows.length} rows`);
  assert.ok(rows.some((r) => r.nexthops.length > 1), 'no ECMP row parsed');
  assert.ok(rows.some((r) => r.metric === 0 && r.nexthops.length === 0), 'no local row parsed');
});

test('#spf-data final equals the routing table in b5.route.txt', () => {
  const data = spfData();
  assert.deepEqual(data.final, parseRouteTable());
});

test('Dijkstra over #spf-data edges from root reproduces final', () => {
  const data = spfData();
  assert.deepEqual(key(dijkstra(data).routes), key(data.final));
});

test('#spf-data steps follow Dijkstra and end at its PATHS set', () => {
  const data = spfData();
  const { paths } = dijkstra(data);
  const asMap = (list) => Object.fromEntries(list.map(([id, d, nh]) => [id, { d, nh: [...nh].sort() }]));
  assert.ok(data.steps.length >= 2);
  for (let i = 1; i < data.steps.length; i++) {
    const prev = data.steps[i - 1], s = data.steps[i];
    if (!s.moved) continue;
    const tent = asMap(prev.tent);
    assert.ok(tent[s.moved], `step ${i}: ${s.moved} was not in TENT`);
    assert.equal(tent[s.moved].d, Math.min(...Object.values(tent).map((t) => t.d)), `step ${i}: ${s.moved} is not a closest TENT vertex`);
    assert.deepEqual(asMap(s.paths)[s.moved], tent[s.moved], `step ${i}: ${s.moved} changed on its way to PATHS`);
  }
  const last = data.steps.at(-1);
  assert.deepEqual(last.tent, [], 'TENT is not empty at the last step');
  assert.deepEqual(asMap(last.paths), paths);
});
