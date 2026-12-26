import { describe, it, expect } from 'vitest';
import { Capture, MAX_CAPTURE_BYTES, captureFilename } from '../src/capture';

describe('Capture', () => {
  it('保持する', () => {
    const c = new Capture();
    c.append(new Uint8Array([1, 2, 3]));
    expect(c.size()).toEqual({ bytes: 3, full: false });
    expect(Array.from(c.bytes())).toEqual([1, 2, 3]);
  });

  it('上限に達したら full になる', () => {
    const c = new Capture();
    c.append(new Uint8Array(MAX_CAPTURE_BYTES + 10));
    expect(c.size().full).toBe(true);
    expect(c.size().bytes).toBe(MAX_CAPTURE_BYTES);
  });

  it('消去できる', () => {
    const c = new Capture();
    c.append(new Uint8Array([1]));
    c.clear();
    expect(c.size()).toEqual({ bytes: 0, full: false });
  });

  it('保存名は現地時刻', () => {
    expect(captureFilename(new Date(2026, 11, 26, 3, 8, 51))).toBe('20261226_030851.bin');
  });
});

describe('Shift_JIS', () => {
  it('条件をデコードする', () => {
    expect(new TextDecoder('shift_jis').decode(new Uint8Array([0x8f, 0xf0, 0x8c, 0x8f]))).toBe('条件');
  });
});
