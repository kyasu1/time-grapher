// 取扱説明書の画面画像と PDF を作る。
// 使い方: npm run manual（web フォルダで実行）
//
// 画像は実際のアプリを Playwright で動かして撮る。シリアルポートは模擬し、
// 実機の記録 tests/fixtures/captures/04-auto-stop.bin を流す。
// この記録は先頭の行が欠けていて、そのままでは「途中で終了しました」になる。
// 正常終了の画面を撮るため、撮影用のストリームでは欠けた先頭行を空白行として
// 補っている。元の記録ファイルは変更しない。
import { chromium } from '@playwright/test';
import { build, preview } from 'vite';
import { mkdirSync, readFileSync, readdirSync, rmSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const scriptDir = dirname(fileURLToPath(import.meta.url));
const webDir = resolve(scriptDir, '..');
const repoDir = resolve(webDir, '..');
const manualDir = join(repoDir, 'docs/manual');
const imagesDir = join(manualDir, 'images');
const pdfPath = join(manualDir, 'time-grapher-manual.pdf');
const htmlPath = join(manualDir, 'index.html');
const capturePath = join(webDir, 'tests/fixtures/captures/04-auto-stop.bin');
const srcDir = join(webDir, 'src');

const ROW_HEADER = [0x1d, 0x2a, 0x30, 0x01];
const ROW_TRAILER = [0x1d, 0x2f, 0x00];
const BETWEEN = Buffer.from([0x1b, 0x40]);

function parseCaptureRows(capture) {
  const rows = [];
  let lastEnd = 0;
  for (let i = 0; i < capture.length - 4; i++) {
    if (
      capture[i] === ROW_HEADER[0] &&
      capture[i + 1] === ROW_HEADER[1] &&
      capture[i + 2] === ROW_HEADER[2] &&
      capture[i + 3] === ROW_HEADER[3]
    ) {
      const end = i + 4 + 384 + 3;
      if (
        end <= capture.length &&
        capture[end - 3] === ROW_TRAILER[0] &&
        capture[end - 2] === ROW_TRAILER[1] &&
        capture[end - 1] === ROW_TRAILER[2]
      ) {
        rows.push(capture.subarray(i, end));
        lastEnd = end;
        i = end - 1;
      }
    }
  }
  if (rows.length !== 374) {
    throw new Error(`04-auto-stop.bin の行数が想定と違います: ${rows.length}`);
  }
  return { rows, endBytes: capture.subarray(lastEnd) };
}

function joinRows(rows) {
  const parts = [];
  rows.forEach((row, index) => {
    if (index > 0) parts.push(BETWEEN);
    parts.push(row);
  });
  return Buffer.concat(parts);
}

function buildStreams() {
  const capture = readFileSync(capturePath);
  const { rows, endBytes } = parseCaptureRows(capture);
  // 欠けた先頭行を空白行として補う（元ファイルは変更しない）。
  const blankRow = Buffer.from([...ROW_HEADER, ...Array(384).fill(0), ...ROW_TRAILER]);
  const completedRows = [blankRow, ...rows];
  const completedStream = Buffer.concat([joinRows(completedRows), endBytes]);
  const measuringRows = completedRows.slice(0, 156);
  return { completedRows, completedStream, measuringRows };
}

function installFakeSerial(page) {
  return page.addInitScript(() => {
    const state = {
      holdRequest: false,
      holdClose: false,
      pendingRequest: null,
      pendingClose: null,
      currentPort: null,
    };
    const makePort = () => {
      let controller = null;
      const stream = new ReadableStream({
        start(c) {
          controller = c;
        },
      });
      const port = {
        readable: stream,
        open: async () => {},
        close: async () => {
          if (state.holdClose) {
            await new Promise((resolve) => {
              state.pendingClose = resolve;
            });
          }
        },
        setSignals: async () => {},
        forget: async () => {},
        ondisconnect: null,
        _enqueueBytes(bytes) {
          controller?.enqueue(bytes);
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
          return new Promise((resolve, reject) => {
            state.pendingRequest = { resolve, reject };
          });
        }
        return Promise.resolve(makePort());
      },
      addEventListener() {},
      removeEventListener() {},
    };
    Object.defineProperty(navigator, 'serial', { value: fake, configurable: true });
    window.__fakeSerial = {
      setHoldRequest(value) {
        state.holdRequest = value;
      },
      resolveRequest() {
        const pending = state.pendingRequest;
        state.pendingRequest = null;
        pending?.resolve(makePort());
      },
      setHoldClose(value) {
        state.holdClose = value;
      },
      resolveClose() {
        const resolve = state.pendingClose;
        state.pendingClose = null;
        resolve?.();
      },
      sendBytesBase64(base64) {
        const binary = atob(base64);
        const bytes = new Uint8Array(binary.length);
        for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
        state.currentPort?._enqueueBytes(bytes);
      },
      losePort() {
        state.currentPort?._lost();
      },
    };
  });
}

function disableSerial(page) {
  return page.addInitScript(() => {
    try {
      delete Navigator.prototype.serial;
    } catch {
      /* ignore */
    }
    try {
      delete navigator.serial;
    } catch {
      /* ignore */
    }
  });
}

async function poll(check, label, timeout = 20000) {
  const start = Date.now();
  for (;;) {
    if (await check()) return;
    if (Date.now() - start > timeout) {
      throw new Error(`待機がタイムアウトしました: ${label}`);
    }
    await new Promise((resolve) => setTimeout(resolve, 40));
  }
}

async function textIs(page, selector, expected) {
  const text = await page.locator(selector).first().textContent();
  return (text ?? '').trim() === expected;
}

async function waitText(page, selector, expected) {
  try {
    await poll(() => textIs(page, selector, expected), `${selector} = ${expected}`);
  } catch (error) {
    const actual = await page.locator(selector).first().textContent().catch(() => null);
    throw new Error(`${error.message}（実際: ${JSON.stringify(actual)}）`);
  }
}

async function fakeSerial(page, method, arg) {
  await page.evaluate(
    ({ method, arg }) => {
      window.__fakeSerial[method](arg);
    },
    { method, arg },
  );
}

async function sendBytes(page, bytes) {
  await fakeSerial(page, 'sendBytesBase64', Buffer.from(bytes).toString('base64'));
}

async function newPage(browser, baseUrl, options = {}) {
  const {
    width = 1440,
    height = 1000,
    serial = true,
    clock = true,
    settings = { connectionSource: 'usb' },
    https = false,
    url = null,
  } = options;
  const context = await browser.newContext({
    viewport: { width, height },
    deviceScaleFactor: 2,
    timezoneId: 'Asia/Tokyo',
    locale: 'ja-JP',
    reducedMotion: 'reduce',
  });
  const page = await context.newPage();
  if (https) {
    await page.route('https://app.test/**', async (route) => {
      const target = new URL(route.request().url());
      const response = await route.fetch({
        url: new URL(`${target.pathname}${target.search}`, baseUrl).href,
      });
      await route.fulfill({ response });
    });
  }
  if (settings !== null) {
    await page.addInitScript((value) => {
      try {
        localStorage.setItem('time-grapher.settings', JSON.stringify(value));
      } catch {
        /* ignore */
      }
    }, settings);
  }
  if (clock) {
    await page.clock.install({ time: new Date('2026-01-01T00:00:00Z') });
  }
  if (serial) {
    await installFakeSerial(page);
  } else {
    await disableSerial(page);
  }
  await page.goto(url ?? baseUrl);
  await page.waitForSelector('h1');
  if (clock) {
    // 読み込み中は時計を進め、そのあと固定して画像を毎回同じにする。
    await page.clock.pauseAt(new Date('2026-01-01T00:00:05Z'));
  }
  await page.addStyleTag({ content: '* { caret-color: transparent !important; }' });
  return { context, page };
}

async function settle(page) {
  // 時計を止めている間も、Elm の描画（requestAnimationFrame）を1回進める。
  await page.clock.runFor(16);
}

async function connect(page) {
  await page.getByRole('button', { name: '接続', exact: true }).click();
  await settle(page);
  await waitText(page, '#connection .conn-label', '接続済み');
}

async function arm(page) {
  await page.getByRole('button', { name: '測定待機', exact: true }).click();
  await settle(page);
  await waitText(page, '#phase-status', 'WT-2000の赤ボタンを押してください');
}

async function streamMeasuring(page, rows) {
  const chunks = [];
  for (let i = 0; i < 155; i += 5) chunks.push(rows.slice(i, i + 5));
  const lastRow = rows[155];
  for (let i = 0; i < chunks.length; i++) {
    if (i > 0) {
      await page.clock.fastForward(8000);
    }
    const bytes = Buffer.concat([
      ...(i > 0 ? [BETWEEN] : []),
      joinRows(chunks[i]),
    ]);
    await sendBytes(page, bytes);
    await settle(page);
    const expected = `${(Math.min((i + 1) * 5, 155) * 8).toLocaleString('en-US')} / 3,000 打点`;
    await waitText(page, '#point-count', expected);
  }
  await page.clock.fastForward(9000);
  await sendBytes(page, Buffer.concat([BETWEEN, lastRow]));
  await settle(page);
  await waitText(page, '#point-count', '1,248 / 3,000 打点');
  await waitText(page, '#elapsed-status', '4:09経過');
  await waitText(page, '#phase-status', '測定しています');
}

async function completeMeasurement(page, completedStream) {
  await connect(page);
  await arm(page);
  await sendBytes(page, completedStream);
  await settle(page);
  await poll(
    async () => (await page.locator('#finish-notice').count()) > 0,
    'finish notice',
  );
  await waitText(page, '#phase-status', '測定が終わりました');
  await waitText(page, '#point-count', '3,000 / 3,000 打点');
  await poll(
    async () => ((await page.locator('#graph').textContent()) ?? '').includes('F=5.0'),
    'condition text',
  );
}

async function setTitle(page, title) {
  await page.locator('#title-input').fill(title);
  await settle(page);
}

async function createRateLine(page) {
  await page.evaluate(() => {
    const scroll = document.getElementById('graph-scroll');
    if (scroll) {
      scroll.scrollLeft = 0;
      scroll.scrollTop = 0;
    }
  });
  const box = await page.locator('#graph-overlay').boundingBox();
  if (!box) throw new Error('graph overlay not found');
  // 横表示・倍率100%: (beat 100, column 176) → (beat 700, column 111) = +13.0 秒/日
  await page.mouse.move(box.x + 56 + 100, box.y + 80 + 176);
  await page.mouse.down();
  await page.mouse.move(box.x + 56 + 700, box.y + 80 + 111, { steps: 8 });
  await page.mouse.up();
  await settle(page);
  await poll(
    async () => (await page.locator('#rate-lines li').count()) === 1,
    'rate line',
  );
  await waitText(page, '#instrument-value', '+13.0');
  await poll(
    async () =>
      (await page.locator('#dial [data-needle]').getAttribute('transform')) ===
      'rotate(26 105 100)',
    'needle angle',
  );
}

async function parkMouse(page) {
  await page.mouse.move(1, 1);
}

async function screenshotElement(page, selector, filename) {
  await parkMouse(page);
  await page.locator(selector).first().screenshot({
    path: join(imagesDir, filename),
    animations: 'disabled',
  });
}

async function screenshotElementContent(page, selector, filename) {
  await parkMouse(page);
  const locator = page.locator(selector).first();
  const box = await locator.boundingBox();
  if (!box) throw new Error(`element not found: ${selector}`);
  const contentBottom = await locator.evaluate((el) => {
    const rect = el.getBoundingClientRect();
    let bottom = rect.top;
    for (const child of el.children) {
      const r = child.getBoundingClientRect();
      if (r.height > 0) bottom = Math.max(bottom, r.bottom);
    }
    return bottom;
  });
  await page.screenshot({
    path: join(imagesDir, filename),
    clip: {
      x: box.x,
      y: box.y,
      width: box.width,
      height: Math.min(box.height, contentBottom - box.y + 8),
    },
    animations: 'disabled',
  });
}

async function screenshotRunBand(page, filename) {
  await parkMouse(page);
  const run = await page.locator('#run').boundingBox();
  const progress = await page.locator('#progress').boundingBox();
  if (!run || !progress) throw new Error('run band not found');
  await page.screenshot({
    path: join(imagesDir, filename),
    clip: {
      x: run.x,
      y: run.y,
      width: run.width,
      height: progress.y + progress.height - run.y,
    },
    animations: 'disabled',
  });
}

async function captureConnectionStates(browser, baseUrl) {
  const { context, page } = await newPage(browser, baseUrl, { width: 1440 });
  await screenshotElement(page, '#connection .conn-state', 'connection-off.png');

  await fakeSerial(page, 'setHoldRequest', true);
  await page.getByRole('button', { name: '接続', exact: true }).click();
  await settle(page);
  await waitText(page, '#connection .conn-label', '接続しています…');
  await screenshotElement(page, '#connection .conn-state', 'connection-connecting.png');

  await fakeSerial(page, 'resolveRequest');
  await fakeSerial(page, 'setHoldRequest', false);
  await settle(page);
  await waitText(page, '#connection .conn-label', '接続済み');
  await screenshotElement(page, '#connection .conn-state', 'connection-connected.png');

  await fakeSerial(page, 'setHoldClose', true);
  await page.getByRole('button', { name: '切断', exact: true }).click();
  await settle(page);
  await waitText(page, '#connection .conn-label', '切断しています…');
  await screenshotElement(page, '#connection .conn-state', 'connection-disconnecting.png');

  await fakeSerial(page, 'resolveClose');
  await fakeSerial(page, 'setHoldClose', false);
  await settle(page);
  await waitText(page, '#connection .conn-label', '未接続');

  await page.getByRole('button', { name: '接続', exact: true }).click();
  await settle(page);
  await waitText(page, '#connection .conn-label', '接続済み');
  await fakeSerial(page, 'losePort');
  await settle(page);
  await waitText(page, '#connection .conn-label', '接続が切れました');
  await screenshotElement(page, '#connection .conn-state', 'connection-lost.png');
  await context.close();

  const unsupported = await newPage(browser, baseUrl, {
    width: 1440,
    serial: false,
    https: true,
    settings: null,
    url: 'https://app.test/',
  });
  await screenshotElement(unsupported.page, '#connection .conn-state', 'connection-unsupported.png');
  await unsupported.context.close();

  const reconnect = await newPage(browser, baseUrl, { width: 900 });
  await connect(reconnect.page);
  await fakeSerial(reconnect.page, 'losePort');
  await settle(reconnect.page);
  await waitText(reconnect.page, '#connection .conn-label', '接続が切れました');
  await screenshotElement(reconnect.page, '#errors', 'reconnect-note.png');
  await reconnect.context.close();
}

async function captureServerConnection(browser, baseUrl) {
  const { context, page } = await newPage(browser, baseUrl, {
    width: 1440,
    settings: null,
  });
  await page.getByRole('button', { name: '接続', exact: true }).click();
  await settle(page);
  await waitText(page, '#connect-dialog-title', '接続先を選んでください');
  await page.locator('input[name="connect-source"][value="server"]').check();
  await settle(page);
  await page.locator('#server-address').fill('timegrapher.local');
  await settle(page);
  await screenshotElement(page, '.connect-dialog-body', 'connect-dialog.png');

  await page.routeWebSocket('ws://timegrapher.local/ws', (ws) => {
    ws.onMessage((message) => {
      let parsed;
      try {
        parsed = JSON.parse(String(message));
      } catch {
        return;
      }
      if (parsed?.type === 'open') {
        ws.send(
          JSON.stringify({
            type: 'hello',
            protocol: 1,
            resume: 'new',
            session: 'manual',
            offset: 0,
            device: 'ready',
            now: 0,
          }),
        );
      }
    });
  });
  await page.locator('#connect-confirm').click();
  await settle(page);
  await waitText(page, '#connection .conn-label', '接続済み');
  await screenshotElement(page, '#connection .conn-state', 'connection-server.png');
  await context.close();
}

async function captureRunBands(browser, baseUrl, completedStream) {
  const idle = await newPage(browser, baseUrl, { width: 1000 });
  await screenshotRunBand(idle.page, 'run-idle.png');
  await idle.context.close();

  const armed = await newPage(browser, baseUrl, { width: 1000 });
  await connect(armed.page);
  await arm(armed.page);
  await screenshotRunBand(armed.page, 'run-armed.png');
  await armed.context.close();

  const measuring = await newPage(browser, baseUrl, { width: 1000 });
  await connect(measuring.page);
  await arm(measuring.page);
  await streamMeasuring(measuring.page, measuringRowsForStream());
  await screenshotRunBand(measuring.page, 'run-measuring.png');
  await measuring.context.close();

  const ended = await newPage(browser, baseUrl, { width: 1000 });
  await completeMeasurement(ended.page, completedStream);
  await screenshotRunBand(ended.page, 'run-ended.png');
  await ended.context.close();
}

let measuringRowsCache = null;
function measuringRowsForStream() {
  if (!measuringRowsCache) {
    measuringRowsCache = buildStreams().measuringRows;
  }
  return measuringRowsCache;
}

async function captureCompletedScreens(browser, baseUrl, completedStream) {
  // 全体図・計器・測定線・印刷見本・設定・生データ用（1440px）
  const { context, page } = await newPage(browser, baseUrl, { width: 1440 });
  await completeMeasurement(page, completedStream);
  await setTitle(page, '時計 A');
  await createRateLine(page);

  await parkMouse(page);
  await page.screenshot({
    path: join(imagesDir, 'overview.png'),
    fullPage: true,
    animations: 'disabled',
  });

  await screenshotElement(page, '#dial', 'dial.png');
  await screenshotElementContent(page, 'aside.lines', 'rate-lines.png');
  await screenshotElementContent(page, '.opts', 'options.png');

  await page.locator('#raw-data summary').click();
  await settle(page);
  // ヘッドレス Chromium のネイティブ file input は英語表示になるため、
  // 撮影時だけ非表示にして、［ファイルを再生］の見出しと案内文まで写す。
  await page.addStyleTag({
    content: '#raw-data input[type="file"] { display: none !important; }',
  });
  await screenshotElement(page, '#raw-data', 'raw-data.png');

  await page.evaluate(() => {
    const scroll = document.getElementById('graph-scroll');
    if (scroll) {
      scroll.scrollLeft = 65;
      scroll.scrollTop = 0;
    }
  });
  const paper = await page.locator('#graph-scroll').boundingBox();
  if (!paper) throw new Error('paper not found');
  await parkMouse(page);
  await page.screenshot({
    path: join(imagesDir, 'graph-rate-line.png'),
    clip: { x: paper.x, y: paper.y + 55, width: 700, height: 441 },
    animations: 'disabled',
  });

  await page.emulateMedia({ media: 'print' });
  await parkMouse(page);
  await page.locator('#print-graph').screenshot({
    path: join(imagesDir, 'print-sample.png'),
    animations: 'disabled',
  });
  await page.emulateMedia({ media: 'screen' });
  await context.close();

  // グラフの読み方用（測定線なし、1440px）
  const graph = await newPage(browser, baseUrl, { width: 1440 });
  await completeMeasurement(graph.page, completedStream);
  await setTitle(graph.page, '時計 A');
  await graph.page.evaluate(() => {
    const scroll = document.getElementById('graph-scroll');
    if (scroll) {
      scroll.scrollLeft = 1520;
      scroll.scrollTop = 0;
    }
  });
  const hPaper = await graph.page.locator('#graph-scroll').boundingBox();
  if (!hPaper) throw new Error('horizontal paper not found');
  await parkMouse(graph.page);
  await graph.page.screenshot({
    path: join(imagesDir, 'graph-horizontal.png'),
    clip: { x: hPaper.x, y: hPaper.y, width: 720, height: 496 },
    animations: 'disabled',
  });

  await graph.page.getByLabel('縦', { exact: true }).check();
  await settle(graph.page);
  await poll(
    async () =>
      ((await graph.page.locator('#graph g[transform]').first().getAttribute('transform')) ?? '').includes(
        '416 48',
      ),
    'vertical graph',
  );
  await graph.page.evaluate(() => {
    const scroll = document.getElementById('graph-scroll');
    if (scroll) {
      scroll.scrollLeft = 0;
      scroll.scrollTop = 348;
    }
  });
  const vPaper = await graph.page.locator('#graph-scroll').boundingBox();
  if (!vPaper) throw new Error('vertical paper not found');
  await parkMouse(graph.page);
  await graph.page.screenshot({
    path: join(imagesDir, 'graph-vertical.png'),
    clip: { x: vPaper.x, y: vPaper.y, width: 448, height: 500 },
    animations: 'disabled',
  });
  await graph.context.close();

  // 保存欄・ツール（1000px）
  const tools = await newPage(browser, baseUrl, { width: 1000 });
  await completeMeasurement(tools.page, completedStream);
  await setTitle(tools.page, '時計 A');
  await tools.page.evaluate(() => document.activeElement?.blur());
  await settle(tools.page);
  await screenshotElement(tools.page, '.tools', 'tools.png');
  await tools.page.locator('header').getByRole('button', { name: '保存', exact: true }).click();
  await settle(tools.page);
  await tools.page.waitForSelector('#save-filename');
  await screenshotElement(tools.page, '.save', 'save-dialog.png');
  await tools.context.close();
}

function checkBracketedUiText() {
  const html = readFileSync(htmlPath, 'utf8');
  const literals = readdirSync(srcDir)
    .filter((name) => name.endsWith('.elm'))
    .flatMap((name) =>
      [...readFileSync(join(srcDir, name), 'utf8').matchAll(/"((?:[^"\\]|\\.)*)"/g)].map(
        (match) => match[1],
      ),
    );
  const matches = [...html.matchAll(/［([^［］]+)］/g)]
    .map((m) => m[1].trim())
    .filter((text) => text.length > 0);
  const missing = [
    ...new Set(matches),
  ].filter((text) => !literals.some((literal) => literal.includes(text)));
  if (missing.length > 0) {
    throw new Error(`原稿の［ ］内の文言がアプリのソースにありません: ${missing.join(' / ')}`);
  }
  return matches.length;
}

