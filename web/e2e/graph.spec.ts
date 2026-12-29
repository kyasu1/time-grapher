import { test, expect, type Page } from '@playwright/test';
import { readFileSync } from 'node:fs';

const fixture = (name: string) => `tests-ts/fixtures/${name}`;
const capture = (name: string) => `tests/fixtures/captures/${name}`;

function damagedConcatenatedReplay(): Buffer {
  const first = Buffer.from(readFileSync(capture('05-f7-as-f8.bin')));
  const pattern = Buffer.from([0x1b, 0x40, 0x1d, 0x2a, 0x30, 0x01]);
  const positions: number[] = [];
  let index = first.indexOf(pattern);
  while (index !== -1) {
    positions.push(index);
    index = first.indexOf(pattern, index + 1);
  }
  expect(positions.length).toBe(375);
  for (const position of positions.slice(240)) {
    first[position] = 0x00;
    first[position + 2] = 0x00;
  }
  return Buffer.concat([
    first,
    readFileSync(capture('02-early-stop.bin')),
    readFileSync(capture('05-f7-as-f8.bin')),
  ]);
}

async function openApp(page: Page): Promise<void> {
  await page.goto('/');
  await expect(page.getByRole('heading', { name: 'Time Grapher' })).toBeVisible();
}

async function replay(page: Page, file: string): Promise<void> {
  await page.locator('input[type="file"]').setInputFiles(file);
  await expect(page.locator('#graph')).toBeVisible();
  await expect(page.locator('#finish-notice')).toBeVisible({ timeout: 20_000 });
}

async function openSaveDialog(page: Page): Promise<void> {
  await page.locator('header').getByRole('button', { name: '保存', exact: true }).click();
  await expect(page.locator('#save-filename')).toBeVisible();
}

async function saveWithName(page: Page, name: string): Promise<string> {
  await openSaveDialog(page);
  await page.locator('#save-filename').fill(name);
  const downloadPromise = page.waitForEvent('download');
  await page.getByRole('button', { name: 'ダウンロード', exact: true }).click();
  const download = await downloadPromise;
  return download.suggestedFilename();
}

async function savePngBytes(page: Page, name: string): Promise<Buffer> {
  await openSaveDialog(page);
  await page.locator('#save-filename').fill(name);
  const downloadPromise = page.waitForEvent('download');
  await page.getByRole('button', { name: 'ダウンロード', exact: true }).click();
  const download = await downloadPromise;
  const path = await download.path();
  expect(path).not.toBeNull();
  return readFileSync(path!);
}

function rowBytes(): number[] {
  return [
    0x1d, 0x2a, 0x30, 0x01,
    ...Array(192).fill(0),
    0x80,
    ...Array(191).fill(0),
    0x1d, 0x2f, 0x00,
  ];
}

async function installFakeSerial(page: Page, rememberUsb = true): Promise<void> {
  await page.addInitScript((remember: boolean) => {
    if (remember) {
      try {
        if (localStorage.getItem('time-grapher.settings') === null) {
          localStorage.setItem('time-grapher.settings', JSON.stringify({ connectionSource: 'usb' }));
        }
      } catch {
        /* ignore */
      }
    }
    interface FakePort {
      readable: ReadableStream<Uint8Array>;
      open: () => Promise<void>;
      close: () => Promise<void>;
      setSignals: () => Promise<void>;
      forget: () => Promise<void>;
      ondisconnect: ((event: Event) => void) | null;
      _enqueue: (bytes: number[]) => void;
      _lost: () => void;
    }
    interface PendingRequest {
      resolve: (port: FakePort) => void;
      reject: (error: unknown) => void;
    }
    const state: {
      holdRequest: boolean;
      holdClose: boolean;
      pendingRequest: PendingRequest | null;
      pendingClose: (() => void) | null;
      currentPort: FakePort | null;
    } = {
      holdRequest: false,
      holdClose: false,
      pendingRequest: null,
      pendingClose: null,
      currentPort: null,
    };
    const makePort = (): FakePort => {
      let controller: ReadableStreamDefaultController<Uint8Array> | null = null;
      const stream = new ReadableStream<Uint8Array>({
        start(c) {
          controller = c;
        },
      });
      const port: FakePort = {
        readable: stream,
        open: async () => {},
        close: async () => {
          if (state.holdClose) {
            await new Promise<void>((resolve) => {
              state.pendingClose = resolve;
            });
          }
        },
        setSignals: async () => {},
        forget: async () => {},
        ondisconnect: null,
        _enqueue(bytes: number[]) {
          controller?.enqueue(new Uint8Array(bytes));
        },
        _lost() {
          port.ondisconnect?.(new Event('disconnect'));
        },
      };
      state.currentPort = port;
      return port;
    };
    const fake = {
      getPorts: async () => [],
      requestPort: () => {
        if (state.holdRequest) {
          return new Promise<FakePort>((resolve, reject) => {
            state.pendingRequest = { resolve, reject };
          });
        }
        return Promise.resolve(makePort());
      },
      addEventListener() {},
      removeEventListener() {},
    };
    Object.defineProperty(navigator, 'serial', { value: fake, configurable: true });
    (window as unknown as { __fakeSerial: unknown }).__fakeSerial = {
      setHoldRequest(value: boolean) {
        state.holdRequest = value;
      },
      resolveRequest() {
        const pending = state.pendingRequest;
        state.pendingRequest = null;
        pending?.resolve(makePort());
      },
      setHoldClose(value: boolean) {
        state.holdClose = value;
      },
      resolveClose() {
        const resolve = state.pendingClose;
        state.pendingClose = null;
        resolve?.();
      },
      sendBytes(bytes: number[]) {
        state.currentPort?._enqueue(bytes);
      },
      losePort() {
        state.currentPort?._lost();
      },
    };
  }, rememberUsb);
}

async function disableSerial(page: Page): Promise<void> {
  await page.addInitScript(() => {
    try {
      delete (Navigator.prototype as unknown as { serial?: unknown }).serial;
    } catch {
      /* ignore */
    }
    try {
      delete (navigator as unknown as { serial?: unknown }).serial;
    } catch {
      /* ignore */
    }
  });
}

async function fakeSerial(page: Page, method: string, arg?: unknown): Promise<void> {
  await page.evaluate(
    ({ method, arg }) => {
      const control = (window as unknown as { __fakeSerial: Record<string, (value?: unknown) => void> })
        .__fakeSerial;
      control[method](arg);
    },
    { method, arg },
  );
}

async function connectionInfo(page: Page) {
  return await page.evaluate(() => {
    const el = document.getElementById('connection');
    if (!el) return null;
    const state = el.querySelector('.conn-state');
    const sourceEl = el.querySelector('.conn-source');
    const addressEl = el.querySelector('.conn-address');
    const labelEl = el.querySelector('.conn-label');
    const svg = el.querySelector('.conn-icon svg');
    const button = el.querySelector('button:not(#change-source)');
    const style = getComputedStyle(el);
    const svgStyle = svg ? getComputedStyle(svg) : null;
    return {
      text: (labelEl?.textContent ?? '').trim(),
      source: (sourceEl?.textContent ?? '').trim(),
      address: (addressEl?.textContent ?? '').trim(),
      background: style.backgroundColor,
      color: style.color,
      borderStyle: style.borderTopStyle,
      icon: {
        circle: !!svg?.querySelector('circle'),
        dashed: !!svg?.querySelector('circle[stroke-dasharray]'),
        path: !!svg?.querySelector('path'),
        line: !!svg?.querySelector('line'),
      },
      animation: svgStyle?.animationName ?? '',
      button: button ? (button.textContent ?? '').trim() : null,
    };
  });
}

async function runInfo(page: Page) {
  return await page.evaluate(() => {
    const run = document.getElementById('run');
    const heading = document.getElementById('phase-status');
    const detail = document.getElementById('phase-detail');
    const main = run?.querySelector('button.main');
    const progress = document.getElementById('progress');
    const fill = progress?.querySelector('i');
    return {
      heading: (heading?.textContent ?? '').trim(),
      detail: (detail?.textContent ?? '').trim(),
      tone: run ? getComputedStyle(run).backgroundColor : '',
      main: main ? (main.textContent ?? '').trim() : '',
      mainDisabled: main instanceof HTMLButtonElement ? main.disabled : null,
      progressNow: progress?.getAttribute('aria-valuenow'),
      progressMax: progress?.getAttribute('aria-valuemax'),
      progressColor: fill ? getComputedStyle(fill).backgroundColor : '',
      progressWidth: fill ? (fill as HTMLElement).style.width : '',
    };
  });
}

async function dialInfo(page: Page) {
  return await page.evaluate(() => {
    const dial = document.getElementById('dial');
    if (!dial) return null;
    const svg = dial.querySelector('svg');
    const needle = svg?.querySelector('[data-needle]');
    const value = svg?.querySelector('#instrument-value');
    return {
      needle: needle?.getAttribute('transform') ?? null,
      value: (value?.textContent ?? '').trim(),
      label: dial.getAttribute('aria-label') ?? '',
    };
  });
}

async function dragOnGraph(
  page: Page,
  x1: number,
  y1: number,
  x2: number,
  y2: number,
): Promise<void> {
  const box = await page.locator('#graph-overlay').boundingBox();
  expect(box).not.toBeNull();
  await page.mouse.move(box!.x + x1, box!.y + y1);
  await page.mouse.down();
  await page.mouse.move(box!.x + x2, box!.y + y2, { steps: 5 });
  await page.mouse.up();
}

async function rateLineWidths(page: Page, selector: string): Promise<string[]> {
  return await page.evaluate(
    (sel) =>
      Array.from(document.querySelectorAll(`${sel} line[stroke="red"]`)).map(
        (line) => line.getAttribute('stroke-width') ?? '',
      ),
    selector,
  );
}

function readCaptureRows(path: string): number[][] {
  const buf = readFileSync(path);
  const rows: number[][] = [];
  for (let i = 0; i < buf.length - 4; i++) {
    if (
      buf[i] === 0x1d &&
      buf[i + 1] === 0x2a &&
      buf[i + 2] === 0x30 &&
      buf[i + 3] === 0x01
    ) {
      const end = i + 391;
      if (
        end <= buf.length &&
        buf[end - 3] === 0x1d &&
        buf[end - 2] === 0x2f &&
        buf[end - 1] === 0x00
      ) {
        rows.push(Array.from(buf.subarray(i, end)));
        i = end - 1;
      }
    }
  }
  return rows;
}

async function sendRows(
  page: Page,
  rows: number[][],
  from: number,
  to: number,
): Promise<void> {
  const bytes: number[] = [];
  for (let i = from; i < to; i++) {
    if (bytes.length > 0) bytes.push(0x1b, 0x40);
    for (const byte of rows[i]) bytes.push(byte);
  }
  await fakeSerial(page, 'sendBytes', bytes);
}

async function connectAndArm(page: Page): Promise<void> {
  await page.getByRole('button', { name: '接続', exact: true }).click();
  await expect.poll(async () => (await connectionInfo(page))?.text).toBe('接続済み');
  await page.getByRole('button', { name: '測定待機', exact: true }).click();
  await expect
    .poll(async () => (await runInfo(page)).heading)
    .toBe('WT-2000の赤ボタンを押してください');
}

function gridRowBytes(separator: boolean): number[] {
  const data = new Array<number>(384).fill(0);
  for (const bit of [0x80, 0x20, 0x08, 0x02]) {
    data[0] |= bit;
    data[383] |= bit;
  }
  for (const bit of [0x80, 0x08]) data[192] |= bit;
  if (separator) {
    for (let col = 12; col <= 372; col += 4) data[col] |= 0x01;
  }
  return [0x1d, 0x2a, 0x30, 0x01, ...data, 0x1d, 0x2f, 0x00];
}

async function previewSummary(page: Page) {
  return await page.evaluate(() => {
    const group = document.querySelector('#graph [data-grid-preview="true"]');
    const paths = group ? Array.from(group.querySelectorAll('path')) : [];
    const kinds: string[] = [];
    const separatorRows = new Set<number>();
    const columns = new Set<number>();
    const columnsByKind: Record<string, Set<number>> = {};
    let dots = 0;
    let minBeat: number | null = null;
    let maxBeat: number | null = null;
    for (const path of paths) {
      const kind = path.getAttribute('data-grid-kind') ?? '';
      kinds.push(kind);
      const d = path.getAttribute('d') ?? '';
      for (const match of d.matchAll(/M(-?[\d.]+) (-?[\d.]+)h([\d.]+)v([\d.]+)h-[\d.]+z/g)) {
        const x = Number(match[1]);
        const y = Number(match[2]);
        dots += 1;
        minBeat = minBeat === null ? y : Math.min(minBeat, y);
        maxBeat = maxBeat === null ? y : Math.max(maxBeat, y);
        columns.add(x);
        if (!columnsByKind[kind]) columnsByKind[kind] = new Set();
        columnsByKind[kind].add(x);
        if (kind === 'separator' && (y - 7) % 8 === 0) separatorRows.add((y - 7) / 8);
      }
    }
    const columnsByKindSorted: Record<string, number[]> = {};
    for (const [kind, set] of Object.entries(columnsByKind)) {
      columnsByKindSorted[kind] = Array.from(set).sort((a, b) => a - b);
    }
    return {
      exists: !!group,
      ariaHidden: group?.getAttribute('aria-hidden') ?? null,
      transform: group?.getAttribute('transform') ?? null,
      kinds,
      pathCount: paths.length,
      dots,
      minBeat,
      maxBeat,
      separatorRows: Array.from(separatorRows).sort((a, b) => a - b),
      columns: Array.from(columns).sort((a, b) => a - b),
      columnsByKind: columnsByKindSorted,
    };
  });
}

async function previewRectsInRange(
  page: Page,
  minBeat: number,
  maxBeat: number,
): Promise<string[]> {
  return await page.evaluate(
    ({ minBeat, maxBeat }) => {
      const group = document.querySelector('#graph [data-grid-preview="true"]');
      const paths = group ? Array.from(group.querySelectorAll('path')) : [];
      const rects: string[] = [];
      for (const path of paths) {
        const d = path.getAttribute('d') ?? '';
        for (const match of d.matchAll(/M(-?[\d.]+) (-?[\d.]+)h([\d.]+)v([\d.]+)h-[\d.]+z/g)) {
          const y = Number(match[2]);
          if (y >= minBeat && y <= maxBeat) {
            rects.push(`${Number(match[1])},${y},${Number(match[3])},${Number(match[4])}`);
          }
        }
      }
      return rects.sort();
    },
    { minBeat, maxBeat },
  );
}

async function receivedRowRectsInRange(
  page: Page,
  rowIndex: number,
  minBeat: number,
  maxBeat: number,
): Promise<string[] | null> {
  return await page.evaluate(
    ({ rowIndex, minBeat, maxBeat }) => {
      const rowPaths = Array.from(
        document.querySelectorAll('#graph > g[transform] > g > path'),
      );
      const path = rowPaths[rowIndex];
      if (!path) return null;
      const d = path.getAttribute('d') ?? '';
      const rects: string[] = [];
      for (const match of d.matchAll(/M(-?[\d.]+) (-?[\d.]+)h([\d.]+)v([\d.]+)h-[\d.]+z/g)) {
        const y = Number(match[2]);
        if (y >= minBeat && y <= maxBeat) {
          rects.push(`${Number(match[1])},${y},${Number(match[3])},${Number(match[4])}`);
        }
      }
      return rects.sort();
    },
    { rowIndex, minBeat, maxBeat },
  );
}

test('再生でグラフが描かれ、条件と打点数が表示される', async ({ page }) => {
  await openApp(page);
  await replay(page, fixture('rate_plus20.bin'));
  await expect(page.locator('#phase-status')).toHaveText('途中で終了しました');
  await expect(page.locator('#point-count')).toHaveText('1,200 / 3,000 打点');
  await expect
    .poll(async () => (await page.locator('#graph').textContent()) ?? '')
    .toContain('No.12/26_13:00:00_+25C3  F=6.0');
  await expect(page).toHaveTitle('✓ 測定終了 – Time Grapher');
  await expect(page.locator('#finish-notice')).toContainText('✓ 測定終了');
});

test('保存欄の初期値はタイムスタンプで、禁止文字は置換され .png は重ならない', async ({
  page,
}) => {
  await openApp(page);
  await replay(page, fixture('rate0.bin'));

  await openSaveDialog(page);
  const input = page.locator('#save-filename');
  await expect(input).toHaveValue(/^\d{8}_\d{6}$/);
  await expect(input).toBeFocused();
  const selection = await input.evaluate((el: HTMLInputElement) => ({
    start: el.selectionStart,
    end: el.selectionEnd,
    length: el.value.length,
  }));
  expect(selection.start).toBe(0);
  expect(selection.end).toBe(selection.length);
  expect(selection.length).toBeGreaterThan(0);

  expect(await saveWithName(page, ' 時計/テスト:1?  ')).toBe('時計_テスト_1_.png');
  expect(await saveWithName(page, 'foo')).toBe('foo.png');
  expect(await saveWithName(page, 'foo.png')).toBe('foo.png');
  expect(await saveWithName(page, 'abc...')).toBe('abc.png');
});

