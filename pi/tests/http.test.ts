import { describe, it, expect, beforeAll, afterAll } from 'vitest';
import http from 'node:http';
import { mkdtemp, mkdir, writeFile, symlink, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createStaticHandler } from '../src/http';

const META = '<meta name="time-grapher-source" content="pi">';

let root: string;
let outside: string;
let server: http.Server;
let port: number;

interface Response {
  status: number;
  headers: http.IncomingHttpHeaders;
  body: string;
}

function request(path: string, method = 'GET'): Promise<Response> {
  return new Promise((resolve, reject) => {
    const req = http.request({ host: '127.0.0.1', port, path, method }, (res) => {
      let body = '';
      res.setEncoding('utf8');
      res.on('data', (chunk) => {
        body += chunk;
      });
      res.on('end', () => resolve({ status: res.statusCode ?? 0, headers: res.headers, body }));
    });
    req.on('error', reject);
    req.end();
  });
}

beforeAll(async () => {
  root = await mkdtemp(join(tmpdir(), 'tg-http-root-'));
  outside = await mkdtemp(join(tmpdir(), 'tg-http-outside-'));
  await mkdir(join(root, 'assets'));
  await writeFile(
    join(root, 'index.html'),
    '<!doctype html><html><head><title>Time Grapher</title></head><body>ok</body></html>',
  );
  await writeFile(join(root, 'assets', 'x.js'), 'console.log(1);');
  await writeFile(join(outside, 'secret'), 'TOP SECRET');
  await symlink(join(outside, 'secret'), join(root, 'link'));
  server = http.createServer(createStaticHandler(root));
  await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve));
  const address = server.address();
  port = typeof address === 'object' && address !== null ? address.port : 0;
});

afterAll(async () => {
  await new Promise<void>((resolve) => server.close(() => resolve()));
  await rm(root, { recursive: true, force: true });
  await rm(outside, { recursive: true, force: true });
});

describe('createStaticHandler', () => {
  it('/ と /index.html に meta を </head> の直前に1回だけ入れる', async () => {
    for (const path of ['/', '/index.html']) {
      const res = await request(path);
      expect(res.status).toBe(200);
      expect(res.body.split(META).length - 1).toBe(1);
      const head = res.body.indexOf('</head>');
      expect(head).toBeGreaterThanOrEqual(0);
      expect(res.body.slice(head - META.length, head)).toBe(META);
      expect(res.headers['cache-control']).toBe('no-cache');
    }
  });

  it('/assets/x.js は text/javascript と長期キャッシュ', async () => {
    const res = await request('/assets/x.js');
    expect(res.status).toBe(200);
    expect(res.headers['content-type']).toBe('text/javascript');
    expect(res.headers['cache-control']).toBe('public, max-age=31536000, immutable');
    expect(res.body).toBe('console.log(1);');
  });

  it('HEAD は本文なし、POST は 405、ないファイルは 404', async () => {
    const head = await request('/', 'HEAD');
    expect(head.status).toBe(200);
    expect(head.body).toBe('');

    const post = await request('/', 'POST');
    expect(post.status).toBe(405);

    const missing = await request('/no-such-file.js');
    expect(missing.status).toBe(404);
  });

  it('フォルダの外を返さない', async () => {
    for (const path of ['/../secret', '/%2e%2e/secret', '/%E0%A4%A', '/link']) {
      const res = await request(path);
      expect(res.status).toBe(404);
      expect(res.body).not.toContain('TOP SECRET');
    }
  });
});
