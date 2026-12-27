import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest';
import { WebSocket } from 'ws';
import { mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { readFileSync } from 'node:fs';
import http from 'node:http';
import net from 'node:net';
import { EventEmitter } from 'node:events';
import type { IncomingMessage } from 'node:http';
import type { Duplex } from 'node:stream';
import { startServer, type RunningServer } from '../src/server';
import { isAllowedOrigin, Relay } from '../src/relay';
import { ReceiveLog } from '../src/log';
import { parseServerMessage, type ServerMessage } from '../../web/src/protocol-pi';
import { FakePortProvider } from './fake-port';

class WSClient {
  readonly ws: WebSocket;
  readonly queue: ServerMessage[] = [];
  private waiter: (() => void) | null = null;
  private pendingOpen: string | null = null;
  readonly opened: Promise<void>;
  readonly closed: Promise<void>;

  constructor(url: string, origin: string | undefined = 'http://localhost') {
    this.ws = new WebSocket(url, origin !== undefined ? { origin } : {});
    this.ws.on('message', (data) => {
      const msg = parseServerMessage(data.toString());
      if (msg) this.queue.push(msg);
      const waiter = this.waiter;
      this.waiter = null;
      waiter?.();
    });
    this.opened = new Promise<void>((resolveOpened) => {
      this.ws.on('open', () => {
        resolveOpened();
        if (this.pendingOpen !== null) {
          this.ws.send(this.pendingOpen);
          this.pendingOpen = null;
        }
      });
    });
    this.closed = new Promise<void>((resolveClosed) => {
      this.ws.on('close', () => resolveClosed());
      this.ws.on('error', () => resolveClosed());
    });
  }

  async waitForMessage(timeoutMs = 3000): Promise<void> {
    if (this.queue.length > 0) return;
    await new Promise<void>((resolveWait, reject) => {
      const timer = setTimeout(() => {
        this.waiter = null;
        reject(new Error('timeout waiting for ws message'));
      }, timeoutMs);
      this.waiter = () => {
        clearTimeout(timer);
        resolveWait();
      };
    });
  }

  async next(timeoutMs = 3000): Promise<ServerMessage> {
    await this.waitForMessage(timeoutMs);
    const msg = this.queue.shift();
    if (!msg) throw new Error('no message');
    return msg;
  }

  sendOpen(session: string | null, offset: number): void {
    const text = JSON.stringify({ type: 'open', protocol: 1, session, offset });
    if (this.ws.readyState === WebSocket.OPEN) {
      this.ws.send(text);
    } else {
      this.pendingOpen = text;
    }
  }

  close(): void {
    this.ws.close();
  }
}

async function nextData(client: WSClient, timeoutMs = 3000): Promise<Extract<ServerMessage, { type: 'data' }>> {
  const deadline = Date.now() + timeoutMs;
  while (true) {
    const msg = await client.next(Math.max(1, deadline - Date.now()));
    if (msg.type === 'data') return msg;
  }
}

async function nextOfType<T extends ServerMessage['type']>(
  client: WSClient,
  type: T,
  timeoutMs = 3000,
): Promise<Extract<ServerMessage, { type: T }>> {
  const deadline = Date.now() + timeoutMs;
  while (true) {
    const msg = await client.next(Math.max(1, deadline - Date.now()));
    if (msg.type === type) return msg as Extract<ServerMessage, { type: T }>;
  }
}

function bytesOf(msg: Extract<ServerMessage, { type: 'data' }>): Buffer {
  return Buffer.from(msg.b64, 'base64');
}

function u(...xs: number[]): Uint8Array {
  return Uint8Array.from(xs);
}

describe('isAllowedOrigin', () => {
  it.each([
    ['http://timegrapher.local', 'timegrapher.local'],
    ['http://timegrapher.local:8080', 'timegrapher.local:8080'],
    ['http://localhost:4173', 'timegrapher.local'],
    ['http://127.0.0.1:1', 'timegrapher.local'],
    ['http://[::1]:5', 'timegrapher.local'],
  ])('許可: %s / Host %s', (origin, host) => {
    expect(isAllowedOrigin(origin, host)).toBe(true);
  });

  it.each([
    ['http://evil.example', 'timegrapher.local'],
    ['http://localhost.evil.example', 'timegrapher.local'],
    ['null', 'timegrapher.local'],
    [undefined, 'timegrapher.local'],
    ['http://evil.example', undefined],
  ])('拒否: %s / Host %s', (origin, host) => {
    expect(isAllowedOrigin(origin, host)).toBe(false);
  });
});

describe('Relay', () => {
  let root: string;
  let provider: FakePortProvider;
  let server: RunningServer;
  let url: string;

  beforeEach(async () => {
    root = await mkdtemp(join(tmpdir(), 'tg-relay-'));
    await writeFile(join(root, 'index.html'), '<html><head></head><body></body></html>');
    provider = new FakePortProvider(true);
    server = await startServer({ port: 0, host: '127.0.0.1', webRoot: root, provider });
    url = `ws://127.0.0.1:${server.port}/ws`;
    await provider.waitForOpen();
  });

  afterEach(async () => {
    await server.close();
    await rm(root, { recursive: true, force: true });
  });

  it('session: null では resume new となり、過去のデータは届かない', async () => {
    const a = new WSClient(url);
    a.sendOpen(null, 0);
    const helloA = await a.next();
    expect(helloA.type).toBe('hello');
    if (helloA.type !== 'hello') return;
    expect(helloA.resume).toBe('new');
    expect(helloA.session).not.toBeNull();
    expect(helloA.offset).toBe(0);
    const session = helloA.session!;

    provider.send(u(1, 2, 3));
    const dataA = await nextData(a);
    expect(dataA.offset).toBe(0);
    expect(bytesOf(dataA)).toEqual(Buffer.from([1, 2, 3]));

    const b = new WSClient(url);
    b.sendOpen(null, 0);
    const helloB = await b.next();
    expect(helloB.type).toBe('hello');
    if (helloB.type !== 'hello') return;
    expect(helloB.resume).toBe('new');
    expect(helloB.session).toBe(session);
    expect(helloB.offset).toBe(3);

    provider.send(u(4, 5));
    const dataB = await nextData(b);
    expect(dataB.offset).toBe(3);
    expect(bytesOf(dataB)).toEqual(Buffer.from([4, 5]));

    a.close();
    b.close();
  });

  it('続きからの接続では hello(ok) → 残りの data → 最新の data の順で、間に clock が入らない', async () => {
    const a = new WSClient(url);
    a.sendOpen(null, 0);
    const hello = await a.next();
    expect(hello.type).toBe('hello');
    if (hello.type !== 'hello') return;
    const session = hello.session!;

    provider.send(u(1, 2, 3, 4));
    const first = await nextData(a);
    expect(first.offset).toBe(0);
    expect(bytesOf(first)).toEqual(Buffer.from([1, 2, 3, 4]));

    provider.send(u(5, 6, 7, 8));
    const second = await nextData(a);
    expect(second.offset).toBe(4);
    expect(bytesOf(second)).toEqual(Buffer.from([5, 6, 7, 8]));

    a.close();
    await a.closed;

    provider.send(u(9, 10));

    const b = new WSClient(url);
    b.sendOpen(session, 4);
    const helloB = await b.next();
    expect(helloB).toEqual({
      type: 'hello',
      protocol: 1,
      resume: 'ok',
      session,
      offset: 4,
      device: 'ready',
      now: expect.any(Number),
    });
    const d1 = await b.next();
    expect(d1.type).toBe('data');
    if (d1.type !== 'data') return;
    expect(d1.offset).toBe(4);
    expect(bytesOf(d1)).toEqual(Buffer.from([5, 6, 7, 8]));

    const d2 = await b.next();
    expect(d2.type).toBe('data');
    if (d2.type !== 'data') return;
    expect(d2.offset).toBe(8);
    expect(bytesOf(d2)).toEqual(Buffer.from([9, 10]));

    b.close();
  });

  it('別のセッションと範囲外の offset では resume gap の後に閉じる', async () => {
    const a = new WSClient(url);
    a.sendOpen(null, 0);
    const hello = await a.next();
    expect(hello.type).toBe('hello');
    if (hello.type !== 'hello') return;
    const session = hello.session!;

    provider.send(u(1, 2, 3));
    await nextData(a);

    const other = new WSClient(url);
    other.sendOpen('other-session', 0);
    const helloOther = await other.next();
    expect(helloOther.type).toBe('hello');
    if (helloOther.type !== 'hello') return;
    expect(helloOther.resume).toBe('gap');
    await other.closed;

    const outOfRange = new WSClient(url);
    outOfRange.sendOpen(session, 100);
    const helloOut = await outOfRange.next();
    expect(helloOut.type).toBe('hello');
    if (helloOut.type !== 'hello') return;
    expect(helloOut.resume).toBe('gap');
    await outOfRange.closed;

    a.close();
  });

  it('抜けたセッションを再開すると、残りの data の後に device が届く', async () => {
    const a = new WSClient(url);
    a.sendOpen(null, 0);
    const hello = await a.next();
    expect(hello.type).toBe('hello');
    if (hello.type !== 'hello') return;
    const session = hello.session!;

    provider.send(u(1, 2, 3));
    const data = await nextData(a);
    expect(data.offset).toBe(0);
    expect(bytesOf(data)).toEqual(Buffer.from([1, 2, 3]));

    provider.unplug();
    const deviceA = await nextOfType(a, 'device');
    expect(deviceA.state).toBe('missing');
    expect(deviceA.session).toBe(session);

    a.close();
    await a.closed;

    const b = new WSClient(url);
    b.sendOpen(session, 1);
    const helloB = await b.next();
    expect(helloB.type).toBe('hello');
    if (helloB.type !== 'hello') return;
    expect(helloB.resume).toBe('ok');
    expect(helloB.offset).toBe(1);

    const dataB = await b.next();
    expect(dataB.type).toBe('data');
    if (dataB.type !== 'data') return;
    expect(dataB.offset).toBe(1);
    expect(bytesOf(dataB)).toEqual(Buffer.from([2, 3]));

    const deviceB = await b.next();
    expect(deviceB.type).toBe('device');
    if (deviceB.type !== 'device') return;
    expect(deviceB.state).toBe('missing');
    expect(deviceB.session).toBe(session);

    b.close();
  });

  it('2つの接続に同じデータが届く。clock は約1秒ごと', async () => {
    const a = new WSClient(url);
    a.sendOpen(null, 0);
    await a.next();
    const b = new WSClient(url);
    b.sendOpen(null, 0);
    await b.next();

    provider.send(u(7, 8, 9));
    const da = await nextData(a);
    const db = await nextData(b);
    expect(da).toEqual(db);
    expect(bytesOf(da)).toEqual(Buffer.from([7, 8, 9]));

    const clockA1 = await nextOfType(a, 'clock', 2500);
    const clockB1 = await nextOfType(b, 'clock', 2500);
    expect(clockA1.now).toBe(clockB1.now);
    const clockA2 = await nextOfType(a, 'clock', 2500);
    expect(clockA2.now - clockA1.now).toBeGreaterThanOrEqual(800);
    expect(clockA2.now - clockA1.now).toBeLessThanOrEqual(1500);

    a.close();
    b.close();
  });

  it('clock の lastMeasurement は測定前は null、MARK の後はその位置', async () => {
    const a = new WSClient(url);
    a.sendOpen(null, 0);
    await a.next();
    const before = await nextOfType(a, 'clock', 2500);
    expect(before.lastMeasurement).toBeNull();

    provider.send(u(1, 2, 3, 0x1b, 0x40, 0x12, 0x41, 0x00, 0x1b, 0x40, 0x1d, 0x2a, 0x30, 0x01));
    await nextData(a);
    const after = await nextOfType(a, 'clock', 2500);
    expect(after.lastMeasurement).toBe(3);

    a.close();
  });

  it('1 KB超、不正なJSON、5秒以内に open なし、のどれでも閉じる', async () => {
    const big = new WSClient(url);
    await big.opened;
    big.ws.send(JSON.stringify({ type: 'open', protocol: 1, session: 'x'.repeat(1100), offset: 0 }));
    await big.closed;

    const bad = new WSClient(url);
    await bad.opened;
    bad.ws.send('not json');
    await bad.closed;

    vi.useFakeTimers({ toFake: ['setTimeout'] });
    try {
      const silent = new WSClient(url);
      await silent.opened;
      await vi.advanceTimersByTimeAsync(5000);
      await silent.closed;
    } finally {
      vi.useRealTimers();
    }
  });

  it('1 KB を超える長さを宣言したフレームは、本文を送る前に切断される', async () => {
    const socket = net.connect(server.port, '127.0.0.1');
    const closed = new Promise<void>((resolve, reject) => {
      const timer = setTimeout(() => reject(new Error('connection was not closed')), 2000);
      socket.on('close', () => {
        clearTimeout(timer);
        resolve();
      });
      socket.on('error', () => {});
    });
    await new Promise<void>((resolve, reject) => {
      socket.once('connect', resolve);
      socket.once('error', reject);
    });
    let response = '';
    let sentHeader = false;
    socket.on('data', (chunk) => {
      response += chunk.toString('latin1');
      if (!sentHeader && response.includes('\r\n\r\n')) {
        sentHeader = true;
        const header = Buffer.alloc(10);
        header[0] = 0x81;
        header[1] = 0xff;
        header.writeBigUInt64BE(BigInt(50 * 1024 * 1024), 2);
        socket.write(header);
      }
    });
    socket.write(
      `GET /ws HTTP/1.1\r\nHost: 127.0.0.1:${server.port}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\nOrigin: http://localhost\r\n\r\n`,
    );
    await closed;
    expect(sentHeader).toBe(true);
    expect(response.startsWith('HTTP/1.1 101')).toBe(true);
  });

  it('host を指定しないときは IPv4 と IPv6 の両方で待ち受ける', async () => {
    const dir = await mkdtemp(join(tmpdir(), 'tg-listen-'));
    await writeFile(join(dir, 'index.html'), '<html><body>ok</body></html>');
    const srv = await startServer({ port: 0, webRoot: dir, provider: new FakePortProvider(true) });
    try {
      const status = (host: string) =>
        new Promise<number>((resolve, reject) => {
          http
            .get({ host, port: srv.port, path: '/' }, (res) => {
              res.resume();
              resolve(res.statusCode ?? 0);
            })
            .on('error', reject);
        });
      expect(await status('127.0.0.1')).toBe(200);
      expect(await status('::1')).toBe(200);
    } finally {
      await srv.close();
      await rm(dir, { recursive: true, force: true });
    }
  });

  it('拒否の応答を書く前に socket の error を受け取れる', async () => {
    const relay = new Relay({
      log: new ReceiveLog({ now: () => 0 }),
      now: () => 0,
      deviceState: () => 'missing',
    });
    try {
      const written: string[] = [];
      const fake = new EventEmitter() as EventEmitter & {
        write: (text: string) => boolean;
        destroy: () => void;
      };
      fake.write = (text: string) => {
        written.push(text);
        fake.emit('error', new Error('peer closed'));
        return true;
      };
      fake.destroy = () => {};
      expect(() =>
        relay.handleUpgrade(
          {
            url: '/ws',
            headers: { origin: 'http://evil.example', host: 'localhost' },
          } as IncomingMessage,
          fake as unknown as Duplex,
          Buffer.alloc(0),
        ),
      ).not.toThrow();
      expect(written).toEqual(['HTTP/1.1 403 Forbidden\r\nConnection: close\r\n\r\n']);
    } finally {
      await relay.close();
    }
  });

  it('04-auto-stop.bin を97バイトずつ流し、10回ごとに切断と再開しても一致する', async () => {
    const data = readFileSync(resolve(process.cwd(), '../captures/04-auto-stop.bin'));
    let client = new WSClient(url);
    client.sendOpen(null, 0);
    const hello = await client.next();
    expect(hello.type).toBe('hello');
    if (hello.type !== 'hello') return;
    expect(hello.resume).toBe('new');
    const session = hello.session!;

    let offset = hello.offset;
    const chunks: Buffer[] = [];
    let received = 0;
    let sent = 0;
    let sinceReconnect = 0;

    const drain = (c: WSClient): void => {
      while (c.queue.length > 0) {
        const msg = c.queue.shift()!;
        if (msg.type === 'data') {
          expect(msg.offset).toBe(offset);
          const bytes = Buffer.from(msg.b64, 'base64');
          chunks.push(bytes);
          offset += bytes.length;
          received += bytes.length;
        }
      }
    };

    const reconnect = async (): Promise<void> => {
      drain(client);
      client.close();
      await client.closed;
      client = new WSClient(url);
      client.sendOpen(session, offset);
      const h = await client.next();
      expect(h.type).toBe('hello');
      if (h.type !== 'hello') throw new Error('expected hello');
      expect(h.resume).toBe('ok');
      expect(h.offset).toBe(offset);
      sinceReconnect = 0;
    };

    for (let i = 0; i < data.length; i += 97) {
      const chunk = data.subarray(i, Math.min(i + 97, data.length));
      provider.send(new Uint8Array(chunk));
      sent += chunk.length;
      sinceReconnect++;
      if (sinceReconnect === 10) {
        await reconnect();
      }
    }

    drain(client);
    while (received < sent) {
      await client.waitForMessage(5000);
      drain(client);
    }

    const result = Buffer.concat(chunks);
    expect(result.length).toBe(data.length);
    expect(result.equals(data)).toBe(true);
    client.close();
  });
});
