// Generate a sample .bin fixture: header + 20 rows + trailer + Shift_JIS text.
// Usage: node scripts/make-fixture.mjs [output]
import { writeFileSync } from 'node:fs';

const bytes = [];
// header: 1D 2A m a b (start of rows)
bytes.push(0x1d, 0x2a, 1, 0, 0);
// 20 rows: 1D 2A m a b, 384 data bytes, 1D 0D
for (let row = 0; row < 20; row++) {
  bytes.push(0x1d, 0x2a, 1, 0, 0);
  for (let col = 0; col < 384; col++) {
    // one beat near the centre, drifting slightly
    const beatCol = 190 + row;
    bytes.push(col === beatCol ? 0x80 : 0x00);
  }
  bytes.push(0x1d, 0x2f, 1);
}
// trailer: 1D 2F m a b, text (Shift_JIS "条件"), 0A
bytes.push(0x1d, 0x2f, 1, 0, 0);
// "条件" in Shift_JIS: 0xBE 0xAD 0xB8 0xD3
bytes.push(0x8f, 0xf0, 0x8c, 0x8f, 0x0a);

writeFileSync(process.argv[2] ?? 'fixture.bin', Buffer.from(bytes));
console.log(`wrote ${bytes.length} bytes`);
