// Guard: every inline <script> in the guides below must parse, and every JSON data block must be valid JSON.
// One syntax error in the page's single inline script kills nav, theme, highlighter and widgets at once.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..', '..');

for (const file of ['isis-guide.html', 'l3vpn-guide.html']) {
  const html = readFileSync(join(ROOT, file), 'utf8');
  const scripts = [...html.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script>/gi)]
    .filter(m => !/\bsrc=/i.test(m[1]))
    .map((m, i) => ({ i, json: /type\s*=\s*["']application\/json["']/i.test(m[1]), body: m[2] }));

  test(`${file} has at least one inline script`, () => {
    assert.ok(scripts.some(s => !s.json));
  });

  for (const s of scripts) {
    test(`${file}: inline script #${s.i} ${s.json ? 'is valid JSON' : 'parses'}`, () => {
      if (s.json) assert.doesNotThrow(() => JSON.parse(s.body));
      else assert.doesNotThrow(() => new Function(s.body));
    });
  }
}