test('保存欄を開いたまま新しい測定が始まると欄を閉じてダウンロードしない', async ({
  page,
}) => {
  await openApp(page);
  await replay(page, fixture('rate0.bin'));
  await openSaveDialog(page);

  let downloaded = false;
  page.on('download', () => {
    downloaded = true;
  });

  await page.locator('input[type="file"]').setInputFiles(fixture('rate0.bin'));

  await expect(page.locator('#save-filename')).toHaveCount(0);
  await expect(page.locator('#notice')).toContainText(
    '新しい測定が始まったため、保存を中止しました',
  );
  await page.waitForTimeout(200);
  expect(downloaded).toBe(false);
});

test('+20 の合成データで beat 1080 の点が +20 の目盛りに一致する', async ({ page }) => {
  await openApp(page);
  await replay(page, fixture('rate_plus20.bin'));
  await expect
    .poll(async () => (await page.locator('#graph').textContent()) ?? '')
    .toContain('F=6.0');

  const measure = async (orientation: 'horizontal' | 'vertical') => {
    if (orientation === 'vertical') {
      await page.getByLabel('縦', { exact: true }).check();
      await expect
        .poll(async () => page.locator('#graph g[transform]').first().getAttribute('transform'))
        .toContain('416 48');
    }
    return await page.evaluate((o) => {
      const svg = document.getElementById('graph') as unknown as SVGSVGElement;
      const paths = Array.from(svg.querySelectorAll('path'));
      let match: { el: SVGPathElement; column: number } | null = null;
      for (const el of paths) {
        const d = el.getAttribute('d') ?? '';
        const m = d.match(/M(\d+(?:\.\d+)?) 1080h/);
        if (m) {
          match = { el, column: Number(m[1]) };
          break;
        }
      }
      if (!match) return { error: 'point not found' };
      const tick = Array.from(svg.querySelectorAll('text')).find(
        (t) => t.textContent === '+20',
      );
      if (!tick) return { error: 'tick not found' };
      const ctm = match.el.getScreenCTM();
      if (!ctm) return { error: 'ctm missing' };
      const pt = svg.createSVGPoint();
      pt.x = match.column;
      pt.y = 1080;
      const sp = pt.matrixTransform(ctm);
      const rect = tick.getBoundingClientRect();
      const graphRect = svg.getBoundingClientRect();
      return {
        orientation: o,
        point: { x: sp.x, y: sp.y },
        tick: { x: rect.x + rect.width / 2, y: rect.y + rect.height / 2 },
        graphMidX: graphRect.left + graphRect.width / 2,
      };
    }, orientation);
  };

  const h = await measure('horizontal');
  expect(h.error).toBeUndefined();
  expect(Math.abs(h.point!.x - h.tick!.x)).toBeLessThanOrEqual(2);

  const v = await measure('vertical');
  expect(v.error).toBeUndefined();
  expect(Math.abs(v.point!.y - v.tick!.y)).toBeLessThanOrEqual(2);
  expect(v.tick!.x).toBeGreaterThan(v.graphMidX!);
  expect(v.point!.x).toBeGreaterThan(v.graphMidX!);
});

test('測定線を作成して PNG を保存でき、寸法が倍率1.0の値と一致する', async ({ page }) => {
  await openApp(page);
  await replay(page, fixture('rate0.bin'));

  const overlay = page.locator('#graph-overlay');
  const box = await overlay.boundingBox();
  expect(box).not.toBeNull();
  await page.mouse.move(box!.x + 100, box!.y + 100);
  await page.mouse.down();
  await page.mouse.move(box!.x + 320, box!.y + 220, { steps: 5 });
  await page.mouse.up();
  await expect(page.locator('aside li').filter({ hasText: '秒/日' })).toHaveCount(1);

  await openSaveDialog(page);
  await page.locator('#save-filename').fill('line');
  const downloadPromise = page.waitForEvent('download');
  await page.getByRole('button', { name: 'ダウンロード', exact: true }).click();
  const download = await downloadPromise;
  const path = await download.path();
  expect(path).not.toBeNull();
  const png = readFileSync(path!);
  expect(png.readUInt32BE(16)).toBe(3084);
  expect(png.readUInt32BE(20)).toBe(496);

  // 縦向き・倍率1.0
  await page.getByLabel('縦', { exact: true }).check();
  await expect
    .poll(async () => page.locator('#graph g[transform]').first().getAttribute('transform'))
    .toContain('416 48');
  await openSaveDialog(page);
  await page.locator('#save-filename').fill('vertical');
  const downloadPromise2 = page.waitForEvent('download');
  await page.getByRole('button', { name: 'ダウンロード', exact: true }).click();
  const download2 = await downloadPromise2;
  const path2 = await download2.path();
  const png2 = readFileSync(path2!);
  expect(png2.readUInt32BE(16)).toBe(448);
  expect(png2.readUInt32BE(20)).toBe(3076);
});

test('印刷時は最上位要素が白背景で、横はA4横・縦はA4縦の1ページPDFになる', async ({ page }) => {
  await openApp(page);
  await replay(page, fixture('rate0.bin'));

  const countPages = (pdf: Buffer) => {
    const text = pdf.toString('latin1');
    return (text.match(/\/Type\s*\/Page\b(?!s)/g) ?? []).length;
  };
  const mediaBox = (pdf: Buffer) => {
    const text = pdf.toString('latin1');
    const m = text.match(/\/MediaBox\s*\[\s*([\d.]+)\s+([\d.]+)\s+([\d.]+)\s+([\d.]+)\s*\]/);
    if (!m) throw new Error('MediaBox not found');
    return { width: Number(m[3]) - Number(m[1]), height: Number(m[4]) - Number(m[2]) };
  };

  await page.emulateMedia({ media: 'print' });
  const printStyles = await page.evaluate(() => {
    const top = document.body.firstElementChild as HTMLElement | null;
    const printGraph = document.getElementById('print-graph');
    const exportGraph = document.getElementById('export-graph');
    return {
      topBg: top ? getComputedStyle(top).backgroundColor : null,
      topMinHeight: top ? getComputedStyle(top).minHeight : null,
      printGraphDisplay: printGraph ? getComputedStyle(printGraph).display : null,
      exportGraphDisplay: exportGraph ? getComputedStyle(exportGraph).display : null,
    };
  });
  expect(printStyles.topBg).toBe('rgb(255, 255, 255)');
  expect(printStyles.topMinHeight).toBe('0px');
  expect(printStyles.printGraphDisplay).not.toBe('none');
  expect(printStyles.exportGraphDisplay).toBe('none');
  await page.emulateMedia({ media: null });

  const horizontalPdf = await page.pdf({ printBackground: true, preferCSSPageSize: true });
  expect(countPages(horizontalPdf)).toBe(1);
  const hBox = mediaBox(horizontalPdf);
  expect(hBox.width).toBeGreaterThan(hBox.height);

  await page.getByLabel('縦', { exact: true }).check();
  await expect
    .poll(async () => page.locator('#graph g[transform]').first().getAttribute('transform'))
    .toContain('416 48');
  const verticalPdf = await page.pdf({ printBackground: true, preferCSSPageSize: true });
  expect(countPages(verticalPdf)).toBe(1);
  const vBox = mediaBox(verticalPdf);
  expect(vBox.height).toBeGreaterThan(vBox.width);
});

test('再読み込み後に設定が戻る', async ({ page }) => {
  await openApp(page);
  await page.getByLabel('縦', { exact: true }).check();
  await page.getByLabel('50', { exact: true }).check();
  await page.getByLabel('目盛り', { exact: true }).uncheck();
  await page.getByLabel('自動スクロール', { exact: true }).uncheck();
  await page.getByLabel('終了を通知', { exact: true }).uncheck();
  await page.getByLabel('印刷位置').selectOption('left');

  await expect
    .poll(async () =>
      page.evaluate(() => {
        const raw = localStorage.getItem('time-grapher.settings');
        return raw ? JSON.parse(raw) : null;
      }),
    )
    .toMatchObject({
      orientation: 'vertical',
      scale: 0.5,
      showTicks: false,
      autoScroll: false,
      notifyFinish: false,
      printPosition: 'left',
    });

  await page.reload();
  await expect(page.getByLabel('縦', { exact: true })).toBeChecked();
  await expect(page.getByLabel('50', { exact: true })).toBeChecked();
  await expect(page.getByLabel('目盛り', { exact: true })).not.toBeChecked();
  await expect(page.getByLabel('自動スクロール', { exact: true })).not.toBeChecked();
  await expect(page.getByLabel('終了を通知', { exact: true })).not.toBeChecked();
  await expect(page.getByLabel('印刷位置')).toHaveValue('left');
});

test('初回読み込み後、オフラインでも起動し、外部へ通信しない', async ({ page }) => {
  const external: string[] = [];
  page.on('request', (request) => {
    const url = new URL(request.url());
    if (url.protocol === 'http:' || url.protocol === 'https:') {
      if (url.hostname !== 'localhost' && url.hostname !== '127.0.0.1') {
        external.push(request.url());
      }
    }
  });

  await openApp(page);
  await page.evaluate(async () => {
    await navigator.serviceWorker.ready;
  });
  if (!(await page.evaluate(() => Boolean(navigator.serviceWorker.controller)))) {
    await page.reload();
    await page.evaluate(async () => {
      await navigator.serviceWorker.ready;
    });
  }
  expect(await page.evaluate(() => Boolean(navigator.serviceWorker.controller))).toBe(true);

  await page.context().setOffline(true);
  await page.reload();
  await expect(page.getByRole('heading', { name: 'Time Grapher' })).toBeVisible();
  expect(external).toEqual([]);
  await page.context().setOffline(false);
});

test('実機データを再生して行数・条件・打点なしを確認できる', async ({ page }) => {
  await openApp(page);

  await page.locator('input[type="file"]').setInputFiles(capture('02-early-stop.bin'));
  await expect(page.locator('#finish-notice')).toBeVisible({ timeout: 20_000 });
  await expect(page.locator('#point-count')).toHaveText('336 / 3,000 打点');
  await expect
    .poll(async () => (await page.locator('#graph').textContent()) ?? '')
    .toContain('No.00/00_00:10:28_+27C3');

  await page.locator('input[type="file"]').setInputFiles(capture('01-no-beats.bin'));
  await expect(page.locator('#no-beats-message')).toBeVisible({ timeout: 20_000 });
  await expect(page.locator('#no-beats-message')).toHaveText(
    '時計の音を検出できませんでした。時計の位置と感度つまみを確認してください',
  );
  await expect(page.locator('#no-beats-message')).toHaveAttribute('aria-live', 'polite');
  await expect(page.locator('#point-count')).toHaveText('8 / 3,000 打点');

  await page.locator('input[type="file"]').setInputFiles(capture('03-watch-removed.bin'));
  await expect(page.locator('#point-count')).toHaveText('480 / 3,000 打点', {
    timeout: 20_000,
  });

  await page.locator('input[type="file"]').setInputFiles(capture('04-auto-stop.bin'));
  await expect(page.locator('#point-count')).toHaveText('2,992 / 3,000 打点', {
    timeout: 20_000,
  });
});

test('日本語の終了テキストをデコードして表示する', async ({ page }) => {
  await openApp(page);
  await replay(page, fixture('japanese.bin'));
  await expect
    .poll(async () => (await page.locator('#graph').textContent()) ?? '')
    .toContain('確認用');
});

test('保存欄は Enter で保存、Esc で閉じる', async ({ page }) => {
  await openApp(page);
  await replay(page, fixture('rate0.bin'));

  await openSaveDialog(page);
  await page.keyboard.press('Escape');
  await expect(page.locator('#save-filename')).toHaveCount(0);

  await openSaveDialog(page);
  const downloadPromise = page.waitForEvent('download');
  await page.keyboard.press('Enter');
  const download = await downloadPromise;
  expect(download.suggestedFilename()).toMatch(/^\d{8}_\d{6}\.png$/);
});

test('ショートカットの動作と、行がないときは何もしない', async ({ page }) => {
  const mod = process.platform === 'darwin' ? 'Meta' : 'Control';
  await openApp(page);
  await page.evaluate(() => {
    const w = window as unknown as { __printCalled?: number };
    w.__printCalled = 0;
    window.print = () => {
      w.__printCalled = (w.__printCalled ?? 0) + 1;
    };
  });

  await page.keyboard.press(`${mod}+s`);
  await expect(page.locator('#save-filename')).toHaveCount(0);
  await page.keyboard.press(`${mod}+p`);
  expect(
    await page.evaluate(() => (window as unknown as { __printCalled: number }).__printCalled),
  ).toBe(0);

  await replay(page, fixture('rate0.bin'));
  await page.keyboard.press(`${mod}+s`);
  await expect(page.locator('#save-filename')).toBeVisible();
  await page.keyboard.press('Escape');
  await expect(page.locator('#save-filename')).toHaveCount(0);
  await page.keyboard.press(`${mod}+p`);
  await expect
    .poll(() =>
      page.evaluate(() => (window as unknown as { __printCalled: number }).__printCalled),
    )
    .toBe(1);
});

test('測定線ハンドルはキーボードで1ドット・Shiftで10ドット動く', async ({ page }) => {
  await openApp(page);
  await replay(page, fixture('rate0.bin'));
  const overlay = page.locator('#graph-overlay');
  const box = await overlay.boundingBox();
  expect(box).not.toBeNull();
  await page.mouse.move(box!.x + 100, box!.y + 100);
  await page.mouse.down();
  await page.mouse.move(box!.x + 320, box!.y + 220, { steps: 5 });
  await page.mouse.up();
  const handle = page.locator('[data-rate-handle]').first();
  await expect(handle).toHaveCount(1);
  await handle.focus();
  const before = Number(await handle.getAttribute('cx'));
  await page.keyboard.press('ArrowRight');
  await expect
    .poll(async () => Number(await handle.getAttribute('cx')))
    .toBeCloseTo(before + 1, 1);
  const afterOne = Number(await handle.getAttribute('cx'));
  await page.keyboard.press('Shift+ArrowRight');
  await expect
    .poll(async () => Number(await handle.getAttribute('cx')))
    .toBeCloseTo(afterOne + 10, 1);
});

test('自動スクロールで最新の打点が見える位置までスクロールする', async ({ page }) => {
  await openApp(page);
  await replay(page, fixture('full375.bin'));
  const scrollLeft = await page.locator('#graph-scroll').evaluate((el) => el.scrollLeft);
  expect(scrollLeft).toBeGreaterThan(0);
});

test('縦表示でも自動スクロールで最新の打点が見える位置までスクロールする', async ({ page }) => {
  await openApp(page);
  await page.getByLabel('縦', { exact: true }).check();
  await replay(page, fixture('full375.bin'));
  const scrollTop = await page.locator('#graph-scroll').evaluate((el) => el.scrollTop);
  expect(scrollTop).toBeGreaterThan(0);
});

test('localStorage が使えなくても起動して操作できる', async ({ page }) => {
  await page.addInitScript(() => {
    Storage.prototype.getItem = function () {
      throw new Error('denied');
    };
    Storage.prototype.setItem = function () {
      throw new Error('denied');
    };
  });
  await openApp(page);
  await page.getByLabel('縦', { exact: true }).check();
  await expect(page.getByLabel('縦', { exact: true })).toBeChecked();
});

test('375行で終了部を受けると測定終了、終了部のない再生は再生終了になる', async ({ page }) => {
  await openApp(page);
  await replay(page, fixture('full375.bin'));
  await expect(page.locator('#phase-status')).toHaveText('測定が終わりました');
  await expect(page.locator('#point-count')).toHaveText('3,000 / 3,000 打点');

  await page.locator('input[type="file"]').setInputFiles(fixture('no_trailer.bin'));
  await expect(page.locator('#phase-status')).toHaveText('再生が終わりました', { timeout: 20_000 });
  await expect(page.locator('#point-count')).toHaveText('80 / 3,000 打点');
});

test('IME変換中のEnter/Escapeでは保存欄を閉じたり保存したりしない', async ({ page }) => {
  await openApp(page);
  await replay(page, fixture('rate0.bin'));
  await openSaveDialog(page);
  const input = page.locator('#save-filename');
  await input.fill('にほん');
  let downloaded = false;
  page.on('download', () => {
    downloaded = true;
  });

  await input.evaluate((el) => {
    el.dispatchEvent(
      new KeyboardEvent('keydown', {
        key: 'Enter',
        isComposing: true,
        bubbles: true,
        cancelable: true,
      }),
    );
  });
  await page.waitForTimeout(200);
  await expect(page.locator('#save-filename')).toBeVisible();
  expect(downloaded).toBe(false);

  await input.evaluate((el) => {
    el.dispatchEvent(
      new KeyboardEvent('keydown', {
        key: 'Escape',
        isComposing: true,
        bubbles: true,
        cancelable: true,
      }),
    );
  });
  await page.waitForTimeout(200);
  await expect(page.locator('#save-filename')).toBeVisible();
});


