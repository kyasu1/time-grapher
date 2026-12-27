import type { IncomingMessage } from 'node:http';
import type { Duplex } from 'node:stream';
import { WebSocketServer, WebSocket } from 'ws';
import {
  parseClientMessage,
  type ClientMessage,
  type DeviceState,
  type ServerMessage,
} from '../../web/src/protocol-pi';
import type { LogRecord, ReceiveLog } from './log';

const MAX_MESSAGE_BYTES = 1024;
const MAX_BUFFERED_BYTES = 16 * 1024 * 1024;
const DEFAULT_OPEN_TIMEOUT_MS = 5000;
const FLUSH_INTERVAL_MS = 100;
const CLOCK_INTERVAL_MS = 1000;

function hostnameOfHost(host: string | undefined): string | null {
  if (!host) return null;
  try {
    return new URL(`http://${host}`).hostname.toLowerCase();
  } catch {
    return null;
  }
}

export function isAllowedOrigin(origin: string | undefined, host: string | undefined): boolean {
  if (!origin) return false;
  let url: URL;
  try {
    url = new URL(origin);
  } catch {
    return false;
  }
  if (url.protocol !== 'http:' && url.protocol !== 'https:') return false;
  const hostname = url.hostname.toLowerCase();
  if (hostname === 'localhost' || hostname === '127.0.0.1' || hostname === '[::1]') {
    return true;
  }
  const hostName = hostnameOfHost(host);
  return hostName !== null && hostname === hostName;
}

export interface RelayOptions {
  log: ReceiveLog;
  now: () => number;
  deviceState: () => DeviceState;
  openTimeoutMs?: number;
}

interface Client {
  ws: WebSocket;
  opened: boolean;
  timer: ReturnType<typeof setTimeout> | null;
  closed: boolean;
}

function rawToBuffer(data: unknown): Buffer {
  if (Buffer.isBuffer(data)) return data;
  if (Array.isArray(data)) return Buffer.concat(data as Buffer[]);
  if (data instanceof ArrayBuffer) return Buffer.from(data);
  return Buffer.from(String(data));
}

export class Relay {
  private readonly log: ReceiveLog;
  private readonly now: () => number;
  private readonly deviceState: () => DeviceState;
  private readonly openTimeoutMs: number;
  private readonly wss: WebSocketServer;
  private readonly clients = new Set<Client>();
  private readonly flushTimer: ReturnType<typeof setInterval>;
  private readonly clockTimer: ReturnType<typeof setInterval>;
  private closed = false;

  constructor(options: RelayOptions) {
    this.log = options.log;
    this.now = options.now;
    this.deviceState = options.deviceState;
    this.openTimeoutMs = options.openTimeoutMs ?? DEFAULT_OPEN_TIMEOUT_MS;
    this.wss = new WebSocketServer({ noServer: true, maxPayload: MAX_MESSAGE_BYTES });
    this.flushTimer = setInterval(() => {
      if (this.closed) return;
      const record = this.log.flush();
      if (record) this.broadcastData(record);
    }, FLUSH_INTERVAL_MS);
    this.clockTimer = setInterval(() => {
      if (this.closed) return;
      const now = this.now();
      const lastMeasurement = this.log.lastMeasurementStart;
      for (const client of this.clients) {
        if (client.opened) this.send(client, { type: 'clock', now, lastMeasurement });
      }
    }, CLOCK_INTERVAL_MS);
  }

  handleUpgrade(req: IncomingMessage, socket: Duplex, head: Buffer): void {
    socket.on('error', () => {});
    if (this.closed) {
      socket.destroy();
      return;
    }
    const pathname = (req.url ?? '/').split('?')[0];
    if (pathname !== '/ws') {
      socket.destroy();
      return;
    }
    if (!isAllowedOrigin(req.headers.origin, req.headers.host)) {
      socket.write('HTTP/1.1 403 Forbidden\r\nConnection: close\r\n\r\n');
      socket.destroy();
      return;
    }
    this.wss.handleUpgrade(req, socket, head, (ws) => {
      this.handleConnection(ws);
    });
  }

  broadcastDevice(state: DeviceState): void {
    const message: ServerMessage = {
      type: 'device',
      state,
      session: this.log.session,
      now: this.now(),
    };
    for (const client of this.clients) {
      if (client.opened) this.send(client, message);
    }
  }

