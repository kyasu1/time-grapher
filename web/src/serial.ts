import type { Capture } from './capture';

export interface SerialCallbacks {
  onConnection: (state: 'disconnected' | 'connecting' | 'connected' | 'disconnecting', reason: string | null) => void;
  onBytes: (bytes: number[]) => void;
  onWarning: (code: string) => void;
  onError: (code: string) => void;
  onCapture: (bytes: number, full: boolean) => void;
}

const CONTINUABLE = new Set(['BufferOverrunError', 'FramingError', 'ParityError', 'BreakError']);

export class Serial {
  private port: SerialPort | null = null;
  private stopping = false;
  private readLoop: Promise<void> | null = null;
  private disconnecting = false;
  private reader: ReadableStreamDefaultReader<Uint8Array> | null = null;

  constructor(
    private capture: Capture,
    private cb: SerialCallbacks,
  ) {}

  static supported(): boolean {
    return 'serial' in navigator;
  }

  static async grantedCount(): Promise<number> {
    if (!Serial.supported()) return 0;
    return (await navigator.serial.getPorts()).length;
  }

  async connect(mode: 'request' | 'granted'): Promise<void> {
    if (this.port) return;
    try {
      this.cb.onConnection('connecting', null);
      const port =
        mode === 'granted'
          ? ((await navigator.serial.getPorts())[0] as SerialPort)
          : await navigator.serial.requestPort();
      if (!port) {
        this.cb.onConnection('disconnected', null);
        return;
      }
      this.port = port;
      this.stopping = false;
      this.disconnecting = false;
      await port.open({ baudRate: 9600, parity: 'none', flowControl: 'none', bufferSize: 4096 });
      try {
        await port.setSignals({ dataTerminalReady: true, requestToSend: false });
      } catch {
        this.cb.onWarning('dtr-failed');
      }
      port.onconnect = () => void this.disconnect();
      port.ondisconnect = () => void this.disconnect();
      this.cb.onConnection('connected', null);
      this.readLoop = this.readLoopFn();
    } catch (e) {
      const name = e instanceof DOMException ? e.name : '';
      if (name === 'NotFoundError') {
        this.cb.onConnection('disconnected', null);
        return;
      }
      this.cb.onError('port-open-failed');
      this.cb.onConnection('disconnected', name || null);
    }
  }

  private async readLoopFn(): Promise<void> {
    const port = this.port;
    if (!port) return;
    try {
      while (!this.stopping && port.readable) {
        const reader = port.readable.getReader();
        this.reader = reader;
        try {
          for (;;) {
            const { value, done } = await reader.read();
            if (done) break;
            if (value) {
              const full = this.capture.append(value);
              const size = this.capture.size();
              if (size.full !== full || true) this.cb.onCapture(size.bytes, size.full);
              this.cb.onBytes(Array.from(value));
            }
          }
        } catch (e) {
          const name = e instanceof Error ? e.name : '';
          if (CONTINUABLE.has(name)) {
            this.cb.onWarning('serial-error');
          } else if (name === 'NetworkError' || name === 'InvalidStateError') {
            break;
          } else if (name) {
            this.cb.onWarning('serial-error');
          }
        } finally {
          this.reader = null;
          try {
            await reader.releaseLock();
          } catch {
            /* ignore */
          }
        }
      }
    } catch {
      /* loop ends */
    }
    if (!this.stopping && this.port === port) {
      await this.disconnect();
    }
  }

  async disconnect(): Promise<void> {
    if (this.disconnecting || !this.port) return;
    this.disconnecting = true;
    const port = this.port;
    this.stopping = true;
    this.cb.onConnection('disconnecting', null);
    if (this.reader) {
      try {
        await this.reader.cancel();
      } catch {
        /* ignore */
      }
    }
    if (this.readLoop) {
      await this.readLoop;
    }
    try {
      await port.close();
    } catch {
      /* ignore */
    }
    this.port = null;
    this.disconnecting = false;
    this.cb.onConnection('disconnected', null);
  }
}