async function measureOverlaps(page: Page, selector: string, clone: boolean) {
  return await page.evaluate(
    ({ selector, clone }) => {
      const source = document.querySelector(selector) as SVGSVGElement | null;
      if (!source) return { missing: true };
      let svg = source;
      let temp: SVGSVGElement | null = null;
      if (clone) {
        const copy = source.cloneNode(true) as SVGSVGElement;
        copy.removeAttribute('id');
        copy.style.position = 'fixed';
        copy.style.left = '-100000px';
        copy.style.top = '0';
        copy.style.display = 'block';
        document.body.appendChild(copy);
        svg = copy;
        temp = copy;
      }
      const textRects = Array.from(svg.querySelectorAll('text'))
        .filter((t) => (t.textContent ?? '').trim() !== '')
        .map((t) => ({ label: (t.textContent ?? '').trim(), rect: t.getBoundingClientRect() }));
      const polygonRects = Array.from(
        svg.querySelectorAll('polygon, line[data-end-tick="true"]'),
      ).map((p) => p.getBoundingClientRect());
      const intersects = (a: DOMRect, b: DOMRect) =>
        a.width > 0 &&
        b.width > 0 &&
        a.left < b.right - 0.01 &&
        b.left < a.right - 0.01 &&
        a.top < b.bottom - 0.01 &&
        b.top < a.bottom - 0.01;
      const overlaps: string[] = [];
      for (const t of textRects) {
        for (const p of polygonRects) {
          if (intersects(t.rect, p)) overlaps.push(`text/mark: ${t.label}`);
        }
      }
      for (let i = 0; i < textRects.length; i++) {
        for (let j = i + 1; j < textRects.length; j++) {
          if (intersects(textRects[i].rect, textRects[j].rect)) {
            overlaps.push(`text/text: ${textRects[i].label} / ${textRects[j].label}`);
          }
        }
      }
      const svgRect = svg.getBoundingClientRect();
      const clipped = textRects
        .filter(
          (t) =>
            t.rect.left < svgRect.left - 0.5 ||
            t.rect.right > svgRect.right + 0.5 ||
            t.rect.top < svgRect.top - 0.5 ||
            t.rect.bottom > svgRect.bottom + 0.5,
        )
        .map((t) => t.label);
      if (temp) temp.remove();
      return {
        missing: false,
        textCount: textRects.length,
        polygonCount: polygonRects.length,
        overlaps,
        clipped,
      };
    },
    { selector, clone },
  );
}

async function conditionMargins(
  page: Page,
  selector: string,
  clone: boolean,
  margin: number,
) {
  return await page.evaluate(
    ({ selector, clone, margin }) => {
      const source = document.querySelector(selector) as SVGSVGElement | null;
      if (!source) return { missing: true };
      let svg = source;
      let temp: SVGSVGElement | null = null;
      if (clone) {
        const copy = source.cloneNode(true) as SVGSVGElement;
        copy.removeAttribute('id');
        copy.style.position = 'fixed';
        copy.style.left = '-100000px';
        copy.style.top = '0';
        copy.style.display = 'block';
        document.body.appendChild(copy);
        svg = copy;
        temp = copy;
      }
      const condition = Array.from(svg.querySelectorAll('text')).find((t) =>
        (t.textContent ?? '').includes('F=8.0'),
      );
      if (!condition) {
        if (temp) temp.remove();
        return { missing: true };
      }
      const svgRect = svg.getBoundingClientRect();
      const conditionRect = condition.getBoundingClientRect();
      const viewWidth = svg.viewBox.baseVal.width;
      const scale = svgRect.width / viewWidth;
      const result = {
        missing: false,
        left: conditionRect.left - svgRect.left,
        right: svgRect.right - conditionRect.right,
        margin: margin * scale,
        textWidth: condition.getComputedTextLength(),
        available: viewWidth - 2 * margin,
        fontSize: Number(condition.getAttribute('font-size')),
      };
      if (temp) temp.remove();
      return result;
    },
    { selector, clone, margin },
  );
}

test('画面・PNG・印刷の縦横で、文字と印が重ならず、はみ出しもない', async ({ page }) => {
  await openApp(page);
  await replay(page, fixture('rate_plus20.bin'));
  await expect
    .poll(async () => (await page.locator('#graph').textContent()) ?? '')
    .toContain('F=6.0');

  const overlay = page.locator('#graph-overlay');
  const box = await overlay.boundingBox();
  expect(box).not.toBeNull();
  await page.mouse.move(box!.x + 100, box!.y + 100);
  await page.mouse.down();
  await page.mouse.move(box!.x + 320, box!.y + 220, { steps: 5 });
  await page.mouse.up();
  await expect(page.locator('aside li').filter({ hasText: '秒/日' })).toHaveCount(1);

  for (const orientation of ['horizontal', 'vertical'] as const) {
    if (orientation === 'vertical') {
      await page.getByLabel('縦', { exact: true }).check();
      await expect
        .poll(async () => page.locator('#graph g[transform]').first().getAttribute('transform'))
        .toContain('416 48');
    }

    const screen = await measureOverlaps(page, '#graph', false);
    expect(screen.missing, `${orientation} screen`).toBeFalsy();
    expect(screen.overlaps, `${orientation} screen overlaps`).toEqual([]);
    expect(screen.clipped, `${orientation} screen clipped`).toEqual([]);

    const exported = await measureOverlaps(page, '#export-graph', true);
    expect(exported.missing, `${orientation} export`).toBeFalsy();
    expect(exported.overlaps, `${orientation} export overlaps`).toEqual([]);
    expect(exported.clipped, `${orientation} export clipped`).toEqual([]);

    await page.emulateMedia({ media: 'print' });
    await expect(page.locator('#print-graph')).toBeVisible();
    const printed = await measureOverlaps(page, '#print-graph', false);
    expect(printed.missing, `${orientation} print`).toBeFalsy();
    expect(printed.overlaps, `${orientation} print overlaps`).toEqual([]);
    expect(printed.clipped, `${orientation} print clipped`).toEqual([]);
    await page.emulateMedia({ media: 'screen' });
  }
});

test('印刷用SVGの文字サイズが基準以上で、側面の三角が画面より大きい', async ({ page }) => {
  await openApp(page);
  await replay(page, fixture('rate_plus20.bin'));
  await expect
    .poll(async () => (await page.locator('#graph').textContent()) ?? '')
    .toContain('F=6.0');

  const overlay = page.locator('#graph-overlay');
  const box = await overlay.boundingBox();
  await page.mouse.move(box!.x + 100, box!.y + 100);
  await page.mouse.down();
  await page.mouse.move(box!.x + 320, box!.y + 220, { steps: 5 });
  await page.mouse.up();
  await expect(page.locator('aside li').filter({ hasText: '秒/日' })).toHaveCount(1);

  const screenTriangle = await page
    .locator('#graph polygon')
    .first()
    .evaluate((el) => el.getBoundingClientRect().height);

  for (const orientation of ['horizontal', 'vertical'] as const) {
    if (orientation === 'vertical') {
      await page.getByLabel('縦', { exact: true }).check();
      await expect
        .poll(async () => page.locator('#graph g[transform]').first().getAttribute('transform'))
        .toContain('416 48');
    }
    await page.emulateMedia({ media: 'print' });
    await expect(page.locator('#print-graph')).toBeVisible();
    const sizes = await page.evaluate(() => {
      const svg = document.getElementById('print-graph') as unknown as SVGSVGElement;
      if (!svg) return null;
      const rect = svg.getBoundingClientRect();
      const vb = svg.viewBox.baseVal;
      const pxPerUnit = rect.width / vb.width;
      const toPt = (el: Element) => {
        const raw = el.getAttribute('font-size');
        const value = raw !== null ? parseFloat(raw) : parseFloat(getComputedStyle(el).fontSize);
        return value * pxPerUnit * (72 / 96);
      };
      const byKind = (kind: string) =>
        Array.from(svg.querySelectorAll(`[data-print-kind="${kind}"]`)).map(toPt);
      const triangleHeights = Array.from(svg.querySelectorAll('polygon')).map(
        (p) => p.getBoundingClientRect().height * (25.4 / 96),
      );
      return {
        title: byKind('title'),
        condition: byKind('condition'),
        side: byKind('side'),
        end: byKind('end'),
        rate: byKind('rate'),
        triangleHeightMm: Math.max(0, ...triangleHeights),
      };
    });
    expect(sizes, orientation).not.toBeNull();
    expect(sizes!.title.length, orientation).toBeGreaterThan(0);
    expect(sizes!.condition.length, orientation).toBeGreaterThan(0);
    expect(sizes!.side.length, orientation).toBeGreaterThan(0);
    expect(sizes!.end.length, orientation).toBeGreaterThan(0);
    expect(sizes!.rate.length, orientation).toBeGreaterThan(0);
    expect(Math.min(...sizes!.title), `${orientation} title`).toBeGreaterThanOrEqual(9);
    expect(Math.min(...sizes!.condition), `${orientation} condition`).toBeGreaterThanOrEqual(8);
    expect(Math.min(...sizes!.side), `${orientation} side`).toBeGreaterThanOrEqual(6);
    expect(Math.min(...sizes!.end), `${orientation} end`).toBeGreaterThanOrEqual(5);
    expect(Math.min(...sizes!.rate), `${orientation} rate`).toBeGreaterThanOrEqual(6);
    expect(sizes!.triangleHeightMm, `${orientation} triangle`).toBeGreaterThan(
      screenTriangle * (25.4 / 96),
    );
    await page.emulateMedia({ media: 'screen' });
  }
});

test('縦表示は＋が右・−が左で、終端目盛りは左から7…0…7の順', async ({ page }) => {
  await openApp(page);
  await replay(page, fixture('rate_plus20.bin'));
  await expect
    .poll(async () => (await page.locator('#graph').textContent()) ?? '')
    .toContain('F=6.0');
  await page.getByLabel('縦', { exact: true }).check();
  await expect
    .poll(async () => page.locator('#graph g[transform]').first().getAttribute('transform'))
    .toContain('416 48');

  const positions = await page.evaluate(() => {
    const svg = document.getElementById('graph') as unknown as SVGSVGElement;
    const rect = svg.getBoundingClientRect();
    const centerX = rect.left + rect.width / 2;
    const texts = Array.from(svg.querySelectorAll('text'));
    const centerOf = (label: string) => {
      const el = texts.find((t) => t.textContent === label);
      if (!el) return null;
      const r = el.getBoundingClientRect();
      return r.left + r.width / 2;
    };
    const endLabels = Array.from(svg.querySelectorAll('[data-end-label="true"]'))
      .map((t) => {
        const r = t.getBoundingClientRect();
        return { text: (t.textContent ?? '').trim(), x: r.left + r.width / 2 };
      })
      .sort((a, b) => a.x - b.x);
    return {
      centerX,
      plus20: centerOf('+20'),
      minus20: centerOf('-20'),
      axisPlus: centerOf('＋'),
      axisMinus: centerOf('－'),
      endTexts: endLabels.map((l) => l.text),
    };
  });
  expect(positions.plus20).not.toBeNull();
  expect(positions.minus20).not.toBeNull();
  expect(positions.plus20!).toBeGreaterThan(positions.centerX);
  expect(positions.minus20!).toBeLessThan(positions.centerX);
  expect(positions.axisPlus!).toBeGreaterThan(positions.centerX);
  expect(positions.axisMinus!).toBeLessThan(positions.centerX);
  expect(positions.endTexts).toEqual(['7', '6', '5', '4', '3', '2', '1', '0', '1', '2', '3', '4', '5', '6', '7']);
});

test('終端の目盛りは15本の棒線で、位置・色・太さ・非重複が正しい', async ({ page }) => {
  await openApp(page);
  await replay(page, fixture('rate_plus20.bin'));
  await expect
    .poll(async () => (await page.locator('#graph').textContent()) ?? '')
    .toContain('F=6.0');

  const expectedTicks = () => {
    const list: Array<{ column: number; color: string }> = [{ column: 192, color: '#000000' }];
    for (let v = 1; v <= 7; v++) {
      list.push({ column: 192 - 25 * v, color: '#c00000' });
      list.push({ column: 192 + 25 * v, color: '#0000b3' });
    }
    return list;
  };

  const transformFor = (orientation: 'horizontal' | 'vertical', scale: number) =>
    orientation === 'horizontal'
      ? `matrix(0 ${scale} 1 0 56 80)`
      : `matrix(${-scale} 0 0 1 ${32 + 384 * scale} 48)`;

  for (const orientation of ['horizontal', 'vertical'] as const) {
    for (const scale of [1, 0.5]) {
      await page
        .getByLabel(orientation === 'horizontal' ? '横' : '縦', { exact: true })
        .check();
      await page.getByLabel(scale === 1 ? '100' : '50', { exact: true }).check();
      await expect
        .poll(async () => page.locator('#graph g[transform]').first().getAttribute('transform'))
        .toBe(transformFor(orientation, scale));

      const result = await page.evaluate(
        ({ orientation, scale }) => {
          const svg = document.getElementById('graph') as unknown as SVGSVGElement;
          const lines = Array.from(svg.querySelectorAll('line[data-end-tick="true"]'));
          const parsedLines = lines.map((l) => ({
            x1: Number(l.getAttribute('x1')),
            y1: Number(l.getAttribute('y1')),
            x2: Number(l.getAttribute('x2')),
            y2: Number(l.getAttribute('y2')),
            stroke: l.getAttribute('stroke'),
            strokeWidth: Number(l.getAttribute('stroke-width')),
          }));
          const textRects = Array.from(svg.querySelectorAll('text'))
            .filter((t) => (t.textContent ?? '').trim() !== '')
            .map((t) => ({ label: (t.textContent ?? '').trim(), rect: t.getBoundingClientRect() }));
          const lineRects = lines.map((l) => l.getBoundingClientRect());
          const intersects = (a: DOMRect, b: DOMRect) =>
            a.width > 0 &&
            b.width > 0 &&
            a.left < b.right - 0.01 &&
            b.left < a.right - 0.01 &&
            a.top < b.bottom - 0.01 &&
            b.top < a.bottom - 0.01;
          const lineLineOverlaps: string[] = [];
          for (let i = 0; i < lineRects.length; i++) {
            for (let j = i + 1; j < lineRects.length; j++) {
              if (intersects(lineRects[i], lineRects[j])) {
                lineLineOverlaps.push(`${i}/${j}`);
              }
            }
          }
          const lineTextOverlaps: string[] = [];
          for (let i = 0; i < lineRects.length; i++) {
            for (const t of textRects) {
              if (intersects(lineRects[i], t.rect)) {
                lineTextOverlaps.push(`${i}:${t.label}`);
              }
            }
          }
          return {
            lineCount: lines.length,
            polygonCount: svg.querySelectorAll('polygon').length,
            lines: parsedLines,
            lineLineOverlaps,
            lineTextOverlaps,
            orientation,
            scale,
          };
        },
        { orientation, scale },
      );

      expect(result.lineCount, `${orientation} ${scale}`).toBe(15);
      expect(result.polygonCount, `${orientation} ${scale} side triangles`).toBe(42);
      expect(result.lineLineOverlaps, `${orientation} ${scale}`).toEqual([]);
      expect(result.lineTextOverlaps, `${orientation} ${scale}`).toEqual([]);

      for (const expected of expectedTicks()) {
        let found = false;
        for (const line of result.lines) {
          if (orientation === 'vertical') {
            const x = 32 + (384 - expected.column) * scale;
            const minX = Math.min(line.x1, line.x2);
            const maxX = Math.max(line.x1, line.x2);
            const minY = Math.min(line.y1, line.y2);
            const maxY = Math.max(line.y1, line.y2);
            if (
              Math.abs(minX - x) < 0.01 &&
              Math.abs(maxX - x) < 0.01 &&
              Math.abs(minY - 3048) < 0.01 &&
              Math.abs(maxY - 3054) < 0.01 &&
              line.stroke === expected.color &&
              Math.abs(line.strokeWidth - 1.5) < 0.01
            ) {
              found = true;
              break;
            }
          } else {
            const y = 80 + expected.column * scale;
            const minX = Math.min(line.x1, line.x2);
            const maxX = Math.max(line.x1, line.x2);
            const minY = Math.min(line.y1, line.y2);
            const maxY = Math.max(line.y1, line.y2);
            if (
              Math.abs(minX - 3056) < 0.01 &&
              Math.abs(maxX - 3062) < 0.01 &&
              Math.abs(minY - y) < 0.01 &&
              Math.abs(maxY - y) < 0.01 &&
              line.stroke === expected.color &&
              Math.abs(line.strokeWidth - 1.5) < 0.01
            ) {
              found = true;
              break;
            }
          }
        }
        expect(found, `${orientation} ${scale} column ${expected.column}`).toBe(true);
      }
    }
  }

  // 印刷用SVGも同じ仕様（長さ1.8mm、太さ0.3mm、15本）
  for (const orientation of ['horizontal', 'vertical'] as const) {
    await page.emulateMedia({ media: 'screen' });
    await page
      .getByLabel(orientation === 'horizontal' ? '横' : '縦', { exact: true })
      .check();
    await page.getByLabel('100', { exact: true }).check();
    await expect
      .poll(async () => page.locator('#graph g[transform]').first().getAttribute('transform'))
      .toBe(
        orientation === 'horizontal' ? 'matrix(0 1 1 0 56 80)' : 'matrix(-1 0 0 1 416 48)',
      );
    await page.emulateMedia({ media: 'print' });
    await expect(page.locator('#print-graph')).toBeVisible();
    const printResult = await page.evaluate((o) => {
      const svg = document.getElementById('print-graph') as unknown as SVGSVGElement;
      const lines = Array.from(svg.querySelectorAll('line[data-end-tick="true"]'));
      const parsed = lines.map((l) => ({
        x1: Number(l.getAttribute('x1')),
        y1: Number(l.getAttribute('y1')),
        x2: Number(l.getAttribute('x2')),
        y2: Number(l.getAttribute('y2')),
        stroke: l.getAttribute('stroke'),
        strokeWidth: Number(l.getAttribute('stroke-width')),
      }));
      return {
        lineCount: lines.length,
        polygonCount: svg.querySelectorAll('polygon').length,
        lines: parsed,
        orientation: o,
      };
    }, orientation);
    expect(printResult.lineCount, `${orientation} print`).toBe(15);
    expect(printResult.polygonCount, `${orientation} print side triangles`).toBe(42);
    for (const line of printResult.lines) {
      expect(Math.abs(line.strokeWidth - 0.3), `${orientation} print width`).toBeLessThan(0.01);
      const length =
        orientation === 'vertical' ? Math.abs(line.y2 - line.y1) : Math.abs(line.x2 - line.x1);
      expect(Math.abs(length - 1.8), `${orientation} print length`).toBeLessThan(0.01);
      expect(['#c00000', '#0000b3', '#000000']).toContain(line.stroke!);
    }
    // 列位置の間隔は 25 * unit。0の位置を基準に左右対称かつ等間隔であること。
    if (orientation === 'vertical') {
      const xs = printResult.lines.map((l) => l.x1).sort((a, b) => a - b);
      const unitApprox = (xs[xs.length - 1] - xs[0]) / 350;
      for (let col = 17; col <= 367; col += 25) {
        const expected = xs[0] + (367 - col) * unitApprox;
        expect(xs.some((x) => Math.abs(x - expected) < 0.02), `print vertical col ${col}`).toBe(
          true,
        );
      }
    } else {
      const ys = printResult.lines.map((l) => l.y1).sort((a, b) => a - b);
      const unitApprox = (ys[ys.length - 1] - ys[0]) / 350;
      for (let col = 17; col <= 367; col += 25) {
        const expected = ys[0] + (col - 17) * unitApprox;
        expect(ys.some((y) => Math.abs(y - expected) < 0.02), `print horizontal col ${col}`).toBe(
          true,
        );
      }
    }
    await page.emulateMedia({ media: 'screen' });
  }
});


