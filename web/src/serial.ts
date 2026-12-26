import type { Capture } from './capture';

export interface SerialCallbacks {
  onConnection: (
    state: 'disconnected' | 'connecting' | 'connected' | 'disconnecting',
    reason: string | null,
  ) => void;
  onBytes: (bytes: number[]) => void;
  onWarning: (code: string) => void;
  onError: (code: string) => void;
  onCapture: (bytes: number, full: boolean) => void;
}

const CONTINUABLE = new Set(['BufferOverrunError', 'FramingError', 'ParityError', 'BreakError']);

const OPEN_OPTIONS: SerialOptions = {
  baudRate: 9600,
  dataBits: 8,
  stopBits: 2,
  parity: 'none',
  flowControl: 'none',
  bufferSize: 4096,
};

function errorName(e: unknown): string {
  if (e && typeof e === 'object' && 'name' in e) {
    return String((e as { name?: unknown }).name ?? '');
  }
  return '';
}

export class Serial {
  private port: SerialPort | null = null;
  private stopping = false;
  private connecting = false;
  private readLoop: Promise<void> | null = null;
  private disconnectPromise: Promise<void> | null = null;
  private reader: ReadableStreamDefaultReader<Uint8Array> | null = null;

  constructor(
    private capture: Capture,
    private cb: SerialCallbacks,
  ) {}

  static supported(): boolean {
    return typeof navigator !== 'undefined' && 'serial' in navigator;
  }

  static async grantedCount(): Promise<number> {
    if (!Serial.supported()) return 0;
    try {
      return (await navigator.serial.getPorts()).length;
    } catch {
      return 0;
    }
  }

  async connect(mode: 'request' | 'granted'): Promise<void> {
    if (this.port || this.connecting) return;
    this.connecting = true;

    let port: SerialPort;
    try {
      if (mode === 'request') {
        // requestPort() はユーザー操作のイベント内で同期的に呼ぶ。
        port = await navigator.serial.requestPort();
      } else {
        const ports = await navigator.serial.getPorts();
        if (ports.length === 0) {
          this.connecting = false;
          this.cb.onConnection('disconnected', null);
          return;
        }
        port = ports[0] as SerialPort;
      }
    } catch (e) {
      this.connecting = false;
      const name = errorName(e);
      if (name === 'NotFoundError') {
        this.cb.onConnection('disconnected', null);
        return;
      }
      this.cb.onError('port-open-failed');
      this.cb.onConnection('disconnected', name || null);
      return;
    }

    this.cb.onConnection('connecting', null);
    this.port = port;
    this.stopping = false;

    try {
      await port.open(OPEN_OPTIONS);
    } catch (e) {
      this.port = null;
      this.connecting = false;
      this.cb.onError('port-open-failed');
      this.cb.onConnection('disconnected', errorName(e) || null);
      return;
    }

    try {
      await port.setSignals({ dataTerminalReady: true, requestToSend: false });
    } catch {
      this.cb.onWarning('signals-failed');
    }

    port.ondisconnect = () => {
      void this.handlePortLost();
    };

    this.connecting = false;
    this.cb.onConnection('connected', null);
    this.readLoop = this.readLoopFn(port);
  }

  private handleBytes(value: Uint8Array): void {
    // 生データへの追加を先に行い、そのあと Elm へ送る。
    this.capture.append(value);
    const size = this.capture.size();
    this.cb.onCapture(size.bytes, size.full);
    this.cb.onBytes(Array.from(value));
  }

  private async handlePortLost(): Promise<void> {
    if (!this.port || this.stopping) return;
    this.cb.onError('port-lost');
    await this.disconnect();
  }

  private async readLoopFn(port: SerialPort): Promise<void> {
    let lost = false;
    while (!this.stopping && port.readable) {
      const reader = port.readable.getReader();
      this.reader = reader;
      let streamEnded = false;
      try {
        for (;;) {
          const { value, done } = await reader.read();
          if (done) {
            streamEnded = true;
            break;
          }
          if (value) this.handleBytes(value);
          if (this.stopping) break;
        }
      } catch (e) {
        const name = errorName(e);
        if (CONTINUABLE.has(name)) {
          this.cb.onWarning('serial-error');
        } else {
          lost = true;
        }
      } finally {
        this.reader = null;
        if (!this.stopping) {
          try {
            reader.releaseLock();
          } catch {
            /* ignore */
          }
        }
      }
      if (lost || streamEnded || this.stopping || !port.readable) break;
    }

    if (!this.stopping && this.port === port) {
      this.cb.onError('port-lost');
      void this.disconnect();
    }
  }

  async disconnect(): Promise<void> {
    if (this.disconnectPromise) return this.disconnectPromise;
    if (!this.port) return;
    this.disconnectPromise = this.doDisconnect();
    try {
      await this.disconnectPromise;
    } finally {
      this.disconnectPromise = null;
    }
  }

  private async doDisconnect(): Promise<void> {
    const port = this.port;
    if (!port) return;
    this.stopping = true;
    this.cb.onConnection('disconnecting', null);

    const reader = this.reader;
    if (reader) {
      try {
        await reader.cancel();
      } catch {
        /* ignore */
      }
      try {
        reader.releaseLock();
      } catch {
        /* ignore */
      }
    }

    if (this.readLoop) {
      try {
        await this.readLoop;
      } catch {
        /* ignore */
      }
      this.readLoop = null;
    }
    this.reader = null;

    try {
      await port.close();
    } catch {
      /* ignore */
    }

    this.port = null;
    this.stopping = false;
    this.connecting = false;
    this.cb.onConnection('disconnected', null);
  }
}