async function main() {
  mkdirSync(imagesDir, { recursive: true });
  for (const name of readdirSync(imagesDir)) {
    if (name.endsWith('.png')) rmSync(join(imagesDir, name));
  }

  const { completedStream } = buildStreams();
  measuringRowsCache = buildStreams().measuringRows;

  await build({ root: webDir, logLevel: 'error' });
  const server = await preview({
    root: webDir,
    logLevel: 'error',
    preview: { port: 4174, strictPort: true },
  });
  const baseUrl = server.resolvedUrls?.local?.[0] ?? 'http://localhost:4174/';
  const browser = await chromium.launch();
  try {
    await captureConnectionStates(browser, baseUrl);
    await captureServerConnection(browser, baseUrl);
    await captureRunBands(browser, baseUrl, completedStream);
    await captureCompletedScreens(browser, baseUrl, completedStream);

    const count = checkBracketedUiText();
    console.log(`画面の文言チェック: ${count} 件 OK`);

    const pdfPage = await browser.newPage();
    await pdfPage.goto(new URL('index.html', `file://${manualDir}/`).href);
    await pdfPage.emulateMedia({ media: 'print' });
    await pdfPage.pdf({
      path: pdfPath,
      format: 'A4',
      printBackground: true,
      preferCSSPageSize: true,
      margin: { top: '0', right: '0', bottom: '0', left: '0' },
    });
    await pdfPage.close();

    const imageCount = readdirSync(imagesDir).filter((name) => name.endsWith('.png')).length;
    console.log(`画像 ${imageCount} 枚と PDF を生成しました: ${pdfPath}`);
  } finally {
    await browser.close();
    await server.close();
  }
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