test('終端の数字は符号なしで、側面の終端に＋−記号が1つずつあり、目盛りオフで数字と記号だけ消える', async ({ page }) => {
  await openApp(page);
  await replay(page, fixture('rate_plus20.bin'));
  await expect
    .poll(async () => (await page.locator('#graph').textContent()) ?? '')
    .toContain('F=6.0');

  const transformFor = (orientation: 'horizontal' | 'vertical', scale: number) =>
    orientation === 'horizontal'
      ? `matrix(0 ${scale} 1 0 56 80)`
      : `matrix(${-scale} 0 0 1 ${32 + 384 * scale} 48)`;

  const digitSequence = ['7', '6', '5', '4', '3', '2', '1', '0', '1', '2', '3', '4', '5', '6', '7'];
  const red = '#c00000';
  const blue = '#0000b3';
  const black = '#000000';
  const fillsFor = (orientation: 'horizontal' | 'vertical') =>
    orientation === 'horizontal'
      ? [...Array(7).fill(red), black, ...Array(7).fill(blue)]
      : [...Array(7).fill(blue), black, ...Array(7).fill(red)];

  for (const orientation of ['horizontal', 'vertical'] as const) {
    for (const scale of [1, 0.7, 0.5]) {
      await page
        .getByLabel(orientation === 'horizontal' ? '横' : '縦', { exact: true })
        .check();
      await page.getByLabel(scale === 1 ? '100' : scale === 0.7 ? '70' : '50', { exact: true }).check();
      await expect
        .poll(async () => page.locator('#graph g[transform]').first().getAttribute('transform'))
        .toBe(transformFor(orientation, scale));

      const info = await page.evaluate(
        ({ orientation }) => {
          const svg = document.getElementById('graph') as unknown as SVGSVGElement;
          const labels = Array.from(svg.querySelectorAll('[data-end-label="true"]'));
          const symbols = Array.from(svg.querySelectorAll('[data-end-symbol]'));
          const sortedLabels = labels
            .map((el) => {
              const r = el.getBoundingClientRect();
              return {
                text: (el.textContent ?? '').trim(),
                fill: el.getAttribute('fill'),
                cx: r.left + r.width / 2,
                cy: r.top + r.height / 2,
                rectLeft: r.left,
                rectRight: r.right,
                rectTop: r.top,
                rectBottom: r.bottom,
              };
            })
            .sort((a, b) => (orientation === 'horizontal' ? a.cy - b.cy : a.cx - b.cx));
          const parsedSymbols = symbols.map((el) => {
            const r = el.getBoundingClientRect();
            return {
              kind: el.getAttribute('data-end-symbol'),
              text: (el.textContent ?? '').trim(),
              fill: el.getAttribute('fill'),
              cx: r.left + r.width / 2,
              cy: r.top + r.height / 2,
              fontSize: Number(el.getAttribute('font-size')),
            };
          });
          let minBarLabelGap: number | null = null;
          if (orientation === 'horizontal') {
            const bars = Array.from(svg.querySelectorAll('line[data-end-tick="true"]'));
            const gaps = bars
              .map((bar) => {
                const br = bar.getBoundingClientRect();
                const barCy = (br.top + br.bottom) / 2;
                let best: number | null = null;
                for (const l of sortedLabels) {
                  if (Math.abs(l.cy - barCy) < 1.5) {
                    const gap = l.rectLeft - br.right;
                    if (best === null || gap < best) best = gap;
                  }
                }
                return best;
              })
              .filter((v): v is number => v !== null);
            minBarLabelGap = gaps.length > 0 ? Math.min(...gaps) : null;
          }
          const svgRect = svg.getBoundingClientRect();
          const clipped = [...labels, ...symbols]
            .filter((el) => {
              const r = el.getBoundingClientRect();
              return (
                r.left < svgRect.left - 0.5 ||
                r.right > svgRect.right + 0.5 ||
                r.top < svgRect.top - 0.5 ||
                r.bottom > svgRect.bottom + 0.5
              );
            })
            .map((el) => (el.textContent ?? '').trim());
          return {
            labelCount: labels.length,
            labelTexts: sortedLabels.map((l) => l.text),
            labelFills: sortedLabels.map((l) => l.fill),
            labels: sortedLabels,
            symbols: parsedSymbols,
            endFontSize: labels.length > 0 ? Number(labels[0].getAttribute('font-size')) : 0,
            minBarLabelGap,
            clipped,
          };
        },
        { orientation },
      );

      expect(info.labelCount, `${orientation} ${scale}`).toBe(15);
      expect(info.labelTexts, `${orientation} ${scale}`).toEqual(digitSequence);
      expect(info.labelFills, `${orientation} ${scale}`).toEqual(fillsFor(orientation));
      expect(info.clipped, `${orientation} ${scale}`).toEqual([]);
      expect(info.symbols, `${orientation} ${scale}`).toHaveLength(2);
      const plus = info.symbols.find((s) => s.kind === 'plus')!;
      const minus = info.symbols.find((s) => s.kind === 'minus')!;
      expect(plus, `${orientation} ${scale} plus`).toBeTruthy();
      expect(minus, `${orientation} ${scale} minus`).toBeTruthy();
      expect(plus.text).toBe('＋');
      expect(minus.text).toBe('－');
      expect(plus.fill).toBe(red);
      expect(minus.fill).toBe(blue);
      expect(plus.fontSize).toBeGreaterThan(info.endFontSize);
      expect(minus.fontSize).toBeGreaterThan(info.endFontSize);

      const first = info.labels[0];
      const last = info.labels[info.labels.length - 1];
      if (orientation === 'horizontal') {
        expect(plus.cy, `${orientation} ${scale} plus outside top 7`).toBeLessThan(first.rectTop);
        expect(minus.cy, `${orientation} ${scale} minus outside bottom 7`).toBeGreaterThan(
          last.rectBottom,
        );
        expect(Math.abs(plus.cx - first.cx), `${orientation} ${scale} plus column`).toBeLessThanOrEqual(2);
        expect(Math.abs(minus.cx - last.cx), `${orientation} ${scale} minus column`).toBeLessThanOrEqual(2);
        expect(info.minBarLabelGap, `${orientation} ${scale} bar-label gap`).not.toBeNull();
        expect(info.minBarLabelGap!).toBeGreaterThanOrEqual(3);
      } else {
        expect(plus.cx, `${orientation} ${scale} plus outside right 7`).toBeGreaterThan(last.rectRight);
        expect(minus.cx, `${orientation} ${scale} minus outside left 7`).toBeLessThan(first.rectLeft);
        expect(Math.abs(plus.cy - last.cy), `${orientation} ${scale} plus row`).toBeLessThanOrEqual(2);
        expect(Math.abs(minus.cy - first.cy), `${orientation} ${scale} minus row`).toBeLessThanOrEqual(2);
      }

      const overlaps = await measureOverlaps(page, '#graph', false);
      expect(overlaps.missing, `${orientation} ${scale}`).toBeFalsy();
      expect(overlaps.overlaps, `${orientation} ${scale}`).toEqual([]);
      expect(overlaps.clipped, `${orientation} ${scale}`).toEqual([]);
    }
  }

  // 印刷用SVG
  for (const orientation of ['horizontal', 'vertical'] as const) {
    await page.emulateMedia({ media: 'screen' });
    await page
      .getByLabel(orientation === 'horizontal' ? '横' : '縦', { exact: true })
      .check();
    await page.getByLabel('100', { exact: true }).check();
    await expect
      .poll(async () => page.locator('#graph g[transform]').first().getAttribute('transform'))
      .toBe(transformFor(orientation, 1));
    await page.emulateMedia({ media: 'print' });
    await expect(page.locator('#print-graph')).toBeVisible();

    const printInfo = await page.evaluate((o) => {
      const svg = document.getElementById('print-graph') as unknown as SVGSVGElement;
      const labels = Array.from(svg.querySelectorAll('[data-end-label="true"]'));
      const symbols = Array.from(svg.querySelectorAll('[data-end-symbol]'));
      const sortedLabels = labels
        .map((el) => {
          const r = el.getBoundingClientRect();
          return {
            text: (el.textContent ?? '').trim(),
            fill: el.getAttribute('fill'),
            cx: r.left + r.width / 2,
            cy: r.top + r.height / 2,
            rectLeft: r.left,
            rectRight: r.right,
            rectTop: r.top,
            rectBottom: r.bottom,
            fontSize: Number(el.getAttribute('font-size')),
          };
        })
        .sort((a, b) => (o === 'horizontal' ? a.cy - b.cy : a.cx - b.cx));
      const parsedSymbols = symbols.map((el) => {
        const r = el.getBoundingClientRect();
        return {
          kind: el.getAttribute('data-end-symbol'),
          text: (el.textContent ?? '').trim(),
          fill: el.getAttribute('fill'),
          cx: r.left + r.width / 2,
          cy: r.top + r.height / 2,
          fontSize: Number(el.getAttribute('font-size')),
        };
      });
      const svgRect = svg.getBoundingClientRect();
      const clipped = [...labels, ...symbols]
        .filter((el) => {
          const r = el.getBoundingClientRect();
          return (
            r.left < svgRect.left - 0.5 ||
            r.right > svgRect.right + 0.5 ||
            r.top < svgRect.top - 0.5 ||
            r.bottom > svgRect.bottom + 0.5
          );
        })
        .map((el) => (el.textContent ?? '').trim());
      return {
        labelCount: labels.length,
        labelTexts: sortedLabels.map((l) => l.text),
        labelFills: sortedLabels.map((l) => l.fill),
        labels: sortedLabels,
        symbols: parsedSymbols,
        clipped,
      };
    }, orientation);

    expect(printInfo.labelCount, `${orientation} print`).toBe(15);
    expect(printInfo.labelTexts, `${orientation} print`).toEqual(digitSequence);
    expect(printInfo.labelFills, `${orientation} print`).toEqual(fillsFor(orientation));
    expect(printInfo.clipped, `${orientation} print`).toEqual([]);
    expect(printInfo.symbols, `${orientation} print`).toHaveLength(2);
    const plus = printInfo.symbols.find((s) => s.kind === 'plus')!;
    const minus = printInfo.symbols.find((s) => s.kind === 'minus')!;
    expect(plus.text).toBe('＋');
    expect(minus.text).toBe('－');
    expect(plus.fill).toBe(red);
    expect(minus.fill).toBe(blue);
    expect(plus.fontSize).toBeGreaterThan(printInfo.labels[0].fontSize);
    expect(minus.fontSize).toBeGreaterThan(printInfo.labels[0].fontSize);
    const first = printInfo.labels[0];
    const last = printInfo.labels[printInfo.labels.length - 1];
    if (orientation === 'horizontal') {
      expect(plus.cy).toBeLessThan(first.rectTop);
      expect(minus.cy).toBeGreaterThan(last.rectBottom);
      expect(Math.abs(plus.cx - first.cx)).toBeLessThanOrEqual(3);
      expect(Math.abs(minus.cx - last.cx)).toBeLessThanOrEqual(3);
    } else {
      expect(plus.cx).toBeGreaterThan(last.rectRight);
      expect(minus.cx).toBeLessThan(first.rectLeft);
      expect(Math.abs(plus.cy - last.cy)).toBeLessThanOrEqual(2);
      expect(Math.abs(minus.cy - first.cy)).toBeLessThanOrEqual(2);
    }
    const printOverlaps = await measureOverlaps(page, '#print-graph', false);
    expect(printOverlaps.overlaps, `${orientation} print`).toEqual([]);
    expect(printOverlaps.clipped, `${orientation} print`).toEqual([]);
    await page.emulateMedia({ media: 'screen' });
  }

  // 「目盛り」オフ: 数字と記号は消え、棒線と側面の三角は残る
  for (const orientation of ['horizontal', 'vertical'] as const) {
    await page
      .getByLabel(orientation === 'horizontal' ? '横' : '縦', { exact: true })
      .check();
    await page.getByLabel('目盛り', { exact: true }).uncheck();
    await expect(page.getByLabel('目盛り', { exact: true })).not.toBeChecked();
    await expect
      .poll(async () => page.locator('#graph [data-end-label="true"]').count())
      .toBe(0);
    await page.emulateMedia({ media: 'screen' });
    const screenHidden = await page.evaluate(() => {
      const svg = document.getElementById('graph') as unknown as SVGSVGElement;
      return {
        labels: svg.querySelectorAll('[data-end-label="true"]').length,
        symbols: svg.querySelectorAll('[data-end-symbol]').length,
        bars: svg.querySelectorAll('line[data-end-tick="true"]').length,
        polygons: svg.querySelectorAll('polygon').length,
      };
    });
    expect(screenHidden).toEqual({ labels: 0, symbols: 0, bars: 15, polygons: 42 });
    await page.emulateMedia({ media: 'print' });
    await expect
      .poll(async () => page.locator('#print-graph [data-end-label="true"]').count())
      .toBe(0);
    const printHidden = await page.evaluate(() => {
      const svg = document.getElementById('print-graph') as unknown as SVGSVGElement;
      return {
        labels: svg.querySelectorAll('[data-end-label="true"]').length,
        symbols: svg.querySelectorAll('[data-end-symbol]').length,
        bars: svg.querySelectorAll('line[data-end-tick="true"]').length,
        polygons: svg.querySelectorAll('polygon').length,
      };
    });
    expect(printHidden).toEqual({ labels: 0, symbols: 0, bars: 15, polygons: 42 });
    await page.emulateMedia({ media: 'screen' });
    await page.getByLabel('目盛り', { exact: true }).check();
  }
});


