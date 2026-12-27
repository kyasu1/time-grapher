import './styles.css';
import { Elm } from './Main.elm';
import { Serial } from './serial';
import { PiSource } from './pi-source';
import { Capture, captureFilename } from './capture';
import { svgToPngBlob, downloadPng, copyPng, printGraph } from './export';
import { decodeShiftJis } from './text';
import { readEnvironment } from './environment';

const appEl = document.getElementById('app')!;
const capture = new Capture();

let app: {
  ports: {
    fromJs: { send: (msg: unknown) => void };
    toJs: { subscribe: (callback: (value: unknown) => void) => void };
  };
};

function send(msg: Record<string, unknown>): void {
  app?.ports.fromJs.send(msg);
}

let activeSource: 'usb' | 'server' | null = null;

function handleConnection(state: string, reason: string | null): void {
  if (state === 'disconnected') {
    activeSource = null;
  }
  send({ tag: 'connection', state, reason });
}

const serial = new Serial(capture, {
  onConnection: handleConnection,
  onBytes: (bytes) => send({ tag: 'bytes', bytes }),
  onWarning: (code) => send({ tag: 'serialWarning', code }),
  onError: (code) => send({ tag: 'error', code }),
  onCapture: (bytes, full) => send({ tag: 'captureSize', bytes, full }),
});

const pi = new PiSource(capture, {
  onConnection: handleConnection,
  onBytes: (bytes, at) => send({ tag: 'bytes', bytes, at }),
  onClock: (now, lastMeasurement) => send({ tag: 'clock', now, lastMeasurement }),
  onError: (code) => send({ tag: 'error', code }),
  onCapture: (bytes, full) => send({ tag: 'captureSize', bytes, full }),
});

function loadSettings(): unknown {
  try {
    const raw = localStorage.getItem('time-grapher.settings');
    return raw ? JSON.parse(raw) : null;
  } catch {
    return null;
  }
}

function saveSettings(settings: unknown): void {
  try {
    localStorage.setItem('time-grapher.settings', JSON.stringify(settings));
  } catch {
    /* localStorage が使えなくても動作を続ける */
  }
}

async function exportPng(action: string, filename: unknown): Promise<void> {
  const failCode = action === 'copy' ? 'copy-failed' : 'export-failed';
  try {
    const svg = document.getElementById('export-graph') as unknown as SVGSVGElement | null;
    if (!svg) {
      send({ tag: 'error', code: failCode });
      return;
    }
    if (action === 'save') {
      const name = typeof filename === 'string' && filename ? filename : 'time-grapher.png';
      const blob = await svgToPngBlob(svg);
      await downloadPng(blob, name);
    } else if (action === 'copy') {
      await copyPng(svg);
    } else {
      send({ tag: 'error', code: failCode });
      return;
    }
    send({ tag: 'exportDone', action });
  } catch {
    send({ tag: 'error', code: failCode });
  }
}

function saveCapture(): void {
  const bytes = capture.bytes();
  const blob = new Blob([bytes as BlobPart], { type: 'application/octet-stream' });
  const url = URL.createObjectURL(blob);
  try {
    const a = document.createElement('a');
    a.href = url;
    a.download = captureFilename();
    document.body.appendChild(a);
    a.click();
    a.remove();
  } finally {
    window.setTimeout(() => URL.revokeObjectURL(url), 1000);
  }
}

const environment = readEnvironment(document, window.location, window.isSecureContext);

app = Elm.Main.init({
  node: appEl,
  flags: {
    serialSupported: Serial.supported(),
    grantedPortCount: await Serial.grantedCount(),
    settings: loadSettings(),
    serverSupported: environment.serverSupported,
    servedFrom: environment.servedFrom,
    copySupported: environment.copySupported,
  },
});

