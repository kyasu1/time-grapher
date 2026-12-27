import http from 'node:http';
import { randomUUID } from 'node:crypto';
import { performance } from 'node:perf_hooks';
import type { DeviceState } from '../../web/src/protocol-pi';
import { createStaticHandler } from './http';
import { Relay } from './relay';
import { ReceiveLog } from './log';
import { DeviceManager, type PortProvider } from './device';

export interface RunningServer {
  port: number;
  close(): Promise<void>;
  dropClients(): void;
}

export interface StartServerOptions {
  port: number;
  webRoot: string;
  provider: PortProvider;
  serialPath?: string;
  host?: string;
  refuse?: () => boolean;
  openTimeoutMs?: number;
  retryMs?: number;
}

export function startServer(options: StartServerOptions): Promise<RunningServer> {
  return new Promise<RunningServer>((resolve, reject) => {
    const now = (): number => Math.floor(performance.now());
    const log = new ReceiveLog({ now });
    let device: DeviceManager | null = null;

    const relay = new Relay({
      log,
      now,
      deviceState: (): DeviceState => device?.state ?? 'missing',
      openTimeoutMs: options.openTimeoutMs,
    });

    device = new DeviceManager(
      options.provider,
      {
        onOpened: () => {
          log.begin(randomUUID());
        },
        onData: (bytes) => {
          log.append(bytes);
        },
        onLost: () => {
          relay.endSession();
        },
        onState: (state) => {
          console.log(
            `time-grapher: device ${state}${log.session !== null ? ` (session ${log.session})` : ''}`,
          );
          relay.broadcastDevice(state);
        },
      },
      { serialPath: options.serialPath, retryMs: options.retryMs },
    );

    const staticHandler = createStaticHandler(options.webRoot);
    const server = http.createServer((req, res) => {
      const pathname = (req.url ?? '/').split('?')[0];
      if (pathname === '/ws') {
        res.statusCode = 404;
        res.setHeader('Content-Type', 'text/plain; charset=utf-8');
        res.end('Not Found');
        return;
      }
      staticHandler(req, res);
    });

    server.on('upgrade', (req, socket, head) => {
      socket.on('error', () => {});
      if (options.refuse?.()) {
        socket.write('HTTP/1.1 503 Service Unavailable\r\nConnection: close\r\n\r\n');
        socket.destroy();
        return;
      }
      relay.handleUpgrade(req, socket, head);
    });

    server.on('error', reject);

    const onListening = () => {
      device!.start();
      const address = server.address();
      const port =
        typeof address === 'object' && address !== null ? address.port : options.port;
      resolve({
        port,
        close: async () => {
          await relay.close();
          await device!.stop();
          await new Promise<void>((done) => {
            server.close(() => done());
            server.closeAllConnections();
          });
        },
        dropClients: () => relay.dropClients(),
      });
    };
    if (options.host !== undefined) {
      server.listen(options.port, options.host, onListening);
    } else {
      server.listen(options.port, onListening);
    }
  });
}
