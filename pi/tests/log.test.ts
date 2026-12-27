import { describe, it, expect } from 'vitest';
import { ReceiveLog } from '../src/log';

const u = (...xs: number[]) => Uint8Array.from(xs);

function makeLog(maxBytes?: number) {
  let t = 0;
  const log = new ReceiveLog({ now: () => t, maxBytes });
  return { log, setT: (v: number) => (t = v) };
}

describe('ReceiveLog', () => {
  it('初期状態', () => {
    const { log } = makeLog();
    expect(log.session).toBeNull();
    expect(log.ended).toBe(true);
    expect(log.startOffset).toBe(0);
    expect(log.endOffset).toBe(0);
  });

  it('まとめた記録は最初のバイトの時刻を持つ', () => {
    const { log, setT } = makeLog();
    log.begin('a');
    setT(10);
    log.append(u(1, 2));
    setT(60);
    log.append(u(3));
    expect(log.endOffset).toBe(0);
    expect(log.flush()).toEqual({ offset: 0, at: 10, bytes: u(1, 2, 3) });
    expect(log.endOffset).toBe(3);
    expect(log.flush()).toBeNull();
  });

  it('記録の途中から取り出せる', () => {
    const { log, setT } = makeLog();
    log.begin('a');
    setT(10);
    log.append(u(1, 2, 3));
    log.flush();
    expect(log.readFrom(1)).toEqual([{ offset: 1, at: 10, bytes: u(2, 3) }]);
    expect(log.readFrom(3)).toEqual([]);
  });

  it('再開できる範囲', () => {
    const { log, setT } = makeLog();
    log.begin('a');
    setT(10);
    log.append(u(1, 2, 3));
    log.flush();
    expect(log.canResume('a', 0)).toBe(true);
    expect(log.canResume('a', 3)).toBe(true);
    expect(log.canResume('a', 4)).toBe(false);
    expect(log.canResume('b', 0)).toBe(false);
  });

  it('上限を超えたら古い記録から捨てる', () => {
    const { log, setT } = makeLog(4);
    log.begin('a');
    setT(10);
    log.append(u(1, 2, 3));
    log.flush();
    setT(20);
    log.append(u(4, 5, 6));
    log.flush();
    expect(log.startOffset).toBe(3);
    expect(log.endOffset).toBe(6);
    expect(log.canResume('a', 2)).toBe(false);
    expect(log.canResume('a', 3)).toBe(true);
  });

  it('end はまとめ途中を記録し、begin までログを残す', () => {
    const { log, setT } = makeLog();
    expect(log.ended).toBe(true);
    log.begin('a');
    expect(log.ended).toBe(false);
    setT(5);
    log.append(u(1, 2));
    expect(log.end()).toEqual({ offset: 0, at: 5, bytes: u(1, 2) });
    expect(log.ended).toBe(true);
    expect(log.readFrom(0)).toEqual([{ offset: 0, at: 5, bytes: u(1, 2) }]);
    log.begin('b');
    expect(log.session).toBe('b');
    expect(log.ended).toBe(false);
    expect(log.startOffset).toBe(0);
    expect(log.endOffset).toBe(0);
    expect(log.readFrom(0)).toEqual([]);
  });

  it('append は渡された配列を複製して保持する', () => {
    const { log, setT } = makeLog();
    log.begin('a');
    const buf = u(1, 2, 3);
    setT(10);
    log.append(buf);
    buf[0] = 99;
    expect(log.flush()).toEqual({ offset: 0, at: 10, bytes: u(1, 2, 3) });
  });
});
