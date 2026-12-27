import type { OpenedPort, PortProvider } from '../src/device';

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
    this.markClosed();
  }

  send(bytes: Uint8Array): void {
    if (!this.closed) this.dataCb?.(bytes);
  }

  markClosed(): void {
    if (this.closed) return;
    this.closed = true;
    this.closeCb?.();
  }
}

export class FakePortProvider implements PortProvider {
  private plugged: boolean;
  private port: FakePort | null = null;

  constructor(plugged = true) {
    this.plugged = plugged;
  }

  get isOpen(): boolean {
    return this.port !== null && !this.port.closed;
  }

  async list(): Promise<string[]> {
    return this.plugged ? ['/dev/fake-wt2000'] : [];
  }

  async open(_path: string): Promise<OpenedPort> {
    if (!this.plugged) throw new Error('fake port is not plugged');
    const port = new FakePort();
    this.port = port;
    return port;
  }

  plug(): void {
    this.plugged = true;
  }

  unplug(): void {
    this.plugged = false;
    const port = this.port;
    this.port = null;
    port?.markClosed();
  }

  send(bytes: Uint8Array): void {
    this.port?.send(bytes);
  }

  async waitForOpen(timeoutMs = 2000): Promise<void> {
    const start = Date.now();
    while (!this.isOpen) {
      if (Date.now() - start > timeoutMs) throw new Error('fake port did not open');
      await new Promise((resolve) => setTimeout(resolve, 5));
    }
  }
}
