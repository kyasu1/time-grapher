import type { Capture } from './capture';
import {
  parseServerMessage,
  type DeviceState,
  type ServerMessage,
} from './protocol-pi';

export type PiConnectionState = 'disconnected' | 'connecting' | 'connected' | 'reconnecting';

export interface PiCallbacks {
  onConnection: (state: PiConnectionState, reason: string | null) => void;
  onBytes: (bytes: number[], at: number) => void;
  onClock: (now: number, lastMeasurement: number | null) => void;
  onError: (code: string) => void;
  onCapture: (bytes: number, full: boolean) => void;
}

const HELLO_TIMEOUT_MS = 5000;
const SILENCE_TIMEOUT_MS = 5000;
const SILENCE_CHECK_MS = 1000;
const RETRY_DELAYS_MS = [1000, 2000, 5000];

function deviceError(state: DeviceState): string | null {
  switch (state) {
    case 'ready':
      return null;
    case 'missing':
      return 'pi-device-missing';
    case 'ambiguous':
      return 'pi-device-ambiguous';
    case 'error':
      return 'pi-device-error';
  }
}

function base64ToBytes(b64: string): Uint8Array {
  const binary = atob(b64);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) {
    bytes[i] = binary.charCodeAt(i);
  }
  return bytes;
}

export class PiSource {
  private readonly capture: Capture;
  private readonly cb: PiCallbacks;
  private readonly createSocket: (url: string) => WebSocket;
  private state: PiConnectionState = 'disconnected';
  private address = '';
  private generation = 0;
  private socket: WebSocket | null = null;
  private session: string | null = null;
  private offset = 0;
  private lastReceivedAt = 0;
  private retryIndex = 0;
  private retryTimer: ReturnType<typeof setTimeout> | null = null;
  private helloTimer: ReturnType<typeof setTimeout> | null = null;
  private silenceTimer: ReturnType<typeof setInterval> | null = null;
  private helloReceived = false;
  private lastMeasurement: number | null = null;
  private recovering = false;

  constructor(capture: Capture, cb: PiCallbacks, createSocket?: (url: string) => WebSocket) {
    this.capture = capture;
    this.cb = cb;
    this.createSocket = createSocket ?? ((url) => new WebSocket(url));
  }

  connect(address: string): void {
    if (this.state !== 'disconnected') return;
    this.address = address;
    this.session = null;
    this.offset = 0;
    this.retryIndex = 0;
    this.lastMeasurement = null;
    this.recovering = false;
    this.lastReceivedAt = Date.now();
    this.state = 'connecting';
    this.cb.onConnection('connecting', null);
    this.openSocket();
  }

  disconnect(): void {
    if (this.state === 'disconnected') return;
    this.teardown();
    this.recovering = false;
    this.lastMeasurement = null;
    this.state = 'disconnected';
    this.cb.onConnection('disconnected', null);
  }

  recover(): void {
    if (this.state !== 'connected' || this.lastMeasurement === null) return;
    const position = this.lastMeasurement;
    this.lastMeasurement = null;
    this.recovering = true;
    this.startReconnecting();
    this.clearRetryTimer();
    this.retryIndex = 0;
    this.offset = position;
    this.capture.clear();
    const size = this.capture.size();
    this.cb.onCapture(size.bytes, size.full);
    this.lastReceivedAt = Date.now();
    this.attemptReconnect();
  }

  checkNow(): void {
    if (Date.now() - this.lastReceivedAt < SILENCE_TIMEOUT_MS) return;
    if (this.state === 'connected') {
      this.startReconnecting();
      this.clearRetryTimer();
      this.attemptReconnect();
    } else if (this.state === 'reconnecting') {
      this.clearRetryTimer();
      this.attemptReconnect();
    }
  }

  private openSocket(): void {
    const generation = ++this.generation;
    this.helloReceived = false;
    this.clearHelloTimer();
    this.clearSilenceTimer();
    let socket: WebSocket;
    try {
      socket = this.createSocket(`ws://${this.address}/ws`);
    } catch {
      this.handleAttemptFailure(generation, 'pi-unreachable');
      return;
    }
    this.socket = socket;
    socket.onopen = () => {
      if (generation !== this.generation) return;
      try {
        socket.send(
          JSON.stringify({
            type: 'open',
            protocol: 1,
            session: this.session,
            offset: this.offset,
          }),
        );
      } catch {
        this.handleAttemptFailure(generation, 'pi-unreachable');
        return;
      }
    };
    socket.onmessage = (event: MessageEvent) => {
      if (generation !== this.generation) return;
      this.handleMessage(generation, String(event.data));
    };
    socket.onclose = () => {
      if (generation !== this.generation) return;
      this.handleSocketLost(generation);
    };
    socket.onerror = () => {
      if (generation !== this.generation) return;
      this.handleSocketLost(generation);
    };
    this.startHelloTimer(generation);
  }

  private startHelloTimer(generation: number): void {
    this.clearHelloTimer();
    this.helloTimer = setTimeout(() => {
      this.helloTimer = null;
      if (generation !== this.generation) return;
      if (this.helloReceived) return;
      this.handleAttemptFailure(generation, 'pi-unreachable');
    }, HELLO_TIMEOUT_MS);
  }

  private startSilenceCheck(generation: number): void {
    this.clearSilenceTimer();
    this.silenceTimer = setInterval(() => {
      if (generation !== this.generation) return;
      if (this.state !== 'connected') return;
      if (Date.now() - this.lastReceivedAt >= SILENCE_TIMEOUT_MS) {
        this.startReconnecting();
      }
    }, SILENCE_CHECK_MS);
  }

