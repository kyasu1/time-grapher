import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest';
import {
  DeviceManager,
  type DeviceEvents,
  type OpenedPort,
  type PortProvider,
} from '../src/device';

class FakePort implements OpenedPort {
  closed = false;
  private dataCb: ((bytes: Uint8Array) => void) | null = null;
  private closeCb: (() => void) | null = null;

  onData(cb: (bytes: Uint8Array) => void): void {
    this.dataCb = cb;
  }

  onClose(cb: () => void): void {
    this.closeCb = cb;
  }

  async close(): Promise<void> {
    this.closed = true;
  }

  emitData(bytes: Uint8Array): void {
    this.dataCb?.(bytes);
  }

  emitClose(): void {
    this.closeCb?.();
  }
}

class FakeProvider implements PortProvider {
  paths: string[] = [];
  openPaths: string[] = [];
  ports: FakePort[] = [];
  listCalls = 0;
  openError: Error | null = null;
  private pendingOpen: { path: string; resolve: (port: FakePort) => void } | null = null;

  async list(): Promise<string[]> {
    this.listCalls++;
    return [...this.paths];
  }

  async open(path: string): Promise<OpenedPort> {
    this.openPaths.push(path);
    if (this.openError) throw this.openError;
    const port = new FakePort();
    this.ports.push(port);
    return port;
  }

  deferOpen(path: string): Promise<OpenedPort> {
    this.openPaths.push(path);
    return new Promise<OpenedPort>((resolve) => {
      this.pendingOpen = {
        path,
        resolve: (port) => {
          this.ports.push(port);
          resolve(port);
        },
      };
    });
  }

  resolveDeferredOpen(): FakePort {
    if (!this.pendingOpen) throw new Error('no pending open');
    const port = new FakePort();
    this.pendingOpen.resolve(port);
    this.pendingOpen = null;
    return port;
  }
}

class RecordingEvents implements DeviceEvents {
  log: string[] = [];
  data: Uint8Array[] = [];
  states: string[] = [];

  onOpened(): void {
    this.log.push('opened');
  }

  onData(bytes: Uint8Array): void {
    this.data.push(bytes);
    this.log.push('data');
  }

  onLost(): void {
    this.log.push('lost');
  }

  onState(state: string): void {
    this.states.push(state);
    this.log.push(`state:${state}`);
  }
}

function makeManager(
  provider: PortProvider,
  events: DeviceEvents,
  options?: { serialPath?: string; retryMs?: number },
): DeviceManager {
  return new DeviceManager(provider, events, options);
}

