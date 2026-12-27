import { resolve } from 'node:path';
import { startServer } from './server';
import { createLinuxPortProvider } from './port-linux';

function parsePort(value: string | undefined): number {
  if (!value) return 80;
  const parsed = Number.parseInt(value, 10);
  if (!Number.isInteger(parsed) || parsed < 0 || parsed > 65535) return 80;
  return parsed;
}

async function main(): Promise<void> {
  const port = parsePort(process.env.PORT);
  const serialPath = process.env.SERIAL_PATH || undefined;
  const webRoot = process.env.WEB_ROOT || resolve(__dirname, '../web/dist');
  const provider = createLinuxPortProvider();
  const server = await startServer({ port, webRoot, provider, serialPath });
  console.log(`time-grapher: listening on port ${server.port}`);

  const shutdown = async (): Promise<void> => {
    await server.close();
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
  console.error('time-grapher: failed to start:', err);
  process.exit(1);
});