  private handleMessage(generation: number, text: string): void {
    const message = parseServerMessage(text);
    if (!message) return;
    this.lastReceivedAt = Date.now();
    if (message.type === 'hello') {
      if (this.helloReceived) return;
      this.clearHelloTimer();
      this.helloReceived = true;
      this.handleHello(generation, message);
      return;
    }
    if (!this.helloReceived) return;
    switch (message.type) {
      case 'data':
        this.handleData(generation, message);
        break;
      case 'device':
        this.handleDevice(generation, message);
        break;
      case 'clock':
        this.lastMeasurement = message.lastMeasurement;
        this.cb.onClock(message.now, message.lastMeasurement);
        break;
    }
  }

  private handleHello(
    generation: number,
    message: Extract<ServerMessage, { type: 'hello' }>,
  ): void {
    if (generation !== this.generation) return;
    const wasRecovering = this.recovering;
    this.recovering = false;
    if (message.resume === 'gap') {
      this.fail(wasRecovering ? 'pi-recover-gone' : 'pi-gap');
      return;
    }
    if (message.resume === 'new') {
      if (this.state !== 'connecting') {
        this.fail('pi-gap');
        return;
      }
      this.session = message.session;
      this.offset = message.offset;
      const error = deviceError(message.device);
      if (error) {
        this.fail(error);
        return;
      }
      this.enterConnected(generation);
      return;
    }
    if (this.session !== message.session || this.offset !== message.offset) {
      this.fail('pi-gap');
      return;
    }
    this.enterConnected(generation);
  }

  private enterConnected(generation: number): void {
    if (generation !== this.generation) return;
    this.state = 'connected';
    this.retryIndex = 0;
    this.startSilenceCheck(generation);
    this.cb.onConnection('connected', null);
  }

  private handleData(generation: number, message: Extract<ServerMessage, { type: 'data' }>): void {
    if (generation !== this.generation) return;
    if (message.offset !== this.offset) {
      this.fail('pi-gap');
      return;
    }
    let bytes: Uint8Array;
    try {
      bytes = base64ToBytes(message.b64);
    } catch {
      this.fail('pi-gap');
      return;
    }
    this.capture.append(bytes);
    const size = this.capture.size();
    this.cb.onCapture(size.bytes, size.full);
    this.cb.onBytes(Array.from(bytes), message.at);
    this.offset += bytes.length;
  }

  private handleDevice(
    generation: number,
    message: Extract<ServerMessage, { type: 'device' }>,
  ): void {
    if (generation !== this.generation) return;
    if (message.state !== 'ready') {
      this.fail('port-lost');
    }
  }

  private handleSocketLost(generation: number): void {
    if (generation !== this.generation) return;
    if (this.state === 'connecting') {
      this.fail('pi-unreachable');
      return;
    }
    if (this.state === 'connected') {
      this.startReconnecting();
      return;
    }
    if (this.state === 'reconnecting') {
      this.handleAttemptFailure(generation, 'pi-unreachable');
    }
  }

  private handleAttemptFailure(generation: number, code: string): void {
    if (generation !== this.generation) return;
    if (this.state === 'connecting') {
      this.fail(code);
      return;
    }
    if (this.state === 'reconnecting') {
      this.dropSocket();
      this.scheduleNextRetry();
    }
  }

  private startReconnecting(): void {
    this.clearSilenceTimer();
    this.clearHelloTimer();
    this.clearRetryTimer();
    this.dropSocket();
    this.lastMeasurement = null;
    this.retryIndex = 0;
    this.state = 'reconnecting';
    this.cb.onConnection('reconnecting', null);
    this.scheduleNextRetry();
  }

  private scheduleNextRetry(): void {
    if (this.state !== 'reconnecting') return;
    this.clearRetryTimer();
    const delay = RETRY_DELAYS_MS[Math.min(this.retryIndex, RETRY_DELAYS_MS.length - 1)];
    this.retryIndex++;
    this.retryTimer = setTimeout(() => {
      this.retryTimer = null;
      if (this.state !== 'reconnecting') return;
      this.attemptReconnect();
    }, delay);
  }

  private attemptReconnect(): void {
    if (this.state !== 'reconnecting') return;
    this.dropSocket();
    this.openSocket();
  }

  private dropSocket(): void {
    this.generation++;
    this.clearHelloTimer();
    this.helloReceived = false;
    const socket = this.socket;
    this.socket = null;
    if (socket) {
      try {
        socket.close();
      } catch {
        /* ignore */
      }
    }
  }

  private teardown(): void {
    this.generation++;
    this.clearHelloTimer();
    this.clearRetryTimer();
    this.clearSilenceTimer();
    this.helloReceived = false;
    const socket = this.socket;
    this.socket = null;
    if (socket) {
      try {
        socket.close();
      } catch {
        /* ignore */
      }
    }
  }

  private fail(code: string): void {
    this.teardown();
    this.recovering = false;
    this.lastMeasurement = null;
    this.state = 'disconnected';
    this.cb.onError(code);
    this.cb.onConnection('disconnected', code);
  }

  private clearHelloTimer(): void {
    if (this.helloTimer !== null) {
      clearTimeout(this.helloTimer);
      this.helloTimer = null;
    }
  }

  private clearRetryTimer(): void {
    if (this.retryTimer !== null) {
      clearTimeout(this.retryTimer);
      this.retryTimer = null;
    }
  }

  private clearSilenceTimer(): void {
    if (this.silenceTimer !== null) {
      clearInterval(this.silenceTimer);
      this.silenceTimer = null;
    }
  }
}
