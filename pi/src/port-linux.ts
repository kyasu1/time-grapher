import { readdir } from 'node:fs/promises';
import { join } from 'node:path';
import { SerialPort } from 'serialport';
import type { OpenedPort, PortProvider } from './device';

export const SERIAL_OPTIONS: {
  baudRate: 9600;
  dataBits: 8;
  stopBits: 2;
  parity: 'none';
  rtscts: false;
  xon: false;
  xoff: false;
  xany: false;
} = {
  baudRate: 9600,
  dataBits: 8,
  stopBits: 2,
  parity: 'none',
  rtscts: false,
  xon: false,
  xoff: false,
  xany: false,
};

export function wrapPort(port: SerialPort): OpenedPort {
  return {
    onData(cb: (bytes: Uint8Array) => void): void {
      port.on('data', (data: Buffer) => {
        cb(new Uint8Array(data));
      });
    },
    onClose(cb: () => void): void {
      let notified = false;
      let closing = false;
      const notify = () => {
        if (notified) return;
        notified = true;
        cb();
      };
      port.on('close', notify);
      port.on('error', () => {
        if (notified || closing) return;
        if (port.isOpen) {
          closing = true;
          port.close(() => {
            closing = false;
            notify();
          });
        } else {
          notify();
        }
      });
    },
    close(): Promise<void> {
      return new Promise<void>((resolve, reject) => {
        if (!port.isOpen) {
          resolve();
          return;
        }
        port.close((err) => {
          if (err) reject(err);
          else resolve();
        });
      });
    },
  };
}

export function createLinuxPortProvider(directory: string = '/dev/serial/by-id'): PortProvider {
  return {
    async list(): Promise<string[]> {
      try {
        const names = await readdir(directory);
        return names.map((name) => join(directory, name));
      } catch (err) {
        if ((err as NodeJS.ErrnoException).code === 'ENOENT') return [];
        throw err;
      }
    },
    open(path: string): Promise<OpenedPort> {
      return new Promise<OpenedPort>((resolve, reject) => {
        const port = new SerialPort({
          path,
          baudRate: SERIAL_OPTIONS.baudRate,
          dataBits: SERIAL_OPTIONS.dataBits,
          stopBits: SERIAL_OPTIONS.stopBits,
          parity: SERIAL_OPTIONS.parity,
          rtscts: SERIAL_OPTIONS.rtscts,
          xon: SERIAL_OPTIONS.xon,
          xoff: SERIAL_OPTIONS.xoff,
          xany: SERIAL_OPTIONS.xany,
          autoOpen: false,
        });
        port.open((err) => {
          if (err) {
            reject(err);
            return;
          }
          port.set({ dtr: true, rts: false }, (setErr) => {
            if (setErr) {
              console.warn('serial port set failed:', setErr);
            }
          });
          resolve(wrapPort(port));
        });
      });
    },
  };
}
