import { readFile, realpath, stat } from 'node:fs/promises';
import { extname, resolve, sep } from 'node:path';
import type { IncomingMessage, ServerResponse } from 'node:http';

const SOURCE_META = '<meta name="time-grapher-source" content="pi">';
const ASSET_CACHE = 'public, max-age=31536000, immutable';

const MIME_TYPES: Record<string, string> = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'text/javascript',
  '.mjs': 'text/javascript',
  '.css': 'text/css',
  '.json': 'application/json',
  '.svg': 'image/svg+xml',
  '.png': 'image/png',
  '.ico': 'image/x-icon',
  '.webmanifest': 'application/manifest+json',
  '.txt': 'text/plain; charset=utf-8',
};

function isWithin(root: string, target: string): boolean {
  if (target === root) return true;
  const prefix = root.endsWith(sep) ? root : root + sep;
  return target.startsWith(prefix);
}

function notFound(res: ServerResponse): void {
  res.statusCode = 404;
  res.setHeader('Content-Type', 'text/plain; charset=utf-8');
  res.end('Not Found');
}

function methodNotAllowed(res: ServerResponse): void {
  res.statusCode = 405;
  res.setHeader('Allow', 'GET, HEAD');
  res.setHeader('Content-Type', 'text/plain; charset=utf-8');
  res.end('Method Not Allowed');
}

export function createStaticHandler(
  webRoot: string,
): (req: IncomingMessage, res: ServerResponse) => void {
  const root = resolve(webRoot);

  async function handle(req: IncomingMessage, res: ServerResponse): Promise<void> {
    try {
      const method = (req.method ?? 'GET').toUpperCase();
      if (method !== 'GET' && method !== 'HEAD') {
        methodNotAllowed(res);
        return;
      }

      const rawUrl = req.url ?? '/';
      const pathPart = rawUrl.split('?')[0].split('#')[0];
      let decoded: string;
      try {
        decoded = decodeURIComponent(pathPart);
      } catch {
        notFound(res);
        return;
      }
      if (!decoded.startsWith('/') || decoded.includes('\0')) {
        notFound(res);
        return;
      }

      const target = decoded === '/' ? resolve(root, 'index.html') : resolve(root, '.' + decoded);
      if (!isWithin(root, target)) {
        notFound(res);
        return;
      }

      const realRoot = await realpath(root).catch(() => null);
      if (!realRoot) {
        notFound(res);
        return;
      }
      const realTarget = await realpath(target).catch(() => null);
      if (!realTarget || !isWithin(realRoot, realTarget)) {
        notFound(res);
        return;
      }
      const info = await stat(realTarget).catch(() => null);
      if (!info || !info.isFile()) {
        notFound(res);
        return;
      }

      let body: Buffer = await readFile(realTarget);
      const ext = extname(target).toLowerCase();
      const contentType = MIME_TYPES[ext] ?? 'application/octet-stream';

      if (decoded === '/' || decoded === '/index.html') {
        let html = body.toString('utf8');
        if (!html.includes('name="time-grapher-source"')) {
          const headIndex = html.indexOf('</head>');
          if (headIndex >= 0) {
            html = html.slice(0, headIndex) + SOURCE_META + html.slice(headIndex);
          } else {
            html = SOURCE_META + html;
          }
        }
        body = Buffer.from(html, 'utf8');
        res.setHeader('Cache-Control', 'no-cache');
      } else if (decoded.startsWith('/assets/')) {
        res.setHeader('Cache-Control', ASSET_CACHE);
      } else {
        res.setHeader('Cache-Control', 'no-cache');
      }

      res.statusCode = 200;
      res.setHeader('Content-Type', contentType);
      res.setHeader('Content-Length', String(body.length));
      if (method === 'HEAD') {
        res.end();
      } else {
        res.end(body);
      }
    } catch {
      if (!res.headersSent) {
        res.statusCode = 500;
        res.setHeader('Content-Type', 'text/plain; charset=utf-8');
        res.end('Internal Server Error');
      } else {
        res.end();
      }
    }
  }

  return (req, res) => {
    void handle(req, res);
  };
}
