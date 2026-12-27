import http from 'node:http';
import type { IncomingMessage, ServerResponse } from 'node:http';
import { startServer, type RunningServer } from '../src/server';
import { FakePortProvider } from './fake-port';

const APP_PORT = 8099;
const CONTROL_PORT = 8098;
const HOST = '127.0.0.1';

let provider = new FakePortProvider(true);
let server: RunningServer | null = null;
let refuse = false;

async function createServer(): Promise<RunningServer> {
  provider = new FakePortProvider(true);
  return startServer({
    port: APP_PORT,
    host: HOST,
    webRoot: process.env.WEB_ROOT ?? '../web/dist',
    provider,
    refuse: () => refuse,
  });
}

async function reset(): Promise<void> {
  const old = server;
  server = null;
  if (old) await old.close();
  refuse = false;
  server = await createServer();
}

function readBody(req: IncomingMessage): Promise<Buffer> {
  return new Promise<Buffer>((resolve, reject) => {
    const chunks: Buffer[] = [];
    req.on('data', (chunk: Buffer) => {
      chunks.push(chunk);
    });
    req.on('end', () => resolve(Buffer.concat(chunks)));
    req.on('error', reject);
  });
}

function respond(res: ServerResponse, status: number, body = ''): void {
  res.statusCode = status;
  res.setHeader('Content-Type', 'text/plain; charset=utf-8');
  res.end(body);
}

const control = http.createServer((req, res) => {
  void (async () => {
    try {
      if (req.method !== 'POST') {
        respond(res, 405, 'Method Not Allowed');
        return;
      }
      const url = new URL(req.url ?? '/', `http://${HOST}`);
      switch (url.pathname) {
        case '/reset':
          await reset();
          respond(res, 200, 'ok');
          break;
        case '/plug':
          provider.plug();
          respond(res, 200, 'ok');
          break;
        case '/unplug':
          provider.unplug();
          respond(res, 200, 'ok');
          break;
        case '/drop':
          server?.dropClients();
          respond(res, 200, 'ok');
          break;
        case '/refuse':
          refuse = url.searchParams.get('on') === '1';
          respond(res, 200, 'ok');
          break;
        case '/send': {
          const body = await readBody(req);
          provider.send(new Uint8Array(body));
          respond(res, 200, 'ok');
          break;
        }
        default:
          respond(res, 404, 'Not Found');
      }
    } catch (err) {
      respond(res, 500, String(err));
    }
  })();
});

async function main(): Promise<void> {
  server = await createServer();
  await new Promise<void>((resolve) => control.listen(CONTROL_PORT, HOST, resolve));
  console.log(
    `fake server: http://${HOST}:${APP_PORT}/ control http://${HOST}:${CONTROL_PORT}/`,
  );
  const shutdown = async (): Promise<void> => {
    await new Promise<void>((resolve) => control.close(() => resolve()));
    await server?.close();
    process.exit(0);
  };
  process.on('SIGTERM', () => {
    void shutdown();
  });
  process.on('SIGINT', () => {
    void shutdown();
  });
}

void main().catch((err: unknown) => {
  console.error('fake server failed to start:', err);
  process.exit(1);
});