app.ports.toJs.subscribe((value: unknown) => {
  const msg = value as Record<string, unknown>;
  const tag = String(msg.tag ?? '');
  switch (tag) {
    case 'connect': {
      // requestPort() がユーザー操作内で同期的に呼ばれるよう、そのまま呼ぶ。
      const mode = msg.mode === 'granted' ? 'granted' : 'request';
      if (msg.source === 'server') {
        activeSource = 'server';
        pi.connect(typeof msg.address === 'string' ? msg.address : '');
      } else {
        activeSource = 'usb';
        void serial.connect(mode);
      }
      break;
    }
    case 'disconnect':
      if (activeSource === 'server') {
        pi.disconnect();
      } else {
        void serial.disconnect();
      }
      activeSource = null;
      break;
    case 'recover':
      if (activeSource === 'server') {
        pi.recover();
      }
      break;
    case 'decodeText': {
      const bytes = Uint8Array.from(msg.bytes as number[]);
      let text = '';
      try {
        text = decodeShiftJis(bytes);
      } catch {
        text = '';
      }
      send({ tag: 'textDecoded', measurementId: msg.measurementId, text });
      break;
    }
    case 'saveSettings':
      saveSettings(msg.settings);
      break;
    case 'exportPng':
      void exportPng(String(msg.action), msg.filename);
      break;
    case 'print':
      printGraph();
      break;
    case 'saveCapture':
      saveCapture();
      break;
    case 'clearCapture':
      capture.clear();
      send({ tag: 'captureSize', bytes: 0, full: false });
      break;
    case 'setDocumentTitle':
      document.title =
        typeof msg.title === 'string' && msg.title.length > 0 ? msg.title : 'Time Grapher';
      break;
    default:
      console.warn('unknown toJs tag', tag);
  }
});

window.addEventListener('online', () => pi.checkNow());
document.addEventListener('visibilitychange', () => {
  if (document.visibilityState === 'visible') {
    pi.checkNow();
  }
});

// SVG ハンドルへのドラッグ中のポインターキャプチャを TypeScript の委譲リスナーで行う。
document.addEventListener('pointerdown', (e) => {
  const target = e.target as Element | null;
  const overlay = target?.closest?.('#graph-overlay') as HTMLElement | null;
  if (overlay && typeof overlay.setPointerCapture === 'function') {
    try {
      overlay.setPointerCapture(e.pointerId);
    } catch {
      /* ignore */
    }
  }
});

// 同じファイルを続けて再生できるよう、選択後に file input の値を空にする。
document.addEventListener('change', (e) => {
  const target = e.target as HTMLInputElement | null;
  if (target && target.tagName === 'INPUT' && target.type === 'file') {
    window.setTimeout(() => {
      target.value = '';
    }, 0);
  }
});

// 保存欄の入力欄がフォーカスされたら全選択する。
document.addEventListener('focusin', (e) => {
  const target = e.target as HTMLInputElement | null;
  if (target && target.id === 'save-filename' && typeof target.select === 'function') {
    target.select();
  }
});

// ショートカットと、測定線ハンドル上の矢印キーの既定動作を抑止する。
document.addEventListener('keydown', (e) => {
  if (e.key === 'Escape' && !e.isComposing && e.keyCode !== 229) {
    const saveCancel = document.getElementById('save-cancel');
    if (saveCancel instanceof HTMLButtonElement) {
      e.preventDefault();
      saveCancel.click();
      return;
    }
    const connectCancel = document.getElementById('connect-cancel');
    if (connectCancel instanceof HTMLButtonElement) {
      e.preventDefault();
      connectCancel.click();
      return;
    }
  }

  const target = e.target as HTMLElement | null;
  if (
    target &&
    typeof target.closest === 'function' &&
    target.closest('[data-rate-handle]') &&
    !e.ctrlKey &&
    !e.metaKey &&
    !e.altKey &&
    ['ArrowLeft', 'ArrowRight', 'ArrowUp', 'ArrowDown'].includes(e.key)
  ) {
    e.preventDefault();
  }

  const mod = e.ctrlKey || e.metaKey;
  if (!mod || e.altKey) return;
  const key = e.key.toLowerCase();
  const editing =
    !!target &&
    (target.tagName === 'INPUT' ||
      target.tagName === 'TEXTAREA' ||
      target.isContentEditable);

  if (key === 's') {
    e.preventDefault();
    send({ tag: 'shortcut', action: 'save' });
  } else if (key === 'p') {
    e.preventDefault();
    send({ tag: 'shortcut', action: 'print' });
  } else if (key === 'c') {
    const selection = window.getSelection()?.toString() ?? '';
    if (editing || selection.length > 0) return;
    e.preventDefault();
    send({ tag: 'shortcut', action: 'copy' });
  }
});
