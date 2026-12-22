// Static consistency of labs/l3vpn: topology against configs, for the base lab and every variant.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync, existsSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const LAB = join(dirname(fileURLToPath(import.meta.url)), '..', '..', 'labs', 'l3vpn');
const read = (...p) => readFileSync(join(LAB, ...p), 'utf8');
const rows = read('topo.tsv').split('\n').filter((l) => l && !l.startsWith('#')).map((l) => l.split('\t'));
const VARIANTS = ['base', ...readdirSync(join(LAB, 'variants'))];
const vrfTable = Object.fromEntries(rows.filter((r) => r[0] === 'vrf').map((r) => [r[1], r[2]]));

function conf(node, v) {
  if (v !== 'base' && existsSync(join(LAB, 'variants', v, `${node}.conf`))) return read('variants', v, `${node}.conf`);
  const p = join(LAB, 'configs', `${node}.conf`);
  return existsSync(p) ? readFileSync(p, 'utf8') : null;
}
const parseEnd = (e) => { const [node, rest] = e.split(':'); const [ifn, vrf] = rest.split('@'); return { node, ifn, vrf }; };
// Links active in a variant: { name, ends, mtu }.
function links(v) {
  return rows.filter((r) => r[0] !== 'vrf').map(([kind, name, ...f]) => kind === 'link'
    ? { name, ends: [f[0], f[1]].map(parseEnd), mtu: f[2], in: f[3] }
    : { name, ends: f[0].split(',').map(parseEnd), mtu: f[1], in: f[2] })
    .filter((l) => l.in === '*' || l.in.split(',').includes(v));
}
const ifBody = (c, ifn) => c.match(new RegExp(`^interface ${ifn}\\n((?: .*\\n)*)exit$`, 'm'))?.[1];
const addr = (body) => body?.match(/^ ip address (\d+\.\d+\.\d+\.\d+)\/(\d+)$/m);
const net = ([, ip, len]) => {
  const n = ip.split('.').reduce((a, o) => a * 256 + Number(o), 0);
  return `${Math.floor(n / 2 ** (32 - len))}/${len}`;
};

for (const v of VARIANTS) {
  test(`${v}: every link end is configured, and both ends share a subnet`, () => {
    for (const l of links(v)) {
      const nets = l.ends.map(({ node, ifn, vrf }) => {
        const c = conf(node, v);
        assert.ok(c, `${v}: no config for ${node}`);
        const a = addr(ifBody(c, ifn));
        assert.ok(a, `${v}: ${ifn} has no IPv4 address in ${node}'s config`);
        if (vrf) {
          assert.ok(vrfTable[vrf], `unknown VRF ${vrf}`);
          assert.match(c, new RegExp(`^router (bgp \\d+|ospf) vrf ${vrf}$`, 'm'), `${v}: ${node} has no protocol in VRF ${vrf}`);
        }
        return net(a);
      });
      assert.equal(new Set(nets).size, 1, `${v}: ${l.name} ends are in different subnets`);
    }
  });

  test(`${v}: loopbacks and RDs are unique, MTUs match the link's role`, () => {
    const loops = new Map(), rds = new Map();
    const ls = links(v);
    for (const node of new Set(ls.flatMap((l) => l.ends.map((e) => e.node)))) {
      const c = conf(node, v);
      if (!node.startsWith('ce')) {
        const lo = addr(ifBody(c, 'lo'))[1];
        assert.ok(!loops.has(lo), `${v}: ${node} and ${loops.get(lo)} share loopback ${lo}`);
        loops.set(lo, node);
      }
      for (const rd of new Set([...c.matchAll(/rd vpn export (\S+)/g)].map((m) => m[1]))) {
        assert.ok(!rds.has(rd), `${v}: RD ${rd} on both ${node} and ${rds.get(rd)}`);
        rds.set(rd, node);
      }
    }
    for (const l of ls) assert.equal(l.mtu, l.ends.some((e) => /^ce\d/.test(e.node)) ? '1500' : '9000', `${v}: ${l.name} MTU`);
  });

  test(`${v}: every BGP process turns off the eBGP policy requirement`, () => {
    for (const node of new Set(links(v).flatMap((l) => l.ends.map((e) => e.node)))) {
      for (const m of conf(node, v).matchAll(/^router bgp .*\n((?: .*\n)*)exit$/gm)) {
        assert.match(m[1], /^ no bgp ebgp-requires-policy$/m, `${v}: ${node}`);
      }
    }
  });
}

test('only mac.sh uses sudo, modprobe or --privileged, and the kit creates no device but VRFs', () => {
  const scripts = [...readdirSync(LAB), ...(existsSync(join(LAB, 'faults')) ? readdirSync(join(LAB, 'faults')).map((f) => `faults/${f}`) : [])]
    .filter((f) => f.endsWith('.sh'));
  for (const f of scripts) {
    const code = read(f).split('\n').filter((l) => !/^\s*#/.test(l)).join('\n');
    if (f !== 'mac.sh') assert.doesNotMatch(code, /sudo|modprobe|insmod|--privileged/, f);
    for (const m of code.matchAll(/ip link add .*?type (\w+)/g)) assert.equal(m[1], 'vrf', f);
  }
});
