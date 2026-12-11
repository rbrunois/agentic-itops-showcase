import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { test } from 'node:test';
const root = resolve(dirname(fileURLToPath(import.meta.url)), '..', '..', 'assets');
for (const name of ['architecture', 'foundation', 'aap-platform', 'web', 'disk', 'governance']) {
  test(`${name}: editable source is visible, portable and bounded`, () => {
    const drawing = JSON.parse(readFileSync(resolve(root, `${name}.excalidraw`), 'utf8'));
    const ids = new Set(drawing.elements.map(e => e.id));
    assert.equal(ids.size, drawing.elements.length);
    for (const e of drawing.elements) {
      if (e.type === 'text') {
        assert.ok(e.width > 0 && e.height >= e.fontSize * 2.5 * e.text.split('\n').length);
        assert.equal(e.strokeColor, '#e6e6e6');
        if (e.containerId) assert.ok(ids.has(e.containerId));
      }
    }
    const svg = readFileSync(resolve(root, `${name}.svg`), 'utf8');
    assert.match(svg, /viewBox="0 0 1600 900"/);
    assert.match(svg, /<title id="title">.+<\/title><desc id="description">.+<\/desc>/);
    assert.doesNotMatch(svg, /(?:href|src)="https?:|data:image|<script/);
    assert.doesNotMatch(svg, /\/subscriptions\/[0-9a-f-]{36}|onmicrosoft\.com|[A-Za-z]:\\/i);
    const png = readFileSync(resolve(root, `${name}.png`));
    assert.equal(png.toString('hex', 0, 8), '89504e470d0a1a0a');
    assert.equal(png.readUInt32BE(16), 1600, 'Presentation PNG width');
    assert.equal(png.readUInt32BE(20), 900, 'Presentation PNG height (16:9)');
  });
}