test('孤立した点は縦横・倍率50/70/100%・dpr1/2ですべて描かれる', async ({ page }) => {
  await openApp(page);
  await replay(page, fixture('isolated_columns.bin'));
  await expect(page.locator('#point-count')).toHaveText('2,688 / 3,000 打点');

  const transformFor = (orientation: 'horizontal' | 'vertical', scale: number) =>
    orientation === 'horizontal'
      ? `matrix(0 ${scale} 1 0 56 80)`
      : `matrix(${-scale} 0 0 1 ${32 + 384 * scale} 48)`;

  for (const orientation of ['horizontal', 'vertical'] as const) {
    await page
      .getByLabel(orientation === 'horizontal' ? '横' : '縦', { exact: true })
      .check();
    for (const scaleLabel of ['100', '70', '50'] as const) {
      const scale = Number(scaleLabel) / 100;
      await page.getByLabel(scaleLabel, { exact: true }).check();
      await expect
        .poll(async () => page.locator('#graph g[transform]').first().getAttribute('transform'))
        .toBe(transformFor(orientation, scale));
      for (const dpr of [1, 2]) {
        const result = await page.evaluate(
          async ({ orientation, scale, dpr }) => {
            const svg = document.getElementById('graph') as unknown as SVGSVGElement;
            const xml = new XMLSerializer().serializeToString(svg);
            const url = URL.createObjectURL(
              new Blob([xml], { type: 'image/svg+xml;charset=utf-8' }),
            );
            const img = new Image();
            await new Promise<void>((resolve, reject) => {
              img.onload = () => resolve();
              img.onerror = () => reject(new Error('svg image load failed'));
              img.src = url;
            });
            URL.revokeObjectURL(url);
            const cssW = Number(svg.getAttribute('width'));
            const cssH = Number(svg.getAttribute('height'));
            const w = Math.round(cssW * dpr);
            const h = Math.round(cssH * dpr);
            const canvas = document.createElement('canvas');
            canvas.width = w;
            canvas.height = h;
            const ctx = canvas.getContext('2d', { willReadFrequently: true });
            if (!ctx) return { error: 'ctx missing', missing: [] as number[] };
            ctx.fillStyle = '#ffffff';
            ctx.fillRect(0, 0, w, h);
            ctx.drawImage(img, 0, 0, w, h);
            const data = ctx.getImageData(0, 0, w, h).data;
            const missing: number[] = [];
            const r = Math.ceil(1.5 * dpr);
            for (let col = 0; col < 384; col++) {
              const beat = col * 7;
              const px =
                orientation === 'horizontal'
                  ? (56 + beat) * dpr
                  : (32 + (384 - col) * scale) * dpr;
              const py =
                orientation === 'horizontal'
                  ? (80 + col * scale) * dpr
                  : (48 + beat) * dpr;
              let found = false;
              for (let dy = -r; dy <= r && !found; dy++) {
                for (let dx = -r; dx <= r; dx++) {
                  const x = Math.round(px + dx);
                  const y = Math.round(py + dy);
                  if (x < 0 || y < 0 || x >= w || y >= h) continue;
                  const i = (y * w + x) * 4;
                  const lum = 0.299 * data[i] + 0.587 * data[i + 1] + 0.114 * data[i + 2];
                  if (lum < 128) {
                    found = true;
                    break;
                  }
                }
              }
              if (!found) missing.push(col);
            }
            return { w, h, missing };
          },
          { orientation, scale, dpr },
        );
        expect(result.missing, `${orientation} ${scaleLabel}% dpr${dpr}`).toEqual([]);
      }
    }
  }
});

test('印刷用SVGは300dpiで孤立した点が縦横ともすべて描かれる', async ({ page }) => {
  await openApp(page);
  await replay(page, fixture('isolated_columns.bin'));
  await expect(page.locator('#point-count')).toHaveText('2,688 / 3,000 打点');

  const transformFor = (orientation: 'horizontal' | 'vertical') =>
    orientation === 'horizontal' ? 'matrix(0 1 1 0 56 80)' : 'matrix(-1 0 0 1 416 48)';

  for (const orientation of ['horizontal', 'vertical'] as const) {
    await page
      .getByLabel(orientation === 'horizontal' ? '横' : '縦', { exact: true })
      .check();
    await expect
      .poll(async () => page.locator('#graph g[transform]').first().getAttribute('transform'))
      .toBe(transformFor(orientation));
    const result = await page.evaluate(async (o) => {
      const svg = document.getElementById('print-graph') as unknown as SVGSVGElement;
      const widthMm = parseFloat(svg.getAttribute('width') ?? '0');
      const heightMm = parseFloat(svg.getAttribute('height') ?? '0');
      const dpi = 300;
      const pxPerMm = dpi / 25.4;
      const w = Math.round(widthMm * pxPerMm);
      const h = Math.round(heightMm * pxPerMm);
      const viewBox = (svg.getAttribute('viewBox') ?? '').split(/\s+/).map(Number);
      const copy = svg.cloneNode(true) as SVGSVGElement;
      copy.setAttribute('width', String(w));
      copy.setAttribute('height', String(h));
      copy.setAttribute('xmlns', 'http://www.w3.org/2000/svg');
      const xml = new XMLSerializer().serializeToString(copy);
      const url = URL.createObjectURL(new Blob([xml], { type: 'image/svg+xml;charset=utf-8' }));
      const img = new Image();
      await new Promise<void>((resolve, reject) => {
        img.onload = () => resolve();
        img.onerror = () => reject(new Error('svg image load failed'));
        img.src = url;
      });
      URL.revokeObjectURL(url);
      const canvas = document.createElement('canvas');
      canvas.width = w;
      canvas.height = h;
      const ctx = canvas.getContext('2d', { willReadFrequently: true });
      if (!ctx) return { error: 'ctx missing', missing: [] as number[] };
      ctx.fillStyle = '#ffffff';
      ctx.fillRect(0, 0, w, h);
      ctx.drawImage(img, 0, 0);
      const data = ctx.getImageData(0, 0, w, h).data;
      const transformAttr = svg.querySelector('g[transform]')!.getAttribute('transform')!;
      const nums = transformAttr
        .match(/matrix\(([^)]+)\)/)![1]
        .split(/[ ,]+/)
        .map(Number);
      const [a, b, c, d, e, f] = nums;
      const scaleX = w / viewBox[2];
      const scaleY = h / viewBox[3];
      const missing: number[] = [];
      for (let col = 0; col < 384; col++) {
        const beat = col * 7;
        const xMm = a * (col + 0.5) + c * (beat + 0.5) + e;
        const yMm = b * (col + 0.5) + d * (beat + 0.5) + f;
        const px = xMm * scaleX;
        const py = yMm * scaleY;
        let found = false;
        const r = 2;
        for (let dy = -r; dy <= r && !found; dy++) {
          for (let dx = -r; dx <= r; dx++) {
            const x = Math.round(px + dx);
            const y = Math.round(py + dy);
            if (x < 0 || y < 0 || x >= w || y >= h) continue;
            const i = (y * w + x) * 4;
            const lum = 0.299 * data[i] + 0.587 * data[i + 1] + 0.114 * data[i + 2];
            if (lum < 128) {
              found = true;
              break;
            }
          }
        }
        if (!found) missing.push(col);
      }
      return { w, h, widthMm, heightMm, orientation: o, missing };
    }, orientation);
    expect(result.missing, `${orientation} 300dpi`).toEqual([]);
  }
});

test('接続の6通りの表示が、文言・色・印で区別される', async ({ page }) => {
  await installFakeSerial(page);
  await openApp(page);

  const off = await connectionInfo(page);
  expect(off).toMatchObject({
    text: '未接続',
    background: 'rgb(180, 191, 201)',
    color: 'rgb(23, 33, 45)',
    button: '接続',
  });
  expect(off!.icon).toEqual({ circle: true, dashed: false, path: false, line: false });

  await fakeSerial(page, 'setHoldRequest', true);
  await page.getByRole('button', { name: '接続', exact: true }).click();
  await expect.poll(async () => (await connectionInfo(page))?.text).toBe('接続しています…');
  const connecting = await connectionInfo(page);
  expect(connecting).toMatchObject({
    background: 'rgb(245, 184, 46)',
    color: 'rgb(59, 41, 0)',
    button: null,
  });
  expect(connecting!.icon).toEqual({ circle: true, dashed: true, path: false, line: false });
  expect(connecting!.animation).not.toBe('none');
  await page.emulateMedia({ reducedMotion: 'reduce' });
  await expect.poll(async () => (await connectionInfo(page))?.animation).toBe('none');
  await page.emulateMedia({ reducedMotion: null });

  await fakeSerial(page, 'resolveRequest');
  await fakeSerial(page, 'setHoldRequest', false);
  await expect.poll(async () => (await connectionInfo(page))?.text).toBe('接続済み');
  const on = await connectionInfo(page);
  expect(on).toMatchObject({
    background: 'rgb(10, 116, 80)',
    color: 'rgb(255, 255, 255)',
    button: '切断',
  });
  expect(on!.icon).toEqual({ circle: true, dashed: false, path: true, line: false });

  await fakeSerial(page, 'setHoldClose', true);
  await page.getByRole('button', { name: '切断', exact: true }).click();
  await expect.poll(async () => (await connectionInfo(page))?.text).toBe('切断しています…');
  const disconnecting = await connectionInfo(page);
  expect(disconnecting).toMatchObject({
    background: 'rgb(245, 184, 46)',
    color: 'rgb(59, 41, 0)',
    button: null,
  });
  expect(disconnecting!.icon).toEqual({ circle: true, dashed: true, path: false, line: false });
  expect(disconnecting!.animation).not.toBe('none');
  await fakeSerial(page, 'resolveClose');
  await fakeSerial(page, 'setHoldClose', false);
  await expect.poll(async () => (await connectionInfo(page))?.text).toBe('未接続');

  await page.getByRole('button', { name: '接続', exact: true }).click();
  await expect.poll(async () => (await connectionInfo(page))?.text).toBe('接続済み');
  await fakeSerial(page, 'losePort');
  await expect.poll(async () => (await connectionInfo(page))?.text).toBe('接続が切れました');
  const lost = await connectionInfo(page);
  expect(lost).toMatchObject({
    background: 'rgb(176, 20, 58)',
    color: 'rgb(255, 255, 255)',
    button: '接続',
  });
  expect(lost!.icon).toEqual({ circle: true, dashed: false, path: true, line: false });
  await expect(page.locator('#errors')).toContainText(
    '機器との接続が切れました。ケーブルを確認してください。',
  );
  await expect(page.getByRole('button', { name: '再接続', exact: true })).toBeVisible();

  const states = [off, connecting, on, disconnecting, lost];
  expect(
    new Set(
      states.map((s) => JSON.stringify({ text: s!.text, background: s!.background, icon: s!.icon })),
    ).size,
  ).toBe(5);
});

test('非対応ブラウザの表示と、再生・保存が使えること', async ({ page }) => {
  await disableSerial(page);
  await page.route('https://app.test/**', async (route) => {
    const url = new URL(route.request().url());
    const response = await route.fetch({
      url: `http://localhost:5173${url.pathname}${url.search}`,
    });
    await route.fulfill({ response });
  });
  await page.goto('https://app.test/');
  await expect(page.getByRole('heading', { name: 'Time Grapher' })).toBeVisible();
  const info = await connectionInfo(page);
  expect(info).toMatchObject({
    text: 'このブラウザは非対応',
    background: 'rgb(255, 255, 255)',
    color: 'rgb(23, 33, 45)',
    borderStyle: 'dashed',
    button: null,
  });
  expect(info!.icon).toEqual({ circle: true, dashed: false, path: false, line: true });
  await expect(page.locator('#unsupported-message')).toHaveText(
    'このブラウザは機器との接続に対応していません。PC版のChromeまたはEdgeで開いてください。',
  );
  const run = await runInfo(page);
  expect(run.mainDisabled).toBe(true);
  await replay(page, fixture('rate0.bin'));
  await expect(page.locator('#graph')).toBeVisible();
});

test('接続先が未選択なら選択画面が開き、USBを選んで接続でき、再読み込み後も記憶される', async ({
  page,
}) => {
  await installFakeSerial(page, false);
  await openApp(page);

  const connection = page.locator('#connection');
  await expect(connection).toHaveAttribute('data-connection', 'off');
  await expect(connection).toHaveAttribute('data-source', 'none');
  await expect(connection.locator('.conn-label')).toHaveText('接続先は未選択');
  await expect(connection.locator('.conn-source')).toHaveCount(0);
  await expect(connection.locator('.conn-icon')).toHaveCount(0);

  await page.getByRole('button', { name: '接続', exact: true }).click();
  const dialog = page.locator('#connect-dialog');
  await expect(dialog).toBeVisible();
  await expect(dialog).toHaveAttribute('role', 'dialog');
  await expect(page.locator('#connect-dialog-title')).toHaveText('接続先を選んでください');
  await expect(page.locator('input[name="connect-source"]')).toHaveCount(2);
  await expect(page.locator('input[name="connect-source"][value="usb"]')).toBeChecked();
  await expect(page.locator('#server-address')).toBeDisabled();
  await expect(page.locator('#connect-confirm')).toHaveText('接続');
  await expect(page.locator('#connect-cancel')).toHaveText('キャンセル');
  await expect(connection).toHaveAttribute('data-connection', 'off');
  await expect(connection.locator('.conn-label')).toHaveText('接続先は未選択');

  await page.locator('#connect-confirm').click();
  await expect(dialog).toHaveCount(0);
  await expect(connection).toHaveAttribute('data-source', 'usb');
  await expect.poll(async () => (await connectionInfo(page))?.text).toBe('接続済み');
  const info = await connectionInfo(page);
  expect(info?.source).toBe('USB');
  await expect(connection.locator('.conn-source svg')).toHaveCount(1);

  await page.reload();
  await expect(page.getByRole('heading', { name: 'Time Grapher' })).toBeVisible();
  await expect(connection).toHaveAttribute('data-source', 'usb');
  await expect(connection.locator('.conn-source')).toContainText('USB');
  await expect(connection.locator('.conn-label')).toHaveText('未接続');

  await page.getByRole('button', { name: '接続', exact: true }).click();
  await expect(page.locator('#connect-dialog')).toHaveCount(0);
  await expect.poll(async () => (await connectionInfo(page))?.text).toBe('接続済み');
  expect((await connectionInfo(page))?.source).toBe('USB');
});

test('接続先の選択画面はEscで取り消し、接続も記憶もしない', async ({ page }) => {
  await installFakeSerial(page, false);
  await openApp(page);
  await page.getByRole('button', { name: '接続', exact: true }).click();
  await expect(page.locator('#connect-dialog')).toBeVisible();
  await page.keyboard.press('Escape');
  await expect(page.locator('#connect-dialog')).toHaveCount(0);
  await expect(page.locator('#connection')).toHaveAttribute('data-source', 'none');
  await expect(page.locator('#connection')).toHaveAttribute('data-connection', 'off');
  await expect(page.locator('#connection .conn-label')).toHaveText('接続先は未選択');
  expect(await page.evaluate(() => localStorage.getItem('time-grapher.settings'))).toBeNull();
});

test('接続先が未選択のときは［接続］だけ、接続先を選ぶと［接続先を変更］が出る', async ({
  page,
}) => {
  await installFakeSerial(page, false);
  await openApp(page);
  await expect(page.locator('#change-source')).toHaveCount(0);
  const connection = page.locator('#connection');
  await expect(connection.locator('button')).toHaveCount(1);
  await expect(connection.locator('button')).toHaveText('接続');
  await expect(connection.locator('.conn-label')).toHaveText('接続先は未選択');

  await page.getByRole('button', { name: '接続', exact: true }).click();
  await expect(page.locator('#connect-dialog')).toBeVisible();
  await fakeSerial(page, 'setHoldRequest', true);
  await page.locator('#connect-confirm').click();
  await expect.poll(async () => (await connectionInfo(page))?.text).toBe('接続しています…');
  const change = page.locator('#change-source');
  await expect(change).toBeDisabled();
  await expect(change).toHaveAttribute('title', '切断すると変更できます');
  await expect(change).toHaveAttribute('aria-describedby', 'change-source-hint');
  await expect(page.locator('#change-source-hint')).toHaveText('切断すると変更できます');

  await fakeSerial(page, 'resolveRequest');
  await fakeSerial(page, 'setHoldRequest', false);
  await expect.poll(async () => (await connectionInfo(page))?.text).toBe('接続済み');
  await expect(change).toBeDisabled();
  await expect(change).toHaveAttribute('title', '切断すると変更できます');

  await page.getByRole('button', { name: '切断', exact: true }).click();
  await expect.poll(async () => (await connectionInfo(page))?.text).toBe('未接続');
  await expect(change).toBeEnabled();
  expect(await change.getAttribute('title')).toBeNull();
  await expect(page.locator('#change-source-hint')).toHaveCount(0);

  await change.click();
  await expect(page.locator('#connect-dialog')).toBeVisible();
  await expect(page.locator('input[name="connect-source"][value="usb"]')).toBeChecked();
  await page.locator('#connect-cancel').click();
  await expect(page.locator('#connect-dialog')).toHaveCount(0);
});

