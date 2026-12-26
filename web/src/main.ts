import './styles.css';
import { Elm } from './Main.elm';
import { Serial } from './serial';
import { Capture, captureFilename } from './capture';
import { svgToPngBlob, downloadPng, copyPng, printGraph } from './export';

const appEl = document.getElementById('app')!;
const capture = new Capture();

function send(msg: Record<string, unknown>): void {
  app.ports.fromJs.send(msg);
}

const serial = new Serial(capture, {
  onConnection: (state, reason) => send({ tag: 'connection', state, reason }),
  onBytes: (bytes) => send({ tag: 'bytes', bytes }),
  onWarning: (code) => send({ tag: 'serialWarning', code }),
  onError: (code) => send({ tag: 'error', code }),
  onCapture: (bytes, full) => send({ tag: 'captureSize', bytes, full }),
});

function loadSettings(): unknown {
  try {
    const raw = localStorage.getItem('time-grapher:settings');
    return raw ? JSON.parse(raw) : null;
  } catch {
    return null;
  }
}

const app = Elm.Main.init({
  node: appEl,
  flags: {
    serialSupported: Serial.supported(),
    grantedPortCount: await Serial.grantedCount(),
    settings: loadSettings(),
  },
});

app.ports.toJs.subscribe(async (msg: Record<string, unknown>) => {
  const tag = msg.tag as string;
  try {
    switch (tag) {
      case 'connect':
        await serial.connect(msg.mode === 'granted' ? 'granted' : 'request');
        break;
      case 'disconnect':
        await serial.disconnect();
        break;
      case 'decodeText': {
        const bytes = new Uint8Array(msg.bytes as number[]);
        const text = new TextDecoder('shift_jis').decode(bytes);
        send({ tag: 'textDecoded', measurementId: msg.measurementId, text });
        break;
      }
      case 'saveSettings':
        localStorage.setItem('time-grapher:settings', JSON.stringify(msg.settings));
        break;
      case 'exportPng': {
        const svg = document.getElementById('export-graph') as unknown as SVGSVGElement | null;
        if (!svg) {
          send({ tag: 'error', code: 'export-failed' });
          break;
        }
        try {
          if (msg.action === 'save') {
            await downloadPng(await svgToPngBlob(svg), `${(msg.filename as string) || 'time-grapher'}.png`);
          } else {
            await copyPng(svg);
          }
          send({ tag: 'exportDone', action: msg.action });
        } catch {
          send({ tag: 'error', code: 'export-failed' });
        }
        break;
      }
      case 'print':
        printGraph();
        break;
      case 'saveCapture': {
        const blob = new Blob([capture.bytes() as BlobPart], { type: 'application/octet-stream' });
        const url = URL.createObjectURL(blob);
        const a = document.createElement('a');
        a.href = url;
        a.download = captureFilename();
        document.body.appendChild(a);
        a.click();
        a.remove();
        URL.revokeObjectURL(url);
        break;
      }
      case 'clearCapture':
        capture.clear();
        send({ tag: 'captureSize', bytes: 0, full: false });
        break;
      case 'setDocumentTitle':
        document.title = (msg.title as string) || 'Time Grapher';
        break;
    }
  } catch {
    send({ tag: 'error', code: 'export-failed' });
  }
});

// Pointer capture delegation
document.addEventListener('pointerdown', (e) => {
  const overlay = (e.target as HTMLElement).closest('#graph-overlay');
  if (overlay) overlay.setPointerCapture(e.pointerId);
});

// Keyboard shortcuts: Ctrl/Cmd+S save, C copy, P print
document.addEventListener('keydown', (e) => {
  const target = e.target as HTMLElement;
  if (target.tagName === 'INPUT' || target.tagName === 'TEXTAREA') return;
  const mod = e.ctrlKey || e.metaKey;
  if (!mod) return;
  if (e.key === 's') {
    e.preventDefault();
    send({ tag: 'shortcut', action: 'save' });
  } else if (e.key === 'c') {
    e.preventDefault();
    send({ tag: 'shortcut', action: 'copy' });
  } else if (e.key === 'p') {
    e.preventDefault();
    send({ tag: 'shortcut', action: 'print' });
  }
});
