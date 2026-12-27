import type { DeviceState } from '../../web/src/protocol-pi';

export interface OpenedPort {
  onData(cb: (bytes: Uint8Array) => void): void;
  onClose(cb: () => void): void;
  close(): Promise<void>;
}

export interface PortProvider {
  list(): Promise<string[]>;
  open(path: string): Promise<OpenedPort>;
}

export interface DeviceEvents {
  onOpened(): void;
  onData(bytes: Uint8Array): void;
  onLost(): void;
  onState(state: DeviceState): void;
}

export interface DeviceManagerOptions {
  serialPath?: string;
  retryMs?: number;
}

const DEFAULT_RETRY_MS = 2000;

export class DeviceManager {
  private readonly provider: PortProvider;
  private readonly events: DeviceEvents;
  private readonly serialPath: string | undefined;
  private readonly retryMs: number;
  private _state: DeviceState = 'missing';
  private running = false;
  private generation = 0;
  private port: OpenedPort | null = null;
  private timer: ReturnType<typeof setTimeout> | null = null;
  private detection: Promise<void> | null = null;

  constructor(provider: PortProvider, events: DeviceEvents, options?: DeviceManagerOptions) {
    this.provider = provider;
    this.events = events;
    this.serialPath = options?.serialPath;
    this.retryMs = options?.retryMs ?? DEFAULT_RETRY_MS;
  }

  get state(): DeviceState {
    return this._state;
  }

  start(): void {
    if (this.running) return;
    this.running = true;
    this.generation++;
    this.detection = this.detect(this.generation);
  }

  async stop(): Promise<void> {
    this.running = false;
    this.generation++;
    this.clearTimer();
    const port = this.port;
    this.port = null;
    const detection = this.detection;
    this.detection = null;
    if (detection) {
      await detection.catch(() => {});
    }
    if (port) {
      await port.close().catch(() => {});
    }
  }

  private async detect(generation: number): Promise<void> {
    if (!this.running || generation !== this.generation) return;
    try {
      let paths: string[];
      if (this.serialPath !== undefined) {
        paths = [this.serialPath];
      } else {
        paths = await this.provider.list();
      }
      if (!this.running || generation !== this.generation) return;
      if (paths.length === 0) {
        this.setState('missing');
        this.scheduleRetry(generation);
        return;
      }
      if (paths.length > 1) {
        this.setState('ambiguous');
        this.scheduleRetry(generation);
        return;
      }
      let port: OpenedPort;
      try {
        port = await this.provider.open(paths[0]);
      } catch {
        if (!this.running || generation !== this.generation) return;
        this.setState('error');
        this.scheduleRetry(generation);
        return;
      }
      if (!this.running || generation !== this.generation) {
        await port.close().catch(() => {});
        return;
      }
      this.port = port;
      this.events.onOpened();
      port.onData((bytes) => {
        if (this.port === port) {
          this.events.onData(bytes);
        }
      });
      port.onClose(() => {
        if (this.port !== port) return;
        this.port = null;
        this.events.onLost();
        this.setState('missing');
        this.detection = this.detect(this.generation);
      });
      this.setState('ready');
    } catch {
      if (!this.running || generation !== this.generation) return;
      this.setState('error');
      this.scheduleRetry(generation);
    }
  }

  private setState(state: DeviceState): void {
    if (this._state === state) return;
    this._state = state;
    this.events.onState(state);
  }

  private scheduleRetry(generation: number): void {
    if (!this.running || generation !== this.generation) return;
    this.clearTimer();
    this.timer = setTimeout(() => {
      this.timer = null;
      if (!this.running || generation !== this.generation) return;
      this.detection = this.detect(generation);
    }, this.retryMs);
  }

  private clearTimer(): void {
    if (this.timer !== null) {
      clearTimeout(this.timer);
      this.timer = null;
    }
  }
}
