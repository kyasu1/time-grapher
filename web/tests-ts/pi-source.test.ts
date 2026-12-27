import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest';
import { Capture, MAX_CAPTURE_BYTES } from '../src/capture';
import { PiSource, type PiCallbacks, type PiConnectionState } from '../src/pi-source';

function b64(bytes: number[]): string {
  let binary = '';
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary);
}

class FakeSocket {
  readonly url: string;
  sent: string[] = [];
  readyState = 0;
  closedByClient = false;
  onopen: ((ev?: unknown) => void) | null = null;
  onmessage: ((ev: { data: string }) => void) | null = null;
  onclose: ((ev?: unknown) => void) | null = null;
  onerror: ((ev?: unknown) => void) | null = null;

  constructor(url: string) {
    this.url = url;
  }

  send(data: string): void {
    this.sent.push(data);
  }

  close(): void {
    this.closedByClient = true;
    this.readyState = 3;
  }

  open(): void {
    this.readyState = 1;
    this.onopen?.();
  }

  message(message: unknown): void {
    this.onmessage?.({ data: typeof message === 'string' ? message : JSON.stringify(message) });
  }

  serverClose(): void {
    this.readyState = 3;
    this.onclose?.();
  }

  error(): void {
    this.onerror?.();
  }
}

interface Harness {
  source: PiSource;
  sockets: FakeSocket[];
  capture: Capture;
  connections: [PiConnectionState, string | null][];
  errors: string[];
  bytes: [number[], number][];
  clocks: [number, number | null][];
  captures: [number, boolean][];
  captureAtBytes: number[][];
}

function makeHarness(): Harness {
  const sockets: FakeSocket[] = [];
  const capture = new Capture();
  const connections: [PiConnectionState, string | null][] = [];
  const errors: string[] = [];
  const bytes: [number[], number][] = [];
  const clocks: [number, number | null][] = [];
  const captures: [number, boolean][] = [];
  const captureAtBytes: number[][] = [];
  const cb: PiCallbacks = {
    onConnection: (state, reason) => connections.push([state, reason]),
    onBytes: (data, at) => {
      bytes.push([data, at]);
      captureAtBytes.push(Array.from(capture.bytes()));
    },
    onClock: (now, lastMeasurement) => clocks.push([now, lastMeasurement]),
    onError: (code) => errors.push(code),
    onCapture: (size, full) => captures.push([size, full]),
  };
  const source = new PiSource(capture, cb, (url) => {
    const socket = new FakeSocket(url);
    sockets.push(socket);
    return socket as unknown as WebSocket;
  });
  return {
    source,
    sockets,
    capture,
    connections,
    errors,
    bytes,
    clocks,
    captures,
    captureAtBytes,
  };
}

function openInitial(h: Harness, hello: Record<string, unknown> = {}): FakeSocket {
  h.source.connect('timegrapher.local');
  const socket = h.sockets[0];
  socket.open();
  socket.message({
    type: 'hello',
    protocol: 1,
    resume: 'new',
    session: 's1',
    offset: 0,
    device: 'ready',
    now: 10,
    ...hello,
  });
  return socket;
}