test('グラフがないときの手順は、接続先を選ぶ案内になっている', async ({ page }) => {
  await openApp(page);
  await expect(page.locator('#instructions')).toContainText(
    '［測定待機］を押します。初めてのときは、接続先を選びます。',
  );
});

test('測定の帯の見出しと主ボタンが8章の表と一致する（再生）', async ({ page }) => {
  await openApp(page);
  let info = await runInfo(page);
  expect(info).toMatchObject({
    heading: '測定を始めましょう',
    main: '測定待機',
    tone: 'rgb(243, 245, 247)',
    mainDisabled: false,
  });
  expect(info.progressMax).toBe('3000');
  expect(info.progressNow).toBe('0');

  await page.locator('input[type="file"]').setInputFiles(fixture('full375.bin'));
  await expect.poll(async () => (await runInfo(page)).heading).toBe('生データを再生しています');
  info = await runInfo(page);
  expect(info.mainDisabled).toBe(true);
  await expect
    .poll(async () => (await runInfo(page)).heading, { timeout: 20_000 })
    .toBe('測定が終わりました');
  info = await runInfo(page);
  expect(info).toMatchObject({
    main: '次の測定を待機',
    tone: 'rgb(243, 245, 247)',
    mainDisabled: false,
    progressNow: '3000',
    progressColor: 'rgb(10, 116, 80)',
  });

  await page.locator('input[type="file"]').setInputFiles(fixture('rate0.bin'));
  await expect
    .poll(async () => (await runInfo(page)).heading, { timeout: 20_000 })
    .toBe('途中で終了しました');
  info = await runInfo(page);
  expect(info).toMatchObject({
    main: '次の測定を待機',
    tone: 'rgb(243, 245, 247)',
    progressColor: 'rgb(10, 116, 80)',
  });
  expect(Number(info.progressNow)).toBeGreaterThan(0);

  await page.locator('input[type="file"]').setInputFiles(fixture('no_trailer.bin'));
  await expect
    .poll(async () => (await runInfo(page)).heading, { timeout: 20_000 })
    .toBe('再生が終わりました');
  info = await runInfo(page);
  expect(info).toMatchObject({
    main: '次の測定を待機',
    tone: 'rgb(243, 245, 247)',
    progressColor: 'rgb(10, 116, 80)',
  });
});

test('測定の帯の見出しと主ボタンが8章の表と一致する（接続・測定）', async ({ page }) => {
  await installFakeSerial(page);
  await openApp(page);
  let info = await runInfo(page);
  expect(info).toMatchObject({
    heading: '測定を始めましょう',
    main: '測定待機',
    tone: 'rgb(243, 245, 247)',
  });

  await page.getByRole('button', { name: '接続', exact: true }).click();
  await expect.poll(async () => (await connectionInfo(page))?.text).toBe('接続済み');
  await page.getByRole('button', { name: '測定待機', exact: true }).click();
  await expect
    .poll(async () => (await runInfo(page)).heading)
    .toBe('WT-2000の赤ボタンを押してください');
  info = await runInfo(page);
  expect(info).toMatchObject({ main: '待機を解除', tone: 'rgb(245, 184, 46)' });

  await fakeSerial(page, 'sendBytes', rowBytes());
  await expect.poll(async () => (await runInfo(page)).heading).toBe('測定しています');
  info = await runInfo(page);
  expect(info).toMatchObject({
    main: '測定を終了',
    tone: 'rgb(19, 40, 73)',
    progressColor: 'rgb(10, 116, 80)',
  });
  expect(info.mainDisabled).toBe(false);
  await expect(page.locator('#point-count')).toHaveText('8 / 3,000 打点');
  await expect(page.locator('#elapsed-status')).toBeVisible();

  await page.getByRole('button', { name: '測定を終了', exact: true }).click();
  await expect.poll(async () => (await runInfo(page)).heading).toBe('アプリで終了しました');
  info = await runInfo(page);
  expect(info).toMatchObject({
    main: '次の測定を待機',
    tone: 'rgb(243, 245, 247)',
    progressColor: 'rgb(10, 116, 80)',
  });

  await page.getByRole('button', { name: '次の測定を待機', exact: true }).click();
  await expect
    .poll(async () => (await runInfo(page)).heading)
    .toBe('WT-2000の赤ボタンを押してください');
  info = await runInfo(page);
  expect(info.detail).toBe('測定が始まると、表示中のグラフは消えます');

  await fakeSerial(page, 'sendBytes', rowBytes());
  await expect.poll(async () => (await runInfo(page)).heading).toBe('測定しています');
  await fakeSerial(page, 'losePort');
  await expect.poll(async () => (await runInfo(page)).heading).toBe('切断により中断しました');
  info = await runInfo(page);
  expect(info).toMatchObject({
    main: '測定待機',
    tone: 'rgb(243, 245, 247)',
    progressColor: 'rgb(176, 20, 58)',
  });
  await expect(page.locator('#errors')).toContainText(
    '機器との接続が切れました。ケーブルを確認してください。',
  );
});

test('時間切れで終了しましたと帯・進み具合が変わる', async ({ page }) => {
  await page.clock.install({ time: new Date('2026-01-01T00:00:00Z') });
  await installFakeSerial(page);
  await openApp(page);
  await page.getByRole('button', { name: '接続', exact: true }).click();
  await expect.poll(async () => (await connectionInfo(page))?.text).toBe('接続済み');
  await page.getByRole('button', { name: '測定待機', exact: true }).click();
  await expect
    .poll(async () => (await runInfo(page)).heading)
    .toBe('WT-2000の赤ボタンを押してください');
  await fakeSerial(page, 'sendBytes', rowBytes());
  await expect.poll(async () => (await runInfo(page)).heading).toBe('測定しています');
  await page.clock.fastForward(660_000);
  await expect.poll(async () => (await runInfo(page)).heading).toBe('時間切れで終了しました');
  const info = await runInfo(page);
  expect(info).toMatchObject({
    main: '次の測定を待機',
    tone: 'rgb(243, 245, 247)',
    progressColor: 'rgb(176, 20, 58)',
  });
  await expect(page.locator('#timeout-message')).toBeVisible();
  await expect(page.locator('#timeout-message')).toHaveAttribute('aria-live', 'polite');
});

test('再接続は接続だけを行い、待機しない', async ({ page }) => {
  await installFakeSerial(page);
  await openApp(page);
  await page.getByRole('button', { name: '接続', exact: true }).click();
  await expect.poll(async () => (await connectionInfo(page))?.text).toBe('接続済み');
  await fakeSerial(page, 'losePort');
  await expect.poll(async () => (await connectionInfo(page))?.text).toBe('接続が切れました');
  await expect(page.getByRole('button', { name: '再接続', exact: true })).toBeVisible();
  await page.getByRole('button', { name: '再接続', exact: true }).click();
  await expect.poll(async () => (await connectionInfo(page))?.text).toBe('接続済み');
  const info = await runInfo(page);
  expect(info.heading).toBe('測定を始めましょう');
  expect(info.main).toBe('測定待機');
  await expect(page.getByRole('button', { name: '再接続', exact: true })).toHaveCount(0);
});

test('計器の針と数字が選んだ線の日差と一致し、追加・選択・削除で選択が移る', async ({
  page,
}) => {
  await openApp(page);
  await replay(page, fixture('rate0.bin'));
  let dial = await dialInfo(page);
  expect(dial).not.toBeNull();
  expect(dial!.needle).toBeNull();
  expect(dial!.value).toBe('線を引くと表示');
  expect(dial!.label).toContain('日差');
  await expect(page.locator('#rate-lines li')).toHaveCount(0);

  await dragOnGraph(page, 156, 272, 1236, 92);
  await expect(page.locator('#rate-lines li')).toHaveCount(1);
  await expect.poll(async () => (await dialInfo(page))?.needle).toBe('rotate(40 105 100)');
  dial = await dialInfo(page);
  expect(dial!.value).toBe('+20.0');
  expect(dial!.label).toContain('+20.0 秒/日');
  await expect(page.locator('#rate-lines li button.pick').first()).toHaveAttribute(
    'aria-pressed',
    'true',
  );
  expect(await rateLineWidths(page, '#graph')).toEqual(['3']);
  expect(await rateLineWidths(page, '#export-graph')).toEqual(['2']);

  await dragOnGraph(page, 156, 330, 696, 420);
  await expect(page.locator('#rate-lines li')).toHaveCount(2);
  await expect.poll(async () => (await dialInfo(page))?.needle).toBe('rotate(-40 105 100)');
  dial = await dialInfo(page);
  expect(dial!.value).toBe('-20.0');
  expect(dial!.label).toContain('-20.0 秒/日');
  expect(
    await page
      .locator('#rate-lines li button.pick')
      .evaluateAll((els) => els.map((e) => e.getAttribute('aria-pressed'))),
  ).toEqual(['false', 'true']);
  expect(await rateLineWidths(page, '#graph')).toEqual(['1.5', '3']);
  expect(await rateLineWidths(page, '#export-graph')).toEqual(['2', '2']);

  await page.locator('#rate-lines li button.pick').first().click();
  await expect.poll(async () => (await dialInfo(page))?.needle).toBe('rotate(40 105 100)');
  expect(
    await page
      .locator('#rate-lines li button.pick')
      .evaluateAll((els) => els.map((e) => e.getAttribute('aria-pressed'))),
  ).toEqual(['true', 'false']);
  expect(await rateLineWidths(page, '#graph')).toEqual(['3', '1.5']);

  await dragOnGraph(page, 156, 330, 264, 330);
  await expect.poll(async () => (await dialInfo(page))?.needle).toBe('rotate(-50 105 100)');
  dial = await dialInfo(page);
  expect(dial!.value).toBe('-25.0');
  expect(
    await page
      .locator('#rate-lines li button.pick')
      .evaluateAll((els) => els.map((e) => e.getAttribute('aria-pressed'))),
  ).toEqual(['false', 'true']);
  expect(await rateLineWidths(page, '#graph')).toEqual(['1.5', '3']);

  await page.getByRole('button', { name: '測定線2を削除', exact: true }).click();
  await expect(page.locator('#rate-lines li')).toHaveCount(1);
  await expect.poll(async () => (await dialInfo(page))?.needle).toBe('rotate(40 105 100)');
  await expect(page.locator('#rate-lines li button.pick').first()).toHaveAttribute(
    'aria-pressed',
    'true',
  );
  expect(await rateLineWidths(page, '#graph')).toEqual(['3']);

  await page.getByRole('button', { name: 'すべて削除', exact: true }).click();
  await expect(page.locator('#rate-lines li')).toHaveCount(0);
  await expect.poll(async () => (await dialInfo(page))?.needle).toBeNull();
  dial = await dialInfo(page);
  expect(dial!.value).toBe('線を引くと表示');

  await dragOnGraph(page, 56, 272, 164, 182);
  await expect.poll(async () => (await dialInfo(page))?.needle).toBe('rotate(120 105 100)');
  dial = await dialInfo(page);
  expect(dial!.value).toBe('+100.0');
  expect(dial!.label).toContain('+100.0 秒/日');

  await dragOnGraph(page, 556, 272, 664, 362);
  await expect.poll(async () => (await dialInfo(page))?.needle).toBe('rotate(-120 105 100)');
  dial = await dialInfo(page);
  expect(dial!.value).toBe('-100.0');

  await page.getByRole('button', { name: 'すべて削除', exact: true }).click();
  await dragOnGraph(page, 56, 272, 63, 282);
  await expect(page.locator('#rate-lines li')).toHaveCount(1);
  await expect.poll(async () => (await dialInfo(page))?.value).toBe('—');
  dial = await dialInfo(page);
  expect(dial!.needle).toBeNull();
  expect(dial!.label).toContain('日差');
});

test('幅1440pxの横表示でグラフの枠が画面の幅いっぱいになり、幅400pxでもページが横にはみ出さない', async ({
  page,
}) => {
  await page.setViewportSize({ width: 1440, height: 1000 });
  await openApp(page);
  await replay(page, fixture('rate0.bin'));
  const paper = await page.locator('#graph-scroll').boundingBox();
  expect(paper).not.toBeNull();
  const viewportWidth = await page.evaluate(() => document.documentElement.clientWidth);
  expect(Math.abs(paper!.width - viewportWidth)).toBeLessThanOrEqual(1);
  expect(paper!.width).toBeGreaterThan(1400);

  await page.getByLabel('縦', { exact: true }).check();
  await expect
    .poll(async () => page.locator('#graph g[transform]').first().getAttribute('transform'))
    .toContain('416 48');
  const verticalPaper = await page.locator('#graph-scroll').boundingBox();
  expect(verticalPaper).not.toBeNull();
  expect(Math.abs(verticalPaper!.width - 480)).toBeLessThanOrEqual(1);
  const dialBox = await page.locator('#dial').boundingBox();
  expect(dialBox).not.toBeNull();
  expect(dialBox!.x).toBeGreaterThanOrEqual(verticalPaper!.x + verticalPaper!.width - 1);

  await page.setViewportSize({ width: 400, height: 900 });
  await page.getByLabel('横', { exact: true }).check();
  await expect
    .poll(async () => page.locator('#graph g[transform]').first().getAttribute('transform'))
    .toBe('matrix(0 1 1 0 56 80)');
  const overflowH = await page.evaluate(() => ({
    doc: document.documentElement.scrollWidth,
    body: document.body.scrollWidth,
    width: document.documentElement.clientWidth,
  }));
  expect(overflowH.doc).toBeLessThanOrEqual(overflowH.width);
  expect(overflowH.body).toBeLessThanOrEqual(overflowH.width);

  await page.getByLabel('縦', { exact: true }).check();
  await expect
    .poll(async () => page.locator('#graph g[transform]').first().getAttribute('transform'))
    .toContain('416 48');
  const overflowV = await page.evaluate(() => ({
    doc: document.documentElement.scrollWidth,
    body: document.body.scrollWidth,
    width: document.documentElement.clientWidth,
  }));
  expect(overflowV.doc).toBeLessThanOrEqual(overflowV.width);
  expect(overflowV.body).toBeLessThanOrEqual(overflowV.width);

  await page.getByRole('button', { name: 'リセット', exact: true }).click();
  const overflowIdle = await page.evaluate(() => ({
    doc: document.documentElement.scrollWidth,
    body: document.body.scrollWidth,
    width: document.documentElement.clientWidth,
  }));
  expect(overflowIdle.doc).toBeLessThanOrEqual(overflowIdle.width);
  expect(overflowIdle.body).toBeLessThanOrEqual(overflowIdle.width);
});

test('生データの見出しにサイズと使用量の棒を出す', async ({ page }) => {
  await installFakeSerial(page);
  await openApp(page);
  await page.getByRole('button', { name: '接続', exact: true }).click();
  await expect.poll(async () => (await connectionInfo(page))?.text).toBe('接続済み');
  await page.getByRole('button', { name: '測定待機', exact: true }).click();
  await expect
    .poll(async () => (await runInfo(page)).heading)
    .toBe('WT-2000の赤ボタンを押してください');
  await fakeSerial(page, 'sendBytes', rowBytes());
  await expect.poll(async () => (await runInfo(page)).heading).toBe('測定しています');
  const summary = page.locator('#raw-data summary');
  await expect(summary).toContainText('生データ');
  await expect(summary).toContainText('391 バイト');
  const meter = page.locator('#raw-meter');
  await expect(meter).toHaveAttribute('role', 'progressbar');
  await expect(meter).toHaveAttribute('aria-valuemax', '4194304');
  await expect.poll(async () => Number(await meter.getAttribute('aria-valuenow'))).toBe(391);
  const width = await meter.locator('i').evaluate((el) => (el as HTMLElement).style.width);
  expect(parseFloat(width)).toBeGreaterThan(0);
});

test('縦表示・倍率50%でも測定線のドラッグ位置が正しい', async ({ page }) => {
  await openApp(page);
  await page.getByLabel('縦', { exact: true }).check();
  await page.getByLabel('50', { exact: true }).check();
  await replay(page, fixture('rate0.bin'));
  await expect
    .poll(async () => page.locator('#graph g[transform]').first().getAttribute('transform'))
    .toBe('matrix(-0.5 0 0 1 224 48)');
  await dragOnGraph(page, 128, 96, 173, 636);
  await expect(page.locator('#rate-lines li')).toHaveCount(1);
  await expect.poll(async () => (await dialInfo(page))?.needle).toBe('rotate(40 105 100)');
  const dial = await dialInfo(page);
  expect(dial!.value).toBe('+20.0');
});

test('罫線の下書き: 待機中は枠線と中心線の3本だけが3000打点まで出る', async ({ page }) => {
  await installFakeSerial(page);
  await openApp(page);
  await connectAndArm(page);
  const summary = await previewSummary(page);
  expect(summary.exists).toBe(true);
  expect(summary.ariaHidden).toBe('true');
  expect([...summary.kinds].sort()).toEqual(['center', 'frame-left', 'frame-right']);
  expect(summary.pathCount).toBe(3);
  expect(summary.dots).toBe(3750);
  expect(summary.minBeat).toBe(0);
  expect(summary.maxBeat).toBe(2998);
  expect(summary.columnsByKind['frame-left']).toEqual([0]);
  expect(summary.columnsByKind['frame-right']).toEqual([383]);
  expect(summary.columnsByKind['center']).toEqual([192]);
  expect(summary.separatorRows).toEqual([]);
});