describe('DeviceManager', () => {
  beforeEach(() => {
    vi.useFakeTimers();
  });

  afterEach(() => {
    vi.useRealTimers();
  });

  it('0個なら missing、2秒後に1個見つかれば ready', async () => {
    const provider = new FakeProvider();
    const events = new RecordingEvents();
    const dm = makeManager(provider, events, { retryMs: 2000 });
    expect(dm.state).toBe('missing');
    dm.start();
    await vi.advanceTimersByTimeAsync(0);
    expect(dm.state).toBe('missing');
    expect(events.states).toEqual([]);

    provider.paths = ['/dev/p1'];
    await vi.advanceTimersByTimeAsync(2000);
    expect(dm.state).toBe('ready');
    expect(provider.openPaths).toEqual(['/dev/p1']);
    expect(events.log).toEqual(['opened', 'state:ready']);

    await dm.stop();
  });

  it('2個なら ambiguous で、open を呼ばない', async () => {
    const provider = new FakeProvider();
    provider.paths = ['/dev/p1', '/dev/p2'];
    const events = new RecordingEvents();
    const dm = makeManager(provider, events);
    dm.start();
    await vi.advanceTimersByTimeAsync(0);
    expect(dm.state).toBe('ambiguous');
    expect(provider.openPaths).toEqual([]);
    expect(events.states).toEqual(['ambiguous']);

    await dm.stop();
  });

  it('serialPath があれば list を使わず、そのパスを開く', async () => {
    const provider = new FakeProvider();
    provider.paths = ['/dev/other'];
    const events = new RecordingEvents();
    const dm = makeManager(provider, events, { serialPath: '/dev/ttyUSB0' });
    dm.start();
    await vi.advanceTimersByTimeAsync(0);
    expect(provider.listCalls).toBe(0);
    expect(provider.openPaths).toEqual(['/dev/ttyUSB0']);
    expect(dm.state).toBe('ready');

    await dm.stop();
  });

  it('open が失敗したら error になり、2秒後に再試行する', async () => {
    const provider = new FakeProvider();
    provider.paths = ['/dev/p1'];
    provider.openError = new Error('open failed');
    const events = new RecordingEvents();
    const dm = makeManager(provider, events, { retryMs: 2000 });
    dm.start();
    await vi.advanceTimersByTimeAsync(0);
    expect(dm.state).toBe('error');
    expect(events.log).toEqual(['state:error']);

    provider.openError = null;
    await vi.advanceTimersByTimeAsync(2000);
    expect(dm.state).toBe('ready');
    expect(provider.openPaths).toEqual(['/dev/p1', '/dev/p1']);
    expect(events.log).toEqual(['state:error', 'opened', 'state:ready']);

    await dm.stop();
  });

  it('閉じられたら onLost の後に再検出し、挿し直すと ready に戻る', async () => {
    const provider = new FakeProvider();
    provider.paths = ['/dev/p1'];
    const events = new RecordingEvents();
    const dm = makeManager(provider, events, { retryMs: 2000 });
    dm.start();
    await vi.advanceTimersByTimeAsync(0);
    expect(dm.state).toBe('ready');
    const first = provider.ports[0];

    provider.paths = [];
    first.emitClose();
    await vi.advanceTimersByTimeAsync(0);
    expect(events.log).toEqual(['opened', 'state:ready', 'lost', 'state:missing']);
    expect(dm.state).toBe('missing');

    provider.paths = ['/dev/p1'];
    await vi.advanceTimersByTimeAsync(2000);
    expect(dm.state).toBe('ready');
    expect(provider.openPaths).toEqual(['/dev/p1', '/dev/p1']);
    expect(events.log).toEqual([
      'opened',
      'state:ready',
      'lost',
      'state:missing',
      'opened',
      'state:ready',
    ]);

    await dm.stop();
  });

  it('stop の後は再試行しない', async () => {
    const provider = new FakeProvider();
    const events = new RecordingEvents();
    const dm = makeManager(provider, events, { retryMs: 2000 });
    dm.start();
    await vi.advanceTimersByTimeAsync(0);
    expect(dm.state).toBe('missing');
    await dm.stop();

    provider.paths = ['/dev/p1'];
    await vi.advanceTimersByTimeAsync(10000);
    expect(dm.state).toBe('missing');
    expect(provider.openPaths).toEqual([]);
  });

  it('open の途中で stop しても、開いたポートを閉じる', async () => {
    const provider = new FakeProvider();
    provider.list = async () => ['/dev/p1'];
    provider.open = (path: string) => provider.deferOpen(path);
    const events = new RecordingEvents();
    const dm = makeManager(provider, events, { retryMs: 2000 });
    dm.start();
    await vi.advanceTimersByTimeAsync(0);
    expect(provider.openPaths).toEqual(['/dev/p1']);

    const stopping = dm.stop();
    const port = provider.resolveDeferredOpen();
    await stopping;
    expect(port.closed).toBe(true);
    expect(events.log).toEqual([]);
  });

  it('同じ状態が続いても onState は1回だけ', async () => {
    const provider = new FakeProvider();
    provider.paths = ['/dev/p1'];
    provider.openError = new Error('open failed');
    const events = new RecordingEvents();
    const dm = makeManager(provider, events, { retryMs: 2000 });
    dm.start();
    await vi.advanceTimersByTimeAsync(0);
    await vi.advanceTimersByTimeAsync(2000);
    await vi.advanceTimersByTimeAsync(2000);
    expect(dm.state).toBe('error');
    expect(events.states).toEqual(['error']);

    await dm.stop();
  });

  it('データをそのまま通知する', async () => {
    const provider = new FakeProvider();
    provider.paths = ['/dev/p1'];
    const events = new RecordingEvents();
    const dm = makeManager(provider, events);
    dm.start();
    await vi.advanceTimersByTimeAsync(0);
    const bytes = Uint8Array.from([1, 2, 3]);
    provider.ports[0].emitData(bytes);
    expect(events.data).toEqual([bytes]);
    expect(events.log).toEqual(['opened', 'state:ready', 'data']);

    await dm.stop();
  });
});