describe('PiSource', () => {
  beforeEach(() => {
    vi.useFakeTimers();
    vi.setSystemTime(new Date(0));
  });

  afterEach(() => {
    vi.useRealTimers();
  });

  it('最初の open は session null、offset 0。hello(new, ready) で connected', () => {
    const h = makeHarness();
    h.source.connect('timegrapher.local');
    expect(h.sockets).toHaveLength(1);
    expect(h.sockets[0].url).toBe('ws://timegrapher.local/ws');
    expect(h.connections).toEqual([['connecting', null]]);

    const socket = h.sockets[0];
    socket.open();
    expect(socket.sent).toHaveLength(1);
    expect(JSON.parse(socket.sent[0])).toEqual({
      type: 'open',
      protocol: 1,
      session: null,
      offset: 0,
    });

    socket.message({
      type: 'hello',
      protocol: 1,
      resume: 'new',
      session: 's1',
      offset: 0,
      device: 'ready',
      now: 10,
    });
    expect(h.connections).toEqual([
      ['connecting', null],
      ['connected', null],
    ]);
    expect(h.errors).toEqual([]);
  });

  it('5秒以内に hello が来なければ pi-unreachable で disconnected。自動で再試行しない', () => {
    const h = makeHarness();
    h.source.connect('timegrapher.local');
    const socket = h.sockets[0];
    socket.open();

    vi.advanceTimersByTime(4999);
    expect(h.errors).toEqual([]);
    expect(h.connections).toEqual([['connecting', null]]);

    vi.advanceTimersByTime(1);
    expect(h.errors).toEqual(['pi-unreachable']);
    expect(h.connections).toEqual([
      ['connecting', null],
      ['disconnected', 'pi-unreachable'],
    ]);
    expect(socket.closedByClient).toBe(true);

    vi.advanceTimersByTime(10000);
    expect(h.sockets).toHaveLength(1);
  });

  it('最初の接続に失敗すると pi-unreachable で disconnected', () => {
    const h = makeHarness();
    h.source.connect('timegrapher.local');
    h.sockets[0].error();
    expect(h.errors).toEqual(['pi-unreachable']);
    expect(h.connections).toEqual([
      ['connecting', null],
      ['disconnected', 'pi-unreachable'],
    ]);
    vi.advanceTimersByTime(10000);
    expect(h.sockets).toHaveLength(1);
  });

  it.each([
    ['missing', 'pi-device-missing'],
    ['ambiguous', 'pi-device-ambiguous'],
    ['error', 'pi-device-error'],
  ])('hello の device が %s なら %s', (device, code) => {
    const h = makeHarness();
    h.source.connect('timegrapher.local');
    const socket = h.sockets[0];
    socket.open();
    socket.message({
      type: 'hello',
      protocol: 1,
      resume: 'new',
      session: 's1',
      offset: 0,
      device,
      now: 10,
    });
    expect(h.errors).toEqual([code]);
    expect(h.connections).toEqual([
      ['connecting', null],
      ['disconnected', code],
    ]);
    expect(h.bytes).toEqual([]);
    expect(h.capture.size()).toEqual({ bytes: 0, full: false });
  });

  it('接続後の unplug は port-lost', () => {
    const h = makeHarness();
    const socket = openInitial(h);
    socket.message({ type: 'device', state: 'missing', session: 's1', now: 200 });
    expect(h.errors).toEqual(['port-lost']);
    expect(h.connections).toEqual([
      ['connecting', null],
      ['connected', null],
      ['disconnected', 'port-lost'],
    ]);
  });

  it('data は capture に加えてから onBytes(bytes, at)、clock は onClock', () => {
    const h = makeHarness();
    const socket = openInitial(h);
    socket.message({ type: 'data', offset: 0, at: 123, b64: b64([1, 2, 3]) });
    expect(h.bytes).toEqual([[[1, 2, 3], 123]]);
    expect(h.captureAtBytes).toEqual([[1, 2, 3]]);
    expect(Array.from(h.capture.bytes())).toEqual([1, 2, 3]);
    expect(h.captures).toEqual([[3, false]]);

    socket.message({ type: 'clock', now: 456 });
    expect(h.clocks).toEqual([[456, null]]);
  });

  it('切れたら reconnecting。1、2、5、5秒の間隔で試し、session と次の offset を送る', () => {
    const h = makeHarness();
    const socket = openInitial(h);
    socket.message({ type: 'data', offset: 0, at: 100, b64: b64([1, 2]) });
    socket.serverClose();
    expect(h.connections).toEqual([
      ['connecting', null],
      ['connected', null],
      ['reconnecting', null],
    ]);
    expect(h.sockets).toHaveLength(1);

    vi.advanceTimersByTime(999);
    expect(h.sockets).toHaveLength(1);
    vi.advanceTimersByTime(1);
    expect(h.sockets).toHaveLength(2);
    h.sockets[1].open();
    expect(JSON.parse(h.sockets[1].sent[0])).toEqual({
      type: 'open',
      protocol: 1,
      session: 's1',
      offset: 2,
    });
    h.sockets[1].error();

    vi.advanceTimersByTime(1999);
    expect(h.sockets).toHaveLength(2);
    vi.advanceTimersByTime(1);
    expect(h.sockets).toHaveLength(3);
    h.sockets[2].open();
    expect(JSON.parse(h.sockets[2].sent[0])).toEqual({
      type: 'open',
      protocol: 1,
      session: 's1',
      offset: 2,
    });
    h.sockets[2].error();

    vi.advanceTimersByTime(4999);
    expect(h.sockets).toHaveLength(3);
    vi.advanceTimersByTime(1);
    expect(h.sockets).toHaveLength(4);
    h.sockets[3].open();
    h.sockets[3].error();

    vi.advanceTimersByTime(4999);
    expect(h.sockets).toHaveLength(4);
    vi.advanceTimersByTime(1);
    expect(h.sockets).toHaveLength(5);
  });

  it('5秒間何も届かなければ reconnecting。閉じる通知が来なくても進む', () => {
    const h = makeHarness();
    const socket = openInitial(h);
    vi.advanceTimersByTime(4999);
    expect(h.connections).toEqual([
      ['connecting', null],
      ['connected', null],
    ]);
    vi.advanceTimersByTime(1);
    expect(h.connections).toEqual([
      ['connecting', null],
      ['connected', null],
      ['reconnecting', null],
    ]);
    expect(socket.closedByClient).toBe(true);

    vi.advanceTimersByTime(1000);
    expect(h.sockets).toHaveLength(2);
  });

  it('復帰直後の checkNow は、最後の受信から5秒を超えていれば待たずに再接続する。待ち時間の途中でも、すぐに試す', () => {
    const h = makeHarness();
    const socket = openInitial(h);
    vi.setSystemTime(new Date(6000));
    h.source.checkNow();
    expect(h.connections).toEqual([
      ['connecting', null],
      ['connected', null],
      ['reconnecting', null],
    ]);
    expect(h.sockets).toHaveLength(2);
    expect(socket.closedByClient).toBe(true);

    vi.setSystemTime(new Date(0));
    const h2 = makeHarness();
    const socket2 = openInitial(h2);
    socket2.serverClose();
    expect(h2.sockets).toHaveLength(1);
    vi.setSystemTime(new Date(6000));
    h2.source.checkNow();
    expect(h2.sockets).toHaveLength(2);
    vi.advanceTimersByTime(1000);
    expect(h2.sockets).toHaveLength(2);
  });

  it('resume ok で connected に戻り、続きの data を重複なく渡す。次に切れたときの間隔は1秒からやり直す', () => {
    const h = makeHarness();
    const s1 = openInitial(h);
    s1.message({ type: 'data', offset: 0, at: 100, b64: b64([1, 2]) });
    s1.serverClose();
    vi.advanceTimersByTime(1000);
    const s2 = h.sockets[1];
    s2.open();
    expect(JSON.parse(s2.sent[0])).toEqual({
      type: 'open',
      protocol: 1,
      session: 's1',
      offset: 2,
    });
    s2.message({
      type: 'hello',
      protocol: 1,
      resume: 'ok',
      session: 's1',
      offset: 2,
      device: 'ready',
      now: 500,
    });
    expect(h.connections).toEqual([
      ['connecting', null],
      ['connected', null],
      ['reconnecting', null],
      ['connected', null],
    ]);
    s2.message({ type: 'data', offset: 2, at: 600, b64: b64([3, 4]) });
    expect(h.bytes).toEqual([
      [[1, 2], 100],
      [[3, 4], 600],
    ]);
    expect(Array.from(h.capture.bytes())).toEqual([1, 2, 3, 4]);

    s2.serverClose();
    vi.advanceTimersByTime(999);
    expect(h.sockets).toHaveLength(2);
    vi.advanceTimersByTime(1);
    expect(h.sockets).toHaveLength(3);
  });

  it('resume gap と offset の不一致は pi-gap。その data を capture にも onBytes にも渡さない', () => {
    const h = makeHarness();
    const s1 = openInitial(h);
    s1.message({ type: 'data', offset: 0, at: 100, b64: b64([1, 2]) });
    s1.serverClose();
    vi.advanceTimersByTime(1000);
    const s2 = h.sockets[1];
    s2.open();
    s2.message({
      type: 'hello',
      protocol: 1,
      resume: 'gap',
      session: 's1',
      offset: 2,
      device: 'ready',
      now: 500,
    });
    expect(h.errors).toEqual(['pi-gap']);
    expect(h.connections).toEqual([
      ['connecting', null],
      ['connected', null],
      ['reconnecting', null],
      ['disconnected', 'pi-gap'],
    ]);
    expect(h.bytes).toEqual([[[1, 2], 100]]);

    const h2 = makeHarness();
    const t1 = openInitial(h2);
    t1.serverClose();
    vi.advanceTimersByTime(1000);
    const t2 = h2.sockets[1];
    t2.open();
    t2.message({
      type: 'hello',
      protocol: 1,
      resume: 'ok',
      session: 's1',
      offset: 5,
      device: 'ready',
      now: 500,
    });
    expect(h2.errors).toEqual(['pi-gap']);
    t2.message({ type: 'data', offset: 0, at: 600, b64: b64([9]) });
    expect(h2.bytes).toEqual([]);
    expect(h2.capture.size().bytes).toBe(0);

    const h3 = makeHarness();
    const u = openInitial(h3);
    u.message({ type: 'data', offset: 1, at: 100, b64: b64([9, 9]) });
    expect(h3.errors).toEqual(['pi-gap']);
    expect(h3.bytes).toEqual([]);
    expect(h3.capture.size().bytes).toBe(0);
    expect(h3.connections).toEqual([
      ['connecting', null],
      ['connected', null],
      ['disconnected', 'pi-gap'],
    ]);
  });

  it('resume ok、残りの data、device missing の順なら、data をすべて渡してから port-lost', () => {
    const h = makeHarness();
    const s1 = openInitial(h);
    s1.message({ type: 'data', offset: 0, at: 100, b64: b64([1, 2]) });
    s1.serverClose();
    vi.advanceTimersByTime(1000);
    const s2 = h.sockets[1];
    s2.open();
    s2.message({
      type: 'hello',
      protocol: 1,
      resume: 'ok',
      session: 's1',
      offset: 2,
      device: 'missing',
      now: 500,
    });
    expect(h.connections).toEqual([
      ['connecting', null],
      ['connected', null],
      ['reconnecting', null],
      ['connected', null],
    ]);
    s2.message({ type: 'data', offset: 2, at: 600, b64: b64([3, 4]) });
    s2.message({ type: 'device', state: 'missing', session: 's1', now: 700 });
    expect(h.bytes).toEqual([
      [[1, 2], 100],
      [[3, 4], 600],
    ]);
    expect(Array.from(h.capture.bytes())).toEqual([1, 2, 3, 4]);
    expect(h.errors).toEqual(['port-lost']);
    expect(h.connections).toEqual([
      ['connecting', null],
      ['connected', null],
      ['reconnecting', null],
      ['connected', null],
      ['disconnected', 'port-lost'],
    ]);
  });

  it('connecting または reconnecting 中に disconnect すると、古いソケットの open、message、close が後から来ても何も起きない', () => {
    const h1 = makeHarness();
    h1.source.connect('timegrapher.local');
    const s1 = h1.sockets[0];
    h1.source.disconnect();
    s1.open();
    s1.message({
      type: 'hello',
      protocol: 1,
      resume: 'new',
      session: 's1',
      offset: 0,
      device: 'ready',
      now: 10,
    });
    s1.serverClose();
    expect(h1.connections).toEqual([
      ['connecting', null],
      ['disconnected', null],
    ]);
    expect(h1.errors).toEqual([]);
    expect(h1.bytes).toEqual([]);

    const h2 = makeHarness();
    const s2 = openInitial(h2);
    s2.serverClose();
    expect(h2.connections).toEqual([
      ['connecting', null],
      ['connected', null],
      ['reconnecting', null],
    ]);
    h2.source.disconnect();
    expect(h2.connections).toEqual([
      ['connecting', null],
      ['connected', null],
      ['reconnecting', null],
      ['disconnected', null],
    ]);
    vi.advanceTimersByTime(10000);
    expect(h2.sockets).toHaveLength(1);
    s2.open();
    s2.message({ type: 'data', offset: 0, at: 1, b64: b64([1]) });
    s2.serverClose();
    expect(h2.bytes).toEqual([]);
    expect(h2.errors).toEqual([]);
    expect(h2.connections).toEqual([
      ['connecting', null],
      ['connected', null],
      ['reconnecting', null],
      ['disconnected', null],
    ]);
  });

  it('connect を続けて2回呼んでもソケットは1つ', () => {
    const h = makeHarness();
    h.source.connect('timegrapher.local');
    h.source.connect('timegrapher.local');
    expect(h.sockets).toHaveLength(1);
  });

  it('onopen も onclose も来ないソケットでも、5秒で最初は pi-unreachable、再接続中は次の試行へ進む', () => {
    const h = makeHarness();
    h.source.connect('timegrapher.local');
    const socket = h.sockets[0];
    vi.advanceTimersByTime(4999);
    expect(h.errors).toEqual([]);
    expect(h.connections).toEqual([['connecting', null]]);
    vi.advanceTimersByTime(1);
    expect(h.errors).toEqual(['pi-unreachable']);
    expect(h.connections).toEqual([
      ['connecting', null],
      ['disconnected', 'pi-unreachable'],
    ]);
    expect(socket.closedByClient).toBe(true);

    const h2 = makeHarness();
    const s1 = openInitial(h2);
    s1.serverClose();
    expect(h2.connections).toEqual([
      ['connecting', null],
      ['connected', null],
      ['reconnecting', null],
    ]);
    vi.advanceTimersByTime(1000);
    expect(h2.sockets).toHaveLength(2);
    const s2 = h2.sockets[1];
    vi.advanceTimersByTime(4999);
    expect(h2.sockets).toHaveLength(2);
    expect(s2.closedByClient).toBe(false);
    vi.advanceTimersByTime(1);
    expect(s2.closedByClient).toBe(true);
    expect(h2.sockets).toHaveLength(2);
    vi.advanceTimersByTime(1999);
    expect(h2.sockets).toHaveLength(2);
    vi.advanceTimersByTime(1);
    expect(h2.sockets).toHaveLength(3);
    expect(h2.errors).toEqual([]);
  });

  it('checkNow を続けて呼んでも、古いソケットを閉じてから新しいソケットを作る', () => {
    const h = makeHarness();
    const s1 = openInitial(h);
    s1.serverClose();
    vi.advanceTimersByTime(1000);
    expect(h.sockets).toHaveLength(2);
    const s2 = h.sockets[1];
    vi.setSystemTime(new Date(7000));
    h.source.checkNow();
    expect(s2.closedByClient).toBe(true);
    expect(h.sockets).toHaveLength(3);
    const s3 = h.sockets[2];
    h.source.checkNow();
    expect(s3.closedByClient).toBe(true);
    expect(h.sockets).toHaveLength(4);
    expect(h.sockets[3].closedByClient).toBe(false);
  });

  describe('recover', () => {
    function connectedWithLast(h: Harness, lastMeasurement: number | null): FakeSocket {
      const socket = openInitial(h);
      socket.message({ type: 'data', offset: 0, at: 100, b64: b64([1, 2, 3, 4]) });
      socket.message({ type: 'clock', now: 200, lastMeasurement });
      return socket;
    }

    function reconnectAndHelloOk(h: Harness, socket: FakeSocket, offset: number): void {
      socket.open();
      socket.message({
        type: 'hello',
        protocol: 1,
        resume: 'ok',
        session: 's1',
        offset,
        device: 'ready',
        now: 500,
      });
    }

    it('recover で待たずに同じセッションと最後の測定の位置で開き直す', () => {
      const h = makeHarness();
      const s1 = connectedWithLast(h, 0);
      h.source.recover();
      expect(h.connections[h.connections.length - 1]).toEqual(['reconnecting', null]);
      expect(s1.closedByClient).toBe(true);
      expect(h.sockets).toHaveLength(2);
      const s2 = h.sockets[1];
      s2.open();
      expect(JSON.parse(s2.sent[0])).toEqual({
        type: 'open',
        protocol: 1,
        session: 's1',
        offset: 0,
      });
    });

    it('古いソケットの data は onBytes にも生データにも渡さない', () => {
      const h = makeHarness();
      const s1 = connectedWithLast(h, 0);
      h.source.recover();
      const bytesBefore = h.bytes.length;
      s1.message({ type: 'data', offset: 0, at: 300, b64: b64([9, 9]) });
      s1.serverClose();
      expect(h.bytes).toHaveLength(bytesBefore);
      expect(h.capture.size()).toEqual({ bytes: 0, full: false });
    });

    it('生データを空にして onCapture(0, false) を呼ぶ。上限に達していても同じ', () => {
      const h = makeHarness();
      connectedWithLast(h, 0);
      h.source.recover();
      expect(h.capture.size()).toEqual({ bytes: 0, full: false });
      expect(h.captures[h.captures.length - 1]).toEqual([0, false]);

      const h2 = makeHarness();
      connectedWithLast(h2, 0);
      h2.capture.append(new Uint8Array(MAX_CAPTURE_BYTES));
      expect(h2.capture.size().full).toBe(true);
      h2.source.recover();
      expect(h2.capture.size()).toEqual({ bytes: 0, full: false });
      expect(h2.captures[h2.captures.length - 1]).toEqual([0, false]);
    });

    it('hello(ok) の後の data を onBytes に渡し、生データはその分だけになる', () => {
      const h = makeHarness();
      connectedWithLast(h, 2);
      h.source.recover();
      const s2 = h.sockets[1];
      reconnectAndHelloOk(h, s2, 2);
      expect(h.connections[h.connections.length - 1]).toEqual(['connected', null]);
      s2.message({ type: 'data', offset: 2, at: 600, b64: b64([5, 6]) });
      expect(h.bytes[h.bytes.length - 1]).toEqual([[5, 6], 600]);
      expect(Array.from(h.capture.bytes())).toEqual([5, 6]);
    });

    it('最初の hello が gap なら pi-recover-gone。pi-gap は出さない', () => {
      const h = makeHarness();
      connectedWithLast(h, 0);
      h.source.recover();
      const s2 = h.sockets[1];
      s2.open();
      s2.message({
        type: 'hello',
        protocol: 1,
        resume: 'gap',
        session: 's1',
        offset: 4,
        device: 'ready',
        now: 500,
      });
      expect(h.errors).toEqual(['pi-recover-gone']);
      expect(h.connections[h.connections.length - 1]).toEqual(['disconnected', 'pi-recover-gone']);
    });

    it('つなぎ直しに1回失敗しても1秒後の再試行は同じ位置。そこで gap なら pi-recover-gone', () => {
      const h = makeHarness();
      connectedWithLast(h, 2);
      h.source.recover();
      h.sockets[1].error();
      expect(h.sockets).toHaveLength(2);
      vi.advanceTimersByTime(999);
      expect(h.sockets).toHaveLength(2);
      vi.advanceTimersByTime(1);
      expect(h.sockets).toHaveLength(3);
      const s3 = h.sockets[2];
      s3.open();
      expect(JSON.parse(s3.sent[0])).toEqual({
        type: 'open',
        protocol: 1,
        session: 's1',
        offset: 2,
      });
      s3.message({
        type: 'hello',
        protocol: 1,
        resume: 'gap',
        session: 's1',
        offset: 4,
        device: 'ready',
        now: 500,
      });
      expect(h.errors).toEqual(['pi-recover-gone']);
      expect(h.connections[h.connections.length - 1]).toEqual(['disconnected', 'pi-recover-gone']);
    });

    it('取り戻してつながった後の再接続で gap なら pi-gap', () => {
      const h = makeHarness();
      connectedWithLast(h, 0);
      h.source.recover();
      const s2 = h.sockets[1];
      reconnectAndHelloOk(h, s2, 0);
      s2.serverClose();
      vi.advanceTimersByTime(1000);
      const s3 = h.sockets[2];
      s3.open();
      s3.message({
        type: 'hello',
        protocol: 1,
        resume: 'gap',
        session: 's1',
        offset: 0,
        device: 'ready',
        now: 700,
      });
      expect(h.errors).toEqual(['pi-gap']);
    });

    it('取り戻しの途中で切断し、つなぎ直した後の gap は pi-gap', () => {
      const h = makeHarness();
      connectedWithLast(h, 0);
      h.source.recover();
      h.source.disconnect();
      expect(h.connections[h.connections.length - 1]).toEqual(['disconnected', null]);
      h.source.connect('timegrapher.local');
      const s3 = h.sockets[h.sockets.length - 1];
      s3.open();
      s3.message({
        type: 'hello',
        protocol: 1,
        resume: 'gap',
        session: 's1',
        offset: 0,
        device: 'ready',
        now: 700,
      });
      expect(h.errors).toEqual(['pi-gap']);
    });

    it.each(['disconnected', 'connecting', 'reconnecting'] as const)(
      '%s のときは recover で何も変えない',
      (state) => {
        const h = makeHarness();
        if (state === 'connecting') {
          h.source.connect('timegrapher.local');
        } else if (state === 'reconnecting') {
          connectedWithLast(h, 0);
          h.sockets[0].serverClose();
        }
        const socketsBefore = h.sockets.length;
        const connectionsBefore = h.connections.length;
        const capturesBefore = h.captures.length;
        const captureBefore = Array.from(h.capture.bytes());
        h.source.recover();
        expect(h.sockets).toHaveLength(socketsBefore);
        expect(h.connections).toHaveLength(connectionsBefore);
        expect(h.captures).toHaveLength(capturesBefore);
        expect(Array.from(h.capture.bytes())).toEqual(captureBefore);
      },
    );

    it('connected でも lastMeasurement が null なら何もしない', () => {
      const h = makeHarness();
      connectedWithLast(h, null);
      const socketsBefore = h.sockets.length;
      const connectionsBefore = h.connections.length;
      const capturesBefore = h.captures.length;
      h.source.recover();
      expect(h.sockets).toHaveLength(socketsBefore);
      expect(h.connections).toHaveLength(connectionsBefore);
      expect(h.captures).toHaveLength(capturesBefore);
      expect(Array.from(h.capture.bytes())).toEqual([1, 2, 3, 4]);
    });

    it('再接続の直後は前の lastMeasurement を使わず、次の clock まで何もしない', () => {
      const h = makeHarness();
      const s1 = connectedWithLast(h, 0);
      s1.serverClose();
      vi.advanceTimersByTime(1000);
      const s2 = h.sockets[1];
      reconnectAndHelloOk(h, s2, 4);
      const socketsBefore = h.sockets.length;
      const connectionsBefore = h.connections.length;
      const capturesBefore = h.captures.length;
      h.source.recover();
      expect(h.sockets).toHaveLength(socketsBefore);
      expect(h.connections).toHaveLength(connectionsBefore);
      expect(h.captures).toHaveLength(capturesBefore);
      expect(Array.from(h.capture.bytes())).toEqual([1, 2, 3, 4]);

      s2.message({ type: 'clock', now: 300, lastMeasurement: 0 });
      h.source.recover();
      expect(h.sockets).toHaveLength(socketsBefore + 1);
      expect(h.capture.size()).toEqual({ bytes: 0, full: false });
    });

    it('lastMeasurement のない clock でも onClock(now, null) を呼び、受信は続く', () => {
      const h = makeHarness();
      const socket = openInitial(h);
      socket.message({ type: 'clock', now: 123 });
      socket.message({ type: 'clock', now: 456, lastMeasurement: 436 });
      expect(h.clocks).toEqual([
        [123, null],
        [456, 436],
      ]);
      socket.message({ type: 'data', offset: 0, at: 500, b64: b64([7]) });
      expect(h.bytes).toEqual([[[7], 500]]);
    });
  });
});
