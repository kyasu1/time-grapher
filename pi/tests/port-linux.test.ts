import { describe, it, expect, afterEach } from 'vitest';
import { mkdtemp, writeFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, isAbsolute } from 'node:path';
import { SERIAL_OPTIONS, createLinuxPortProvider } from '../src/port-linux';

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