test('02-early-stopの13行目を受信すると区切り線が13行ごとに出る', async ({ page }) => {
  const rows = readCaptureRows(capture('02-early-stop.bin'));
  expect(rows.length).toBe(42);
  await installFakeSerial(page);
  await openApp(page);
  await connectAndArm(page);

  await sendRows(page, rows, 0, 12);
  await expect(page.locator('#point-count')).toHaveText('96 / 3,000 打点');
  expect((await previewSummary(page)).separatorRows).toEqual([]);

  await sendRows(page, rows, 12, 13);
  await expect(page.locator('#point-count')).toHaveText('104 / 3,000 打点');
  const summary = await previewSummary(page);
  expect(summary.separatorRows).toEqual(
    Array.from({ length: 27 }, (_, i) => 25 + i * 13),
  );
  expect(summary.columnsByKind['separator']).toEqual(
    Array.from({ length: 91 }, (_, i) => 12 + i * 4),
  );
});

test('04-auto-stopは先頭行欠けで区切り線の間隔が12行から13行に直る', async ({ page }) => {
  const rows = readCaptureRows(capture('04-auto-stop.bin'));
  expect(rows.length).toBe(374);
  await installFakeSerial(page);
  await openApp(page);
  await connectAndArm(page);

  await sendRows(page, rows, 0, 12);
  await expect(page.locator('#point-count')).toHaveText('96 / 3,000 打点');
  let summary = await previewSummary(page);
  expect(summary.separatorRows).toEqual(
    Array.from({ length: 30 }, (_, i) => 23 + i * 12),
  );

  await sendRows(page, rows, 12, 25);
  await expect(page.locator('#point-count')).toHaveText('200 / 3,000 打点');
  summary = await previewSummary(page);
  expect(summary.separatorRows).toEqual(
    Array.from({ length: 26 }, (_, i) => 37 + i * 13),
  );
  expect(summary.separatorRows).not.toContain(35);
});

test('13行以外の20行間隔でも受信した区切り線から間隔が決まる', async ({ page }) => {
  await installFakeSerial(page);
  await openApp(page);
  await connectAndArm(page);
  const normal = gridRowBytes(false);
  const separator = gridRowBytes(true);

  const firstRows = Array.from({ length: 19 }, () => normal);
  firstRows.push(separator);
  await sendRows(page, firstRows, 0, 20);
  await expect(page.locator('#point-count')).toHaveText('160 / 3,000 打点');
  let summary = await previewSummary(page);
  expect(summary.separatorRows).toEqual(
    Array.from({ length: 17 }, (_, i) => 39 + i * 20),
  );

  const nextRows = Array.from({ length: 19 }, () => normal);
  nextRows.push(separator);
  await sendRows(page, nextRows, 0, 20);
  await expect(page.locator('#point-count')).toHaveText('320 / 3,000 打点');
  summary = await previewSummary(page);
  expect(summary.separatorRows[0]).toBe(59);
  expect(summary.separatorRows).not.toContain(39);
});

test('下書きは受信済み範囲・終了後・リセット後・前のグラフを見せる待機中に出ない', async ({ page }) => {
  await installFakeSerial(page);
  await openApp(page);
  await connectAndArm(page);
  expect((await previewSummary(page)).exists).toBe(true);

  const row = gridRowBytes(false);
  await sendRows(page, [row], 0, 1);
  await expect(page.locator('#point-count')).toHaveText('8 / 3,000 打点');
  let summary = await previewSummary(page);
  expect(summary.exists).toBe(true);
  expect(summary.minBeat).toBe(8);

  await sendRows(page, [row, row, row], 0, 3);
  await expect(page.locator('#point-count')).toHaveText('32 / 3,000 打点');
  summary = await previewSummary(page);
  expect(summary.minBeat).toBe(32);

  await fakeSerial(page, 'sendBytes', [0x1d, 0x2f, 0x00, 0x1b, 0x40, 0x41, 0x00, 0x0a]);
  await expect
    .poll(async () => (await runInfo(page)).heading)
    .toBe('途中で終了しました');
  summary = await previewSummary(page);
  expect(summary.exists).toBe(false);

  await page.getByRole('button', { name: '次の測定を待機', exact: true }).click();
  await expect
    .poll(async () => (await runInfo(page)).heading)
    .toBe('WT-2000の赤ボタンを押してください');
  expect((await previewSummary(page)).exists).toBe(false);

  await page.getByRole('button', { name: 'リセット', exact: true }).click();
  expect((await previewSummary(page)).exists).toBe(false);
});

test('下書きは書き出し・印刷に含まれず、縦横×倍率で実際の罫線と位置が一致する', async ({ page }) => {
  await installFakeSerial(page);
  await openApp(page);
  const idleHtml = await page.evaluate(() => ({
    exportGraph: document.getElementById('export-graph')?.outerHTML ?? '',
    printGraph: document.getElementById('print-graph')?.outerHTML ?? '',
  }));
  await connectAndArm(page);
  const armedHtml = await page.evaluate(() => ({
    exportGraph: document.getElementById('export-graph')?.outerHTML ?? '',
    printGraph: document.getElementById('print-graph')?.outerHTML ?? '',
  }));
  expect(armedHtml.exportGraph).toBe(idleHtml.exportGraph);
  expect(armedHtml.printGraph).toBe(idleHtml.printGraph);
  expect(armedHtml.exportGraph).not.toContain('data-grid-preview');
  expect(armedHtml.printGraph).not.toContain('data-grid-preview');

  const normal = gridRowBytes(false);
  const separator = gridRowBytes(true);
  const orientations = ['horizontal', 'vertical'] as const;
  const scales = ['100', '70', '50'] as const;
  for (const orientation of orientations) {
    for (const scale of scales) {
      await page.getByRole('button', { name: 'リセット', exact: true }).click();
      await expect
        .poll(async () => (await runInfo(page)).heading)
        .toBe('測定を始めましょう');
      await page
        .getByLabel(orientation === 'horizontal' ? '横' : '縦', { exact: true })
        .check();
      await page.getByLabel(scale, { exact: true }).check();
      await page.getByRole('button', { name: '測定待機', exact: true }).click();
      await expect
        .poll(async () => (await runInfo(page)).heading)
        .toBe('WT-2000の赤ボタンを押してください');

      const rows: number[][] = [];
      for (let i = 0; i < 25; i++) rows.push(i === 12 ? separator : normal);
      await sendRows(page, rows, 0, 25);
      await expect(page.locator('#point-count')).toHaveText('200 / 3,000 打点');

      const preview = await previewSummary(page);
      expect(preview.exists, `${orientation} ${scale}`).toBe(true);
      expect(preview.separatorRows[0], `${orientation} ${scale}`).toBe(25);
      const pointsTransform = await page.evaluate(
        () =>
          document
            .querySelector('#graph > g[transform]:not([data-grid-preview])')
            ?.getAttribute('transform') ?? null,
      );
      expect(preview.transform, `${orientation} ${scale}`).toBe(pointsTransform);
      const previewRects = await previewRectsInRange(page, 200, 207);

      await sendRows(page, [separator], 0, 1);
      await expect(page.locator('#point-count')).toHaveText('208 / 3,000 打点');
      const rowRects = await receivedRowRectsInRange(page, 25, 200, 207);
      expect(rowRects, `${orientation} ${scale}`).not.toBeNull();
      expect(rowRects, `${orientation} ${scale}`).toEqual(previewRects);
    }
  }
});

test('375行の測定でも下書きは少数のpathにまとまり、描画が重くならない', async ({ page }) => {
  await openApp(page);
  const started = Date.now();
  await page.locator('input[type="file"]').setInputFiles(fixture('full375.bin'));
  await expect(page.locator('#graph')).toBeVisible();
  const parsePoints = (text: string | null) => {
    const first = (text ?? '').split(' ')[0].replace(/,/g, '');
    return Number(first) || 0;
  };
  await expect
    .poll(async () => {
      const points = parsePoints(await page.locator('#point-count').textContent());
      return points > 500 && points < 3000 ? points : 0;
    }, { timeout: 10_000 })
    .toBeGreaterThan(500);
  const summary = await previewSummary(page);
  expect(summary.exists).toBe(true);
  expect(summary.pathCount).toBeLessThanOrEqual(4);
  const dom = await page.evaluate(() => ({
    totalPaths: document.querySelectorAll('#graph path').length,
    rows: document.querySelectorAll('#graph > g[transform] > g > path').length,
  }));
  expect(dom.totalPaths).toBeLessThanOrEqual(dom.rows + 4);
  await expect(page.locator('#finish-notice')).toBeVisible({ timeout: 10_000 });
  expect(Date.now() - started).toBeLessThan(10_000);
});

test('05-f7-as-f8を再生すると7振動で表示を切り替えられ、元に戻すとSVGが一致する', async ({ page }) => {
  await openApp(page);
  await replay(page, capture('05-f7-as-f8.bin'));
  await expect(page.locator('#replay-position')).toHaveCount(0);

  const checkbox = page.getByLabel('7振動で表示', { exact: true });
  await expect(checkbox).toBeVisible();
  await expect(checkbox).not.toBeChecked();
  await expect(page.locator('#phase-detail')).toContainText('F=8.0');
  await expect(page.locator('#graph')).toContainText('F=8.0');
  const before = await page.locator('#graph').evaluate((el) => el.outerHTML);

  await checkbox.check();
  await expect(page.locator('#phase-detail')).toContainText('→ 7振動で再計算');
  await expect(page.locator('#graph')).toContainText('→ 7振動で再計算');
  await expect(page.locator('#export-graph')).toContainText('→ 7振動で再計算');
  await expect(page.locator('#print-graph [data-print-kind="condition"]')).toContainText(
    '→ 7振動で再計算',
  );
  await expect(page.locator('#point-count')).toHaveText('3,000 / 3,000 打点');

  await checkbox.uncheck();
  await expect(page.locator('#phase-detail')).not.toContainText('→ 7振動で再計算');
  await expect
    .poll(async () => await page.locator('#graph').evaluate((el) => el.outerHTML))
    .toBe(before);
});

test('7振動で表示のPNGはオフのときと内容が違う', async ({ page }) => {
  await openApp(page);
  await replay(page, capture('05-f7-as-f8.bin'));

  const off = await savePngBytes(page, 'off');
  await page.getByLabel('7振動で表示', { exact: true }).check();
  await expect(page.locator('#phase-detail')).toContainText('→ 7振動で再計算');
  const on = await savePngBytes(page, 'on');
  expect(on.equals(off)).toBe(false);
});

