import { afterEach, describe, expect, it, vi } from 'vitest';
import { Capture } from '../src/capture';
import { Serial, type SerialCallbacks } from '../src/serial';

type Pending = {
  resolve: (value: { done: boolean; value?: Uint8Array }) => void;
  reject: (reason: unknown) => void;
};

class FakeReader {
  private pending: Pending | null = null;
  private queue: Array<Uint8Array | Error | 'done'> = [];

  constructor(
    private log: string[],
    private name = 'reader',
  ) {}

  read(): Promise<{ done: boolean; value?: Uint8Array }> {
    if (this.queue.length > 0) {
      const item = this.queue.shift()!;
      if (item instanceof Error) return Promise.reject(item);
      if (item === 'done') return Promise.resolve({ done: true });
      return Promise.resolve({ done: false, value: item });
    }
    return new Promise((resolve, reject) => {
      this.pending = { resolve, reject };
    });
  }

  push(item: Uint8Array | Error | 'done'): void {
    if (this.pending) {
      const p = this.pending;
      this.pending = null;
      if (item instanceof Error) p.reject(item);
      else if (item === 'done') p.resolve({ done: true });
      else p.resolve({ done: false, value: item });
    } else {
      this.queue.push(item);
    }
  }

  async cancel(): Promise<void> {
    this.log.push('cancel');
    if (this.pending) {
      const p = this.pending;
      this.pending = null;
      p.resolve({ done: true });
    }
  }

  releaseLock(): void {
    this.log.push('releaseLock');
  }
}

class FakeReadable {
  private readers: FakeReader[] = [];

  constructor(private log: string[]) {}

  getReader(): FakeReader {
    this.log.push('getReader');
    const reader = new FakeReader(this.log);
    this.readers.push(reader);
    return reader;
  }

  current(): FakeReader | undefined {
    return this.readers[this.readers.length - 1];
  }
}

class FakePort {
  log: string[] = [];
  readable: FakeReadable | null;
  openCalls: unknown[] = [];
  signalCalls: unknown[] = [];
  closeCount = 0;
  rejectOpen: Error | null = null;
  rejectSignals: Error | null = null;
  ondisconnect: (() => void) | null = null;

  constructor() {
    this.readable = new FakeReadable(this.log);
  }

  async open(options: unknown): Promise<void> {
    this.log.push('open');
    this.openCalls.push(options);
    if (this.rejectOpen) {
      const e = this.rejectOpen;
      this.rejectOpen = null;
      throw e;
    }
  }

  async setSignals(signals: unknown): Promise<void> {
    this.log.push('setSignals');
    this.signalCalls.push(signals);
    if (this.rejectSignals) {
      const e = this.rejectSignals;
      this.rejectSignals = null;
      throw e;
    }
  }

  async close(): Promise<void> {
    this.log.push('close');
    this.closeCount++;
  }

  currentReader(): FakeReader | undefined {
    return this.readable?.current();
  }

  push(bytes: Uint8Array): void {
    this.readable?.current()?.push(bytes);
  }

  fail(name: string): void {
    const error = new Error(name);
    error.name = name;
    this.readable?.current()?.push(error);
  }
}

function setup(): {
  serial: Serial;
  capture: Capture;
  port: FakePort;
  events: Array<Record<string, unknown>>;
  requestPort: ReturnType<typeof vi.fn>;
} {
  const port = new FakePort();
  const capture = new Capture();
  const events: Array<Record<string, unknown>> = [];
  const cb: SerialCallbacks = {
    onConnection: (state, reason) => events.push({ type: 'connection', state, reason }),
    onBytes: (bytes) => events.push({ type: 'bytes', bytes }),
    onWarning: (code) => events.push({ type: 'warning', code }),
    onError: (code) => events.push({ type: 'error', code }),
    onCapture: (bytes, full) => events.push({ type: 'capture', bytes, full }),
  };
  const requestPort = vi.fn(async () => port as unknown as SerialPort);
  vi.stubGlobal('navigator', {
    serial: {
      requestPort,
      getPorts: vi.fn(async () => [port as unknown as SerialPort]),
    },
  });
  return { serial: new Serial(capture, cb), capture, port, events, requestPort };
}

const tick = (): Promise<void> => new Promise((r) => setTimeout(r, 10));

afterEach(() => {
  vi.unstubAllGlobals();
});