  endSession(): void {
    const record = this.log.end();
    if (record) this.broadcastData(record);
  }

  dropClients(): void {
    for (const client of this.clients) {
      if (client.timer) {
        clearTimeout(client.timer);
        client.timer = null;
      }
      try {
        client.ws.terminate();
      } catch {
        /* ignore */
      }
    }
    this.clients.clear();
  }

  async close(): Promise<void> {
    if (this.closed) return;
    this.closed = true;
    clearInterval(this.flushTimer);
    clearInterval(this.clockTimer);
    for (const client of this.clients) {
      if (client.timer) clearTimeout(client.timer);
      try {
        client.ws.terminate();
      } catch {
        /* ignore */
      }
    }
    this.clients.clear();
    await new Promise<void>((resolve) => {
      this.wss.close(() => resolve());
    });
  }

  private handleConnection(ws: WebSocket): void {
    const client: Client = { ws, opened: false, timer: null, closed: false };
    this.clients.add(client);
    client.timer = setTimeout(() => {
      if (!client.opened && !client.closed) {
        ws.close(1000);
      }
    }, this.openTimeoutMs);

    ws.on('message', (data, isBinary) => {
      if (client.closed) return;
      if (isBinary) {
        ws.close(1003);
        return;
      }
      const buf = rawToBuffer(data);
      if (buf.length > MAX_MESSAGE_BYTES) {
        ws.close(1009);
        return;
      }
      const message = parseClientMessage(buf.toString('utf8'));
      if (!message) {
        ws.close(1008);
        return;
      }
      if (client.opened) return;
      if (client.timer) {
        clearTimeout(client.timer);
        client.timer = null;
      }
      this.handleOpen(client, message);
    });

    ws.on('close', () => {
      client.closed = true;
      if (client.timer) {
        clearTimeout(client.timer);
        client.timer = null;
      }
      this.clients.delete(client);
    });

    ws.on('error', () => {
      /* 'close' follows */
    });
  }

  private handleOpen(client: Client, message: ClientMessage): void {
    const flushed = this.log.flush();
    if (flushed) {
      this.broadcastData(flushed);
    }

    const now = this.now();
    let resume: 'new' | 'ok' | 'gap';
    let helloSession: string | null = this.log.session;
    let helloOffset = this.log.endOffset;

    if (message.session === null) {
      resume = 'new';
      helloSession = this.log.session;
      helloOffset = this.log.endOffset;
    } else if (this.log.canResume(message.session, message.offset)) {
      resume = 'ok';
      helloSession = this.log.session;
      helloOffset = message.offset;
    } else {
      resume = 'gap';
      helloSession = this.log.session;
      helloOffset = this.log.endOffset;
    }

    this.send(client, {
      type: 'hello',
      protocol: 1,
      resume,
      session: helloSession,
      offset: helloOffset,
      device: this.deviceState(),
      now,
    });

    if (resume === 'gap') {
      client.ws.close(1000);
      return;
    }

    client.opened = true;

    if (resume === 'ok') {
      const records = this.log.readFrom(message.offset);
      for (const record of records) {
        this.send(client, this.dataMessage(record));
      }
      if (this.log.ended) {
        this.send(client, {
          type: 'device',
          state: this.deviceState(),
          session: this.log.session,
          now: this.now(),
        });
      }
    }
  }

  private dataMessage(record: LogRecord): ServerMessage {
    return {
      type: 'data',
      offset: record.offset,
      at: record.at,
      b64: Buffer.from(record.bytes).toString('base64'),
    };
  }

  private broadcastData(record: LogRecord): void {
    const message = this.dataMessage(record);
    for (const client of this.clients) {
      if (client.opened) this.send(client, message);
    }
  }

  private send(client: Client, message: ServerMessage): void {
    const ws = client.ws;
    if (ws.readyState !== WebSocket.OPEN) return;
    if (ws.bufferedAmount > MAX_BUFFERED_BYTES) {
      ws.terminate();
      return;
    }
    ws.send(JSON.stringify(message));
    if (ws.bufferedAmount > MAX_BUFFERED_BYTES) {
      ws.terminate();
    }
  }
}