test('7振動で表示の用紙は2625打点で、画面・PNG用・印刷の目盛りと終端の数字が正しい', async ({
  page,
}) => {
  await openApp(page);
  await replay(page, capture('05-f7-as-f8.bin'));
  const checkbox = page.getByLabel('7振動で表示', { exact: true });
  await checkbox.check();
  await expect(page.locator('#phase-detail')).toContainText('→ 7振動で再計算');

  const digitSequence = ['7', '6', '5', '4', '3', '2', '1', '0', '1', '2', '3', '4', '5', '6', '7'];
  const transformFor = (orientation: 'horizontal' | 'vertical', scale: number) =>
    orientation === 'horizontal'
      ? `matrix(0 ${scale} 1 0 56 80)`
      : `matrix(${-scale} 0 0 1 ${32 + 384 * scale} 48)`;

  for (const orientation of ['horizontal', 'vertical'] as const) {
    for (const scale of [1, 0.7, 0.5]) {
      await page
        .getByLabel(orientation === 'horizontal' ? '横' : '縦', { exact: true })
        .check();
      await page.getByLabel(scale === 1 ? '100' : scale === 0.7 ? '70' : '50', { exact: true }).check();
      await expect
        .poll(async () => page.locator('#graph g[transform]').first().getAttribute('transform'))
        .toBe(transformFor(orientation, scale));

      const info = await page.evaluate(
        ({ orientation, scale }) => {
          const svg = document.getElementById('graph') as unknown as SVGSVGElement;
          const endLines = Array.from(svg.querySelectorAll('line[data-end-tick="true"]')).map(
            (l) => ({
              x1: Number(l.getAttribute('x1')),
              y1: Number(l.getAttribute('y1')),
              x2: Number(l.getAttribute('x2')),
              y2: Number(l.getAttribute('y2')),
            }),
          );
          const labels = Array.from(svg.querySelectorAll('[data-end-label="true"]')).map((el) => {
            const r = el.getBoundingClientRect();
            return {
              text: (el.textContent ?? '').trim(),
              left: r.left,
              right: r.right,
              top: r.top,
              bottom: r.bottom,
              cx: r.left + r.width / 2,
              cy: r.top + r.height / 2,
            };
          });
          const sorted = labels.slice().sort((a, b) =>
            orientation === 'horizontal' ? a.cy - b.cy : a.cx - b.cx,
          );
          const svgRect = svg.getBoundingClientRect();
          const labelOverlaps: string[] = [];
          for (let i = 1; i < sorted.length; i++) {
            const prev = sorted[i - 1];
            const cur = sorted[i];
            const gap =
              orientation === 'horizontal' ? cur.top - prev.bottom : cur.left - prev.right;
            if (gap < -0.01) labelOverlaps.push(`${prev.text}/${cur.text}:${gap}`);
          }
          const clipped = sorted
            .filter(
              (l) =>
                l.left < svgRect.left - 0.5 ||
                l.right > svgRect.right + 0.5 ||
                l.top < svgRect.top - 0.5 ||
                l.bottom > svgRect.bottom + 0.5,
            )
            .map((l) => l.text);
          const textEls = Array.from(svg.querySelectorAll('text'));
          const texts = textEls.map((t) => (t.textContent ?? '').trim());
          const conditionEl = textEls.find((t) =>
            (t.textContent ?? '').includes('F=8.0'),
          );
          return {
            width: Number(svg.getAttribute('width')),
            height: Number(svg.getAttribute('height')),
            lineCount: endLines.length,
            firstLine: endLines[0],
            labelCount: labels.length,
            labelTexts: sorted.map((l) => l.text),
            spacing:
              sorted.length > 1
                ? orientation === 'horizontal'
                  ? sorted[1].cy - sorted[0].cy
                  : sorted[1].cx - sorted[0].cx
                : null,
            labelOverlaps,
            clipped,
            polygonCount: svg.querySelectorAll('polygon').length,
            hasPlus8: texts.includes('+8'),
            hasMinus8: texts.includes('-8'),
            hasPlus9: texts.includes('+9'),
            hasMinus9: texts.includes('-9'),
            conditionFontSize: conditionEl
              ? Number(conditionEl.getAttribute('font-size'))
              : 0,
          };
        },
        { orientation, scale },
      );

      const tag = `${orientation} ${scale}`;
      expect(info.width, `${tag} width`).toBeCloseTo(
        orientation === 'horizontal' ? 56 + 2625 + 28 : 384 * scale + 64,
        5,
      );
      expect(info.height, `${tag} height`).toBeCloseTo(
        orientation === 'horizontal' ? 48 + 32 + 384 * scale + 32 : 48 + 2625 + 28,
        5,
      );
      expect(info.lineCount, `${tag} end lines`).toBe(15);
      expect(info.labelCount, `${tag} end labels`).toBe(15);
      expect(info.labelTexts, `${tag} end label texts`).toEqual(digitSequence);
      expect(info.polygonCount, `${tag} side markers`).toBe(40);
      expect(info.hasPlus8 || info.hasMinus8, `${tag} ±8`).toBe(false);
      expect(info.hasPlus9 && info.hasMinus9, `${tag} ±9`).toBe(true);
      expect(info.labelOverlaps, `${tag} label overlaps`).toEqual([]);
      expect(info.clipped, `${tag} clipped labels`).toEqual([]);
      if (orientation === 'vertical' && scale < 1) {
        expect(info.conditionFontSize, `${tag} condition font shrinks`).toBeLessThan(13);
      } else {
        expect(info.conditionFontSize, `${tag} condition font stays`).toBe(13);
      }
      expect(info.spacing, `${tag} label spacing`).toBeCloseTo(21.875 * scale, 1);
      if (orientation === 'horizontal') {
        expect(Math.abs(info.firstLine.x1 - (56 + 2625)), `${tag} end x1`).toBeLessThan(0.01);
        expect(Math.abs(info.firstLine.x2 - (56 + 2625 + 6)), `${tag} end x2`).toBeLessThan(0.01);
        expect(Math.abs(info.firstLine.y1 - (80 + 192 * scale)), `${tag} end y1`).toBeLessThan(0.01);
      } else {
        expect(Math.abs(info.firstLine.y1 - (48 + 2625)), `${tag} end y1`).toBeLessThan(0.01);
        expect(Math.abs(info.firstLine.y2 - (48 + 2625 + 6)), `${tag} end y2`).toBeLessThan(0.01);
        expect(Math.abs(info.firstLine.x1 - (32 + 192 * scale)), `${tag} end x1`).toBeLessThan(0.01);
      }
      if (orientation === 'horizontal' && scale === 0.5) {
        expect(info.spacing).toBeCloseTo(10.9375, 3);
      }

      const overlaps = await measureOverlaps(page, '#graph', false);
      expect(overlaps.missing, tag).toBeFalsy();
      expect(overlaps.overlaps, `${tag} overlaps`).toEqual([]);
      expect(overlaps.clipped, `${tag} clipped`).toEqual([]);
      const margins = await conditionMargins(page, '#graph', false, 12);
      expect(margins.missing, `${tag} condition`).toBeFalsy();
      expect(margins.left, `${tag} condition left margin`).toBeGreaterThanOrEqual(12 - 0.5);
      expect(margins.right, `${tag} condition right margin`).toBeGreaterThanOrEqual(12 - 0.5);
      expect(margins.textWidth, `${tag} condition width`).toBeLessThanOrEqual(
        margins.available! + 0.01,
      );
    }

    await expect
      .poll(async () => Number(await page.locator('#export-graph').getAttribute('width')))
      .toBe(orientation === 'horizontal' ? 2709 : 448);
    const exportedInfo = await page.evaluate((o) => {
      const svg = document.getElementById('export-graph') as unknown as SVGSVGElement;
      const lines = Array.from(svg.querySelectorAll('line[data-end-tick="true"]')).map((l) => ({
        x1: Number(l.getAttribute('x1')),
        y1: Number(l.getAttribute('y1')),
        x2: Number(l.getAttribute('x2')),
        y2: Number(l.getAttribute('y2')),
      }));
      const labels = Array.from(svg.querySelectorAll('[data-end-label="true"]')).map((el) => ({
        text: (el.textContent ?? '').trim(),
        x: Number(el.getAttribute('x')),
        y: Number(el.getAttribute('y')),
      }));
      const sorted = labels.slice().sort((a, b) => (o === 'horizontal' ? a.y - b.y : a.x - b.x));
      const textEls = Array.from(svg.querySelectorAll('text'));
      const texts = textEls.map((t) => (t.textContent ?? '').trim());
      const conditionEl = textEls.find((t) =>
        (t.textContent ?? '').includes('F=8.0'),
      );
      return {
        width: Number(svg.getAttribute('width')),
        height: Number(svg.getAttribute('height')),
        lineCount: lines.length,
        firstLine: lines[0],
        labelCount: labels.length,
        labelTexts: sorted.map((l) => l.text),
        spacing:
          sorted.length > 1
            ? o === 'horizontal'
              ? sorted[1].y - sorted[0].y
              : sorted[1].x - sorted[0].x
            : null,
        polygonCount: svg.querySelectorAll('polygon').length,
        hasPlus8: texts.includes('+8'),
        hasMinus8: texts.includes('-8'),
        conditionFontSize: conditionEl
          ? Number(conditionEl.getAttribute('font-size'))
          : 0,
      };
    }, orientation);
    expect(exportedInfo.width, `${orientation} export width`).toBe(
      orientation === 'horizontal' ? 2709 : 448,
    );
    expect(exportedInfo.height, `${orientation} export height`).toBe(
      orientation === 'horizontal' ? 496 : 2701,
    );
    expect(exportedInfo.lineCount, `${orientation} export end lines`).toBe(15);
    expect(exportedInfo.labelCount, `${orientation} export end labels`).toBe(15);
    expect(exportedInfo.labelTexts, `${orientation} export labels`).toEqual(digitSequence);
    expect(exportedInfo.spacing, `${orientation} export spacing`).toBeCloseTo(21.875, 2);
    expect(exportedInfo.polygonCount, `${orientation} export markers`).toBe(40);
    expect(exportedInfo.hasPlus8 || exportedInfo.hasMinus8, `${orientation} export ±8`).toBe(false);
    expect(exportedInfo.conditionFontSize, `${orientation} export condition font`).toBe(13);
    if (orientation === 'horizontal') {
      expect(Math.abs(exportedInfo.firstLine.x1 - 2681)).toBeLessThan(0.01);
      expect(Math.abs(exportedInfo.firstLine.y1 - 272)).toBeLessThan(0.01);
    } else {
      expect(Math.abs(exportedInfo.firstLine.y1 - 2673)).toBeLessThan(0.01);
      expect(Math.abs(exportedInfo.firstLine.x1 - 224)).toBeLessThan(0.01);
    }
    const exportedOverlaps = await measureOverlaps(page, '#export-graph', true);
    expect(exportedOverlaps.missing, `${orientation} export`).toBeFalsy();
    expect(exportedOverlaps.overlaps, `${orientation} export overlaps`).toEqual([]);
    expect(exportedOverlaps.clipped, `${orientation} export clipped`).toEqual([]);
    const exportMargins = await conditionMargins(page, '#export-graph', true, 12);
    expect(exportMargins.missing, `${orientation} export condition`).toBeFalsy();
    expect(exportMargins.left, `${orientation} export condition left margin`).toBeGreaterThanOrEqual(
      12 - 0.5,
    );
    expect(
      exportMargins.right,
      `${orientation} export condition right margin`,
    ).toBeGreaterThanOrEqual(12 - 0.5);
    expect(exportMargins.textWidth, `${orientation} export condition width`).toBeLessThanOrEqual(
      exportMargins.available! + 0.01,
    );

    await page.emulateMedia({ media: 'print' });
    await expect(page.locator('#print-graph')).toBeVisible();
    const printInfo = await page.evaluate((o) => {
      const svg = document.getElementById('print-graph') as unknown as SVGSVGElement;
      const lines = Array.from(svg.querySelectorAll('line[data-end-tick="true"]')).map((l) => ({
        x1: Number(l.getAttribute('x1')),
        y1: Number(l.getAttribute('y1')),
        x2: Number(l.getAttribute('x2')),
        y2: Number(l.getAttribute('y2')),
      }));
      const labels = Array.from(svg.querySelectorAll('[data-end-label="true"]'));
      const texts = Array.from(svg.querySelectorAll('[data-print-kind="side"]')).map((t) =>
        (t.textContent ?? '').trim(),
      );
      const conditionEl = svg.querySelector('[data-print-kind="condition"]');
      return {
        width: svg.getAttribute('width'),
        height: svg.getAttribute('height'),
        lineCount: lines.length,
        firstLine: lines[0],
        spacing: o === 'horizontal' ? Math.abs(lines[1].y1 - lines[0].y1) : Math.abs(lines[1].x1 - lines[0].x1),
        labelCount: labels.length,
        polygonCount: svg.querySelectorAll('polygon').length,
        sideHas8: texts.includes('+8') || texts.includes('-8'),
        sideHas9: texts.includes('+9') && texts.includes('-9'),
        conditionFontSize: conditionEl
          ? Number(conditionEl.getAttribute('font-size'))
          : 0,
      };
    }, orientation);
    expect(printInfo.lineCount, `${orientation} print end lines`).toBe(15);
    expect(printInfo.labelCount, `${orientation} print end labels`).toBe(15);
    expect(printInfo.polygonCount, `${orientation} print markers`).toBe(40);
    expect(printInfo.sideHas8, `${orientation} print ±8`).toBe(false);
    expect(printInfo.sideHas9, `${orientation} print ±9`).toBe(true);
    const basePrintConditionFont = (8.5 * 25.4) / 72;
    if (orientation === 'horizontal') {
      expect(printInfo.conditionFontSize, 'horizontal print condition font').toBeCloseTo(
        basePrintConditionFont,
        4,
      );
      expect(printInfo.width).toBe('277mm');
      expect(Math.abs(printInfo.firstLine.x1 - 268)).toBeLessThan(0.01);
      expect(Math.abs(printInfo.firstLine.x2 - 269.8)).toBeLessThan(0.01);
      expect(printInfo.spacing, 'horizontal print spacing').toBeCloseTo(
        21.875 * (256 / 2625),
        3,
      );
    } else {
      expect(printInfo.conditionFontSize, 'vertical print condition font').toBeLessThan(
        basePrintConditionFont,
      );
      expect(printInfo.height).toBe('270mm');
      expect(Math.abs(printInfo.firstLine.y1 - 260)).toBeLessThan(0.01);
      expect(Math.abs(printInfo.firstLine.y2 - 261.8)).toBeLessThan(0.01);
      expect(printInfo.spacing, 'vertical print spacing').toBeCloseTo(
        21.875 * (246 / 2625),
        3,
      );
    }
    const printedOverlaps = await measureOverlaps(page, '#print-graph', false);
    expect(printedOverlaps.missing, `${orientation} print`).toBeFalsy();
    expect(printedOverlaps.overlaps, `${orientation} print overlaps`).toEqual([]);
    expect(printedOverlaps.clipped, `${orientation} print clipped`).toEqual([]);
    const printMargins = await conditionMargins(page, '#print-graph', false, 1.5);
    expect(printMargins.missing, `${orientation} print condition`).toBeFalsy();
    const printMarginPx = printMargins.margin!;
    expect(printMargins.left, `${orientation} print condition left margin`).toBeGreaterThanOrEqual(
      printMarginPx - 0.5,
    );
    expect(printMargins.right, `${orientation} print condition right margin`).toBeGreaterThanOrEqual(
      printMarginPx - 0.5,
    );
    expect(printMargins.textWidth, `${orientation} print condition width`).toBeLessThanOrEqual(
      printMargins.available! + 0.01,
    );
    await page.emulateMedia({ media: 'screen' });
  }

  await page.getByLabel('横', { exact: true }).check();
  await page.getByLabel('100', { exact: true }).check();
  await expect
    .poll(async () => page.locator('#graph g[transform]').first().getAttribute('transform'))
    .toBe(transformFor('horizontal', 1));
  const png = await savePngBytes(page, 'seven-on.png');
  expect(png.readUInt32BE(16), 'PNG width').toBe(2709);
  expect(png.readUInt32BE(20), 'PNG height').toBe(496);
});

test('7振動で表示のまま生データを保存すると元のファイルと一致する', async ({ page }) => {
  await installFakeSerial(page);
  await openApp(page);
  await connectAndArm(page);
  const original = readFileSync(capture('05-f7-as-f8.bin'));
  for (let offset = 0; offset < original.length; offset += 20000) {
    await fakeSerial(page, 'sendBytes', Array.from(original.subarray(offset, offset + 20000)));
  }
  await expect(page.locator('#finish-notice')).toBeVisible({ timeout: 20_000 });
  await expect(page.locator('#point-count')).toHaveText('3,000 / 3,000 打点');

  const checkbox = page.getByLabel('7振動で表示', { exact: true });
  await expect(checkbox).toBeVisible();
  await checkbox.check();
  await expect(page.locator('#phase-detail')).toContainText('→ 7振動で再計算');

  await page.locator('#raw-data summary').click();
  const downloadPromise = page.waitForEvent('download');
  await page.locator('#raw-data').getByRole('button', { name: '保存', exact: true }).click();
  const download = await downloadPromise;
  const path = await download.path();
  expect(path).not.toBeNull();
  expect(readFileSync(path!).equals(original)).toBe(true);
});

test('7振動で表示のまま別のファイルを再生すると新しい測定になり、F=5.0でも外れて使える', async ({
  page,
}) => {
  await openApp(page);
  await replay(page, capture('05-f7-as-f8.bin'));
  const checkbox = page.getByLabel('7振動で表示', { exact: true });
  await checkbox.check();
  await expect(page.locator('#phase-detail')).toContainText('→ 7振動で再計算');

  await page.locator('input[type="file"]').setInputFiles(capture('04-auto-stop.bin'));
  await expect(page.locator('#point-count')).toHaveText('2,992 / 3,000 打点', {
    timeout: 20_000,
  });
  await expect(page.locator('#phase-detail')).toContainText('F=5.0');
  await expect(page.locator('#phase-detail')).not.toContainText('7振動で再計算');
  await expect(checkbox).toBeVisible();
  await expect(checkbox).toBeEnabled();
  await expect(checkbox).not.toBeChecked();

  const before = await page.locator('#graph').evaluate((el) => el.outerHTML);
  await checkbox.click();
  await expect(page.locator('#notice')).toContainText(
    '7振動の並びが見つかりませんでした。元のグラフを表示しています。',
  );
  await expect(checkbox).not.toBeChecked();
  await expect
    .poll(async () => await page.locator('#graph').evaluate((el) => el.outerHTML))
    .toBe(before);
});

test('7振動で表示は起動直後は見えて無効、02-early-stop.binの再生後は有効になる', async ({
  page,
}) => {
  await openApp(page);
  const checkbox = page.getByLabel('7振動で表示', { exact: true });
  await expect(checkbox).toBeVisible();
  await expect(checkbox).toBeDisabled();

  await replay(page, capture('02-early-stop.bin'));
  await expect(page.locator('#point-count')).toHaveText('336 / 3,000 打点');
  await expect(checkbox).toBeVisible();
  await expect(checkbox).toBeEnabled();
  await expect(checkbox).not.toBeChecked();
});

test('再生中（Measuring）は7振動で表示が無効になる', async ({ page }) => {
  await openApp(page);
  await page.locator('input[type="file"]').setInputFiles(capture('05-f7-as-f8.bin'));
  const checkbox = page.getByLabel('7振動で表示', { exact: true });
  await expect(page.locator('#phase-detail')).toContainText('3,000打点で自動的に終わります。');
  await expect(checkbox).toBeDisabled();
  await expect(page.locator('#finish-notice')).toBeVisible({ timeout: 20_000 });
  await expect(checkbox).toBeEnabled();
});

test('3回分の連結ファイルを再生し、前の測定と次の測定で切り替えられる', async ({ page }) => {
  await openApp(page);
  await page.locator('input[type="file"]').setInputFiles({
    name: 'three-measurements.bin',
    mimeType: 'application/octet-stream',
    buffer: damagedConcatenatedReplay(),
  });
  const position = page.locator('#replay-position');
  const prev = page.getByRole('button', { name: '前の測定', exact: true });
  const next = page.getByRole('button', { name: '次の測定', exact: true });
  await expect(position).toHaveText('3回中3回目', { timeout: 20_000 });
  await expect(page.locator('#finish-notice')).toBeVisible({ timeout: 20_000 });
  await expect(page.locator('#point-count')).toHaveText('3,000 / 3,000 打点');
  await expect(prev).toBeEnabled();
  await expect(next).toBeDisabled();

  await prev.click();
  await expect(position).toHaveText('3回中2回目');
  await expect(page.locator('#finish-notice')).toBeVisible({ timeout: 20_000 });
  await expect(page.locator('#point-count')).toHaveText('336 / 3,000 打点');
  await expect(page.locator('#phase-detail')).toContainText('F=5.0');
  await expect(prev).toBeEnabled();
  await expect(next).toBeEnabled();

  await prev.click();
  await expect(position).toHaveText('3回中1回目');
  await expect(page.locator('#finish-notice')).toBeVisible({ timeout: 20_000 });
  await expect(page.locator('#point-count')).toHaveText('3,000 / 3,000 打点');
  await expect(page.locator('#phase-status')).toHaveText('測定が終わりました');
  await expect(page.locator('#phase-detail')).toContainText('F=8.0');
  await expect(page.locator('#warnings')).toContainText(
    '行の先頭が乱れていましたが、続けて読み取りました。 ×135',
  );
  await expect(prev).toBeDisabled();
  await expect(next).toBeEnabled();

  const sevenBeat = page.getByLabel('7振動で表示', { exact: true });
  await expect(sevenBeat).toBeEnabled();
  await sevenBeat.check();
  await expect(page.locator('#phase-detail')).toContainText('→ 7振動で再計算');

  await next.click();
  await expect(position).toHaveText('3回中2回目');
  await expect(page.locator('#finish-notice')).toBeVisible({ timeout: 20_000 });
  await expect(page.locator('#phase-detail')).toContainText('F=5.0');
  await expect(sevenBeat).not.toBeChecked();
  await expect(page.locator('#phase-detail')).not.toContainText('→ 7振動で再計算');
});

test('28回分を連結したファイルでも最後の測定が20秒以内に出る', async ({ page }) => {
  await openApp(page);
  const one = readFileSync(capture('05-f7-as-f8.bin'));
  const buffer = Buffer.concat(Array.from({ length: 28 }, () => one));
  expect(buffer.length).toBeLessThanOrEqual(4194304);
  const started = Date.now();
  await page.locator('input[type="file"]').setInputFiles({
    name: 'many-measurements.bin',
    mimeType: 'application/octet-stream',
    buffer,
  });
  await expect(page.locator('#replay-position')).toHaveText('28回中28回目', { timeout: 20_000 });
  expect(Date.now() - started).toBeLessThan(20_000);
});

