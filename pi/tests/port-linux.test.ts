import { describe, it, expect, afterEach } from 'vitest';
import { mkdtemp, writeFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, isAbsolute } from 'node:path';
import type { SerialPort } from 'serialport';
import { SERIAL_OPTIONS, createLinuxPortProvider, wrapPort } from '../src/port-linux';

class FakeSerialPort {
  isOpen = true;
  closeCalls = 0;
  private pendingClose: ((err?: Error | null) => void) | null = null;
  private listeners = new Map<string, Array<(arg?: unknown) => void>>();

  on(event: string, cb: (arg?: unknown) => void): void {
    const list = this.listeners.get(event) ?? [];
    list.push(cb);
    this.listeners.set(event, list);
  }

  emit(event: string, arg?: unknown): void {
    for (const cb of this.listeners.get(event) ?? []) cb(arg);
  }

  close(cb: (err?: Error | null) => void): void {
    this.closeCalls++;
    this.pendingClose = cb;
  }

  finishClose(emitClose = true): void {
    this.isOpen = false;
    if (emitClose) this.emit('close');
    const cb = this.pendingClose;
    this.pendingClose = null;
    cb?.(null);
  }
}

describe('SERIAL_OPTIONS', () => {
  it('WT-2000 の設定と一致する', () => {
    expect(SERIAL_OPTIONS).toEqual({
      baudRate: 9600,
      dataBits: 8,
      stopBits: 2,
      parity: 'none',
      rtscts: false,
      xon: false,
      xoff: false,
      xany: false,
    });
  });
});

describe('wrapPort', () => {
  it('error を受けたら、開いているポートを閉じ終えてから1回だけ通知する', () => {
    const port = new FakeSerialPort();
    const opened = wrapPort(port as unknown as SerialPort);
    let lost = 0;
    opened.onClose(() => {
      lost++;
    });
    port.emit('error', new Error('disconnected'));
    expect(port.closeCalls).toBe(1);
    expect(lost).toBe(0);
    port.finishClose();
    expect(lost).toBe(1);
    port.emit('close');
    port.emit('error', new Error('again'));
    expect(lost).toBe(1);
    expect(port.closeCalls).toBe(1);
  });

  it('error のとき既に閉じていれば、閉じずに1回だけ通知する', () => {
    const port = new FakeSerialPort();
    port.isOpen = false;
    const opened = wrapPort(port as unknown as SerialPort);
    let lost = 0;
    opened.onClose(() => {
      lost++;
    });
    port.emit('error', new Error('disconnected'));
    expect(port.closeCalls).toBe(0);
    expect(lost).toBe(1);
    port.emit('error', new Error('again'));
    expect(lost).toBe(1);
  });
});

describe('createLinuxPortProvider', () => {
  let dir: string | null = null;

  afterEach(async () => {
    if (dir) await rm(dir, { recursive: true, force: true });
    dir = null;
  });

  it('ディレクトリがなければ list は []', async () => {
    const missing = join(tmpdir(), `time-grapher-missing-${process.pid}-${Date.now()}`);
    const provider = createLinuxPortProvider(missing);
    expect(await provider.list()).toEqual([]);
  });

  it('一時フォルダの2項目を絶対パスで返す', async () => {
    dir = await mkdtemp(join(tmpdir(), 'time-grapher-ports-'));
    await writeFile(join(dir, 'a'), '');
    await writeFile(join(dir, 'b'), '');
    const provider = createLinuxPortProvider(dir);
    const paths = await provider.list();
    expect(paths).toHaveLength(2);
    expect(paths.every((p) => isAbsolute(p))).toBe(true);
    expect(paths).toEqual(expect.arrayContaining([join(dir, 'a'), join(dir, 'b')]));
  });
});
