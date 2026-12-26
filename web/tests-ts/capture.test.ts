import { describe, it, expect } from 'vitest';
import { Capture, MAX_CAPTURE_BYTES, captureFilename } from '../src/capture';
import { decodeShiftJis } from '../src/text';

describe('Capture', () => {
  it('保持する', () => {
    const c = new Capture();
    c.append(new Uint8Array([1, 2, 3]));
    expect(c.size()).toEqual({ bytes: 3, full: false });
    expect(Array.from(c.bytes())).toEqual([1, 2, 3]);
  });

  it('上限に達したら full になり、それ以上追加しない', () => {
    const c = new Capture();
    c.append(new Uint8Array(MAX_CAPTURE_BYTES + 10));
    expect(c.size()).toEqual({ bytes: MAX_CAPTURE_BYTES, full: true });
    c.append(new Uint8Array([42]));
    expect(c.size()).toEqual({ bytes: MAX_CAPTURE_BYTES, full: true });
    expect(c.bytes()[MAX_CAPTURE_BYTES - 1]).toBe(0);
  });

  it('上限を超える分は切り捨てる', () => {
    const c = new Capture();
    c.append(new Uint8Array(MAX_CAPTURE_BYTES - 2).fill(7));
    c.append(new Uint8Array([8, 9, 10]));
    expect(c.size()).toEqual({ bytes: MAX_CAPTURE_BYTES, full: true });
    const bytes = c.bytes();
    expect(bytes[MAX_CAPTURE_BYTES - 2]).toBe(8);
    expect(bytes[MAX_CAPTURE_BYTES - 1]).toBe(9);
  });

  it('消去できる', () => {
    const c = new Capture();
    c.append(new Uint8Array([1]));
    c.clear();
    expect(c.size()).toEqual({ bytes: 0, full: false });
    c.append(new Uint8Array([2]));
    expect(Array.from(c.bytes())).toEqual([2]);
  });

  it('保存名は現地時刻', () => {
    expect(captureFilename(new Date(2026, 11, 26, 3, 8, 51))).toBe('20261226_030851.bin');
  });
});

describe('Shift_JIS', () => {
  it('条件をデコードする', () => {
    expect(decodeShiftJis(Uint8Array.from([0x8f, 0xf0, 0x8c, 0x8f]))).toBe('条件');
  });
});