describe('Serial', () => {
  it('開くときの設定値と DTR/RTS を設定する', async () => {
    const { serial, port, events } = setup();
    await serial.connect('request');
    expect(port.openCalls).toEqual([
      {
        baudRate: 9600,
        dataBits: 8,
        stopBits: 2,
        parity: 'none',
        flowControl: 'none',
        bufferSize: 4096,
      },
    ]);
    expect(port.signalCalls).toEqual([{ dataTerminalReady: true, requestToSend: false }]);
    expect(
      events.filter((e) => e.type === 'connection').map((e) => e.state),
    ).toEqual(['connecting', 'connected']);
  });

  it('切断は停止→cancel→releaseLock→ループ終了→close の順で、二重呼び出しも安全', async () => {
    const { serial, port, events } = setup();
    await serial.connect('request');
    await tick();
    const p1 = serial.disconnect();
    const p2 = serial.disconnect();
    await Promise.all([p1, p2]);
    const order = port.log.filter((x) => ['cancel', 'releaseLock', 'close'].includes(x));
    expect(order).toEqual(['cancel', 'releaseLock', 'close']);
    expect(port.closeCount).toBe(1);
    const connectionStates = events.filter((e) => e.type === 'connection').map((e) => e.state);
    expect(connectionStates).toEqual(['connecting', 'connected', 'disconnecting', 'disconnected']);
  });

  it('ケーブル切断イベントで disconnected になる', async () => {
    const { serial, port, events } = setup();
    await serial.connect('request');
    await tick();
    port.ondisconnect?.();
    await tick();
    await tick();
    expect(events.filter((e) => e.type === 'error').map((e) => e.code)).toContain('port-lost');
    expect(
      events.filter((e) => e.type === 'connection').map((e) => e.state),
    ).toContain('disconnected');
    expect(port.closeCount).toBe(1);
  });

  it('読み取りが NetworkError で終了しても disconnected になる', async () => {
    const { serial, port, events } = setup();
    await serial.connect('request');
    await tick();
    port.fail('NetworkError');
    await tick();
    await tick();
    expect(
      events.filter((e) => e.type === 'connection').map((e) => e.state),
    ).toContain('disconnected');
    expect(port.closeCount).toBe(1);
  });

  it('開けなかった後に再接続できる', async () => {
    const { serial, port, events, requestPort } = setup();
    port.rejectOpen = new Error('busy');
    await serial.connect('request');
    await tick();
    expect(events.filter((e) => e.type === 'error').map((e) => e.code)).toContain(
      'port-open-failed',
    );
    expect(
      events.filter((e) => e.type === 'connection').map((e) => e.state),
    ).toContain('disconnected');

    const nextPort = new FakePort();
    requestPort.mockImplementation(async () => nextPort as unknown as SerialPort);
    await serial.connect('request');
    await tick();
    expect(
      events.filter((e) => e.type === 'connection').map((e) => e.state),
    ).toContain('connected');
    expect(nextPort.openCalls).toHaveLength(1);
  });

  it('ポート選択のキャンセルはエラーにしない', async () => {
    const { serial, events, requestPort } = setup();
    const cancel = new Error('cancelled');
    cancel.name = 'NotFoundError';
    requestPort.mockRejectedValueOnce(cancel);
    await serial.connect('request');
    expect(events.filter((e) => e.type === 'error')).toHaveLength(0);
    expect(
      events.filter((e) => e.type === 'connection').map((e) => e.state),
    ).toEqual(['disconnected']);
  });

  it('続行可能なエラーの後はリーダーを取り直して読み続ける', async () => {
    const { serial, port, events, capture } = setup();
    await serial.connect('request');
    await tick();
    const first = port.currentReader();
    port.fail('BufferOverrunError');
    await tick();
    const second = port.currentReader();
    expect(second).not.toBe(first);
    expect(events.filter((e) => e.type === 'warning').map((e) => e.code)).toContain(
      'serial-error',
    );
    port.push(new Uint8Array([1, 2, 3]));
    await tick();
    expect(events.filter((e) => e.type === 'bytes').at(-1)?.bytes).toEqual([1, 2, 3]);
    expect(capture.size()).toEqual({ bytes: 3, full: false });
    expect(
      events.filter((e) => e.type === 'connection').map((e) => e.state),
    ).not.toContain('disconnected');
  });

  it('制御信号の設定失敗は警告だけで受信を続ける', async () => {
    const { serial, port, events } = setup();
    port.rejectSignals = new Error('signals');
    await serial.connect('request');
    await tick();
    expect(events.filter((e) => e.type === 'warning').map((e) => e.code)).toContain(
      'signals-failed',
    );
    expect(
      events.filter((e) => e.type === 'connection').map((e) => e.state),
    ).toContain('connected');
    port.push(new Uint8Array([9, 8]));
    await tick();
    expect(events.filter((e) => e.type === 'bytes').at(-1)?.bytes).toEqual([9, 8]);
  });

  it('取得したポートがない granted 接続はそのまま切断状態', async () => {
    const { serial, events } = setup();
    const stub = navigator as unknown as {
      serial: { getPorts: ReturnType<typeof vi.fn> };
    };
    stub.serial.getPorts.mockResolvedValueOnce([]);
    await serial.connect('granted');
    expect(
      events.filter((e) => e.type === 'connection').map((e) => e.state),
    ).toEqual(['disconnected']);
  });
});
