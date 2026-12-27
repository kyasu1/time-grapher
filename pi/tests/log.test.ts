import { describe, it, expect } from 'vitest';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { ReceiveLog } from '../src/log';

const u = (...xs: number[]) => Uint8Array.from(xs);
const MARK = u(0x1b, 0x40, 0x12, 0x41, 0x00, 0x1b, 0x40, 0x1d, 0x2a, 0x30, 0x01);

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

describe('ReceiveLog.lastMeasurementStart', () => {
  it('何も届いていないときは null', () => {
    const { log } = makeLog();
    expect(log.lastMeasurementStart).toBeNull();
  });

  it('3バイトの別データの後ろの MARK の位置', () => {
    const { log } = makeLog();
    log.begin('a');
    log.append(u(1, 2, 3, ...MARK));
    log.flush();
    expect(log.lastMeasurementStart).toBe(3);
  });

  it('2回見つかったら2回目の先頭になる', () => {
    const { log } = makeLog();
    log.begin('a');
    log.append(MARK);
    log.flush();
    log.append(u(9, 9));
    log.flush();
    log.append(MARK);
    log.flush();
    expect(log.lastMeasurementStart).toBe(13);
  });

  it('1バイトずつ flush しても記録の境目をまたいで見つける', () => {
    const { log } = makeLog();
    log.begin('a');
    for (const b of MARK) {
      log.append(u(b));
      log.flush();
    }
    expect(log.lastMeasurementStart).toBe(0);
  });

  it('開始部だけでは最初の位置のまま', () => {
    const { log } = makeLog();
    log.begin('a');
    log.append(MARK);
    log.flush();
    log.append(u(0x1b, 0x40, 0x12, 0x41, 0x00));
    log.flush();
    expect(log.lastMeasurementStart).toBe(0);
  });

  it('begin で新しいセッションになると null', () => {
    const { log } = makeLog();
    log.begin('a');
    log.append(MARK);
    log.flush();
    log.begin('s2');
    expect(log.lastMeasurementStart).toBeNull();
  });

  it('MARK の前半と後半が別のセッションにまたがっても見つけない', () => {
    const { log } = makeLog();
    log.begin('s1');
    log.append(MARK.subarray(0, 5));
    log.flush();
    log.begin('s2');
    log.append(MARK.subarray(5));
    log.flush();
    expect(log.lastMeasurementStart).toBeNull();
  });

  it('先頭の記録が捨てられたら null、後から来た MARK はその位置', () => {
    const { log } = makeLog(20);
    log.begin('a');
    log.append(MARK);
    log.flush();
    log.append(u(1, 2, 3, 4, 5, 6, 7, 8, 9, 10));
    log.flush();
    expect(log.lastMeasurementStart).toBeNull();
    log.append(MARK);
    log.flush();
    expect(log.lastMeasurementStart).toBe(21);
  });

  it('01-no-beats-twice.bin は2回目の位置 436', () => {
    const { log } = makeLog();
    log.begin('a');
    log.append(new Uint8Array(readFileSync(resolve(process.cwd(), '../captures/01-no-beats-twice.bin'))));
    log.flush();
    expect(log.lastMeasurementStart).toBe(436);
  });

  it('04-auto-stop.bin は MARK がないので null', () => {
    const { log } = makeLog();
    log.begin('a');
    log.append(new Uint8Array(readFileSync(resolve(process.cwd(), '../captures/04-auto-stop.bin'))));
    log.flush();
    expect(log.lastMeasurementStart).toBeNull();
  });
});
