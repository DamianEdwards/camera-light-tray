import assert from 'node:assert/strict';
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { Resvg } from '@resvg/resvg-js';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const source = readFileSync(join(root, 'src', 'CameraLightTray.App', 'Assets', 'AppIcon.svg'), 'utf8');
const output = join(root, 'packaging', 'Assets');
const sizes = [16, 20, 24, 30, 32, 36, 40, 48, 60, 64, 72, 80, 96, 256];
const check = process.argv.includes('--check');
assert(process.argv.slice(2).every(arg => arg === '--check'), 'Only --check is supported.');
const images = new Map();

function image(size) {
  if (!images.has(size)) {
    const result = new Resvg(source, { fitTo: { mode: 'width', value: size }, font: { loadSystemFonts: false } }).render();
    assert.equal(result.width, size);
    assert.equal(result.height, size);
    const alpha = (x, y) => result.pixels[(y * size + x) * 4 + 3];
    for (const [x, y] of [[0, 0], [size - 1, 0], [0, size - 1], [size - 1, size - 1]]) {
      assert.equal(alpha(x, y), 0, `Corner is not transparent at ${size}px`);
    }
    assert.equal(alpha(Math.floor(size / 2), Math.floor(size / 2)), 255);
    images.set(size, result.asPng());
  }
  return images.get(size);
}

function write(name, bytes) {
  const path = join(output, name);
  if (check) assert(readFileSync(path).equals(bytes), `${name} differs from AppIcon.svg; run npm run generate.`);
  else writeFileSync(path, bytes);
}

if (!check) mkdirSync(output, { recursive: true });
for (const [name, size] of [['Square44x44Logo', 44], ['Square150x150Logo', 150], ['StoreLogo', 50]]) {
  write(`${name}.png`, image(size));
}
// Windows adds an accent plate behind transparent tiles unless unplated candidates exist.
for (const size of sizes) {
  for (const form of ['', '_altform-unplated', '_altform-lightunplated']) {
    write(`Square44x44Logo.targetsize-${size}${form}.png`, image(size));
  }
}
