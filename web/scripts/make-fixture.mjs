// 設計書 11.1 の合成データを生成する。
// 使い方: node scripts/make-fixture.mjs [出力ディレクトリ]
// 既定の出力先は tests-ts/fixtures。
import { mkdirSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';

const outDir = process.argv[2] ?? 'tests-ts/fixtures';
mkdirSync(outDir, { recursive: true });

const mod = (x, n) => ((x % n) + n) % n;

// column(beat) = 12 + floor((180 - rate * beat / 120) mod 360)
function columnFor(rate, beat) {
  return 12 + Math.floor(mod(180 - (rate * beat) / 120, 360));
}

// rate は数値または数値の配列（2本線）。rows は行数（1行 = 8打点）。
function buildRows(rates, rows) {
  const list = Array.isArray(rates) ? rates : [rates];
  const out = [];
  for (let row = 0; row < rows; row++) {
    const image = new Uint8Array(384);
    for (let bit = 0; bit < 8; bit++) {
      const beat = row * 8 + bit;
      for (const rate of list) {
        const col = columnFor(rate, beat);
        image[col] |= 0x80 >> bit;
      }
    }
    out.push(image);
  }
  return out;
}

function rowBytes(image) {
  return [0x1d, 0x2a, 0x30, 0x01, ...image, 0x1d, 0x2f, 0x00];
}

function ascii(text) {
  return [...text].map((c) => c.charCodeAt(0));
}

const START = [0x1b, 0x40, 0x12, 0x41, 0x00, 0x1b, 0x40];
const BETWEEN = [0x1b, 0x40];
const END_PREFIX = [0x1d, 0x2f, 0x00, 0x1b, 0x40];
const END_SUFFIX = [0x00, 0x0a];

function telegramFromImages(images, { textBytes, end = true }) {
  const bytes = [...START];
  images.forEach((image, i) => {
    if (i > 0) bytes.push(...BETWEEN);
    bytes.push(...rowBytes(image));
  });
  if (end) {
    bytes.push(...END_PREFIX, ...textBytes, ...END_SUFFIX);
  }
  return Uint8Array.from(bytes);
}

function telegram({ rates, rows, textBytes, end = true }) {
  return telegramFromImages(buildRows(rates, rows), { textBytes, end });
}

// column 0〜383 に1点ずつ、互いに離した beat (7打点間隔) に置く。
function buildIsolatedColumns() {
  const spacing = 7;
  const rows = Math.ceil((384 * spacing) / 8);
  const images = Array.from({ length: rows }, () => new Uint8Array(384));
  for (let col = 0; col < 384; col++) {
    const beat = col * spacing;
    const row = Math.floor(beat / 8);
    const bit = beat % 8;
    images[row][col] |= 0x80 >> bit;
  }
  return images;
}

const defaultText = ascii(' No.12/26_13:00:00_+25C3  F=6.0');
const japaneseText = [
  ...ascii(' No.12/26_13:00:00_+25C3  F=6.0 '),
  // Shift_JIS "確認用"
  0x8a, 0x6d, 0x94, 0x46, 0x97, 0x70,
];

const fixtures = {
  'rate0.bin': telegram({ rates: 0, rows: 40, textBytes: defaultText }),
  'rate_plus20.bin': telegram({ rates: 20, rows: 150, textBytes: defaultText }),
  'rate_minus20.bin': telegram({ rates: -20, rows: 40, textBytes: defaultText }),
  'rate_plus60.bin': telegram({ rates: 60, rows: 40, textBytes: defaultText }),
  'two_lines.bin': telegram({ rates: [20, -20], rows: 40, textBytes: defaultText }),
  'short100.bin': telegram({ rates: 0, rows: 100, textBytes: defaultText }),
  'full375.bin': telegram({ rates: 0, rows: 375, textBytes: defaultText }),
  'no_trailer.bin': telegram({ rates: 0, rows: 10, textBytes: defaultText, end: false }),
  'japanese.bin': telegram({ rates: 0, rows: 10, textBytes: japaneseText }),
  'isolated_columns.bin': telegramFromImages(buildIsolatedColumns(), { textBytes: defaultText }),
  'two_measurements.bin': Uint8Array.from([
    ...telegram({ rates: 0, rows: 5, textBytes: ascii(' No.01/01_00:00:00_+20C0  F=5.0') }),
    ...telegram({ rates: 0, rows: 5, textBytes: ascii(' No.01/01_00:01:00_+21C0  F=5.0') }),
  ]),
};

for (const [name, bytes] of Object.entries(fixtures)) {
  const path = join(outDir, name);
  writeFileSync(path, bytes);
  console.log(`wrote ${path} (${bytes.length} bytes)`);
}
