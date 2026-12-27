import { test, expect, type APIRequestContext, type Page } from '@playwright/test';
import { readFileSync } from 'node:fs';

const CONTROL = 'http://127.0.0.1:8098';
const PI_URL = 'http://timegrapher.test:8099/';

test.describe.configure({ mode: 'serial' });

const capture = (name: string) => `tests/fixtures/captures/${name}`;
const fixture = (name: string) => `tests-ts/fixtures/${name}`;

async function reset(request: APIRequestContext): Promise<void> {
  const res = await request.post(`${CONTROL}/reset`);
  expect(res.ok()).toBe(true);
}

async function control(
  request: APIRequestContext,
  path: string,
  data?: Buffer,
): Promise<void> {
  const res = await request.post(`${CONTROL}${path}`, data ? { data } : undefined);
  expect(res.ok(), `${path}: ${res.status()}`).toBe(true);
}

async function sendBytes(request: APIRequestContext, bytes: Buffer): Promise<void> {
  await control(request, '/send', bytes);
}

test.beforeEach(async ({ request }) => {
  await reset(request);
});

async function openApp(page: Page, url = '/'): Promise<void> {
  await page.goto(url);
  await expect(page.getByRole('heading', { name: 'Time Grapher' })).toBeVisible();
}

async function connectionInfo(page: Page) {
  return await page.evaluate(() => {
    const el = document.getElementById('connection');
    if (!el) return null;
    const sourceEl = el.querySelector('.conn-source');
    const addressEl = el.querySelector('.conn-address');
    const labelEl = el.querySelector('.conn-label');
    const button = el.querySelector('button:not(#change-source)');
    const style = getComputedStyle(el);
    const addressStyle = addressEl ? getComputedStyle(addressEl) : null;
    return {
      source: (sourceEl?.textContent ?? '').trim(),
      address: (addressEl?.textContent ?? '').trim(),
      label: (labelEl?.textContent ?? '').trim(),
      dataSource: el.getAttribute('data-source'),
      dataConnection: el.getAttribute('data-connection'),
      button: button ? (button.textContent ?? '').trim() : null,
      background: style.backgroundColor,
      color: style.color,
      addressColor: addressStyle?.color ?? null,
    };
  });
}

function parseRgb(color: string): [number, number, number] {
  const match = color.match(/rgba?\((\d+),\s*(\d+),\s*(\d+)/);
  if (!match) throw new Error(`unexpected color: ${color}`);
  return [Number(match[1]), Number(match[2]), Number(match[3])];
}

function relativeLuminance(color: string): number {
  const [r, g, b] = parseRgb(color).map((value) => {
    const channel = value / 255;
    return channel <= 0.03928 ? channel / 12.92 : Math.pow((channel + 0.055) / 1.055, 2.4);
  });
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

function contrastRatio(foreground: string, background: string): number {
  const a = relativeLuminance(foreground);
  const b = relativeLuminance(background);
  return (Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05);
}

async function waitForConnection(page: Page, label: string): Promise<void> {
  await expect.poll(async () => (await connectionInfo(page))?.label).toBe(label);
}

function readCapture(path: string): { bytes: Buffer; starts: number[] } {
  const bytes = readFileSync(path);
  const starts: number[] = [];
  for (let i = 0; i < bytes.length - 4; i++) {
    if (
      bytes[i] === 0x1d &&
      bytes[i + 1] === 0x2a &&
      bytes[i + 2] === 0x30 &&
      bytes[i + 3] === 0x01
    ) {
      starts.push(i);
      i += 390;
    }
  }
  return { bytes, starts };
}

async function graphSnapshot(page: Page) {
  return await page.evaluate(() => {
    const rowPaths = Array.from(
      document.querySelectorAll('#graph > g[transform] > g > path'),
    ).map((path) => path.getAttribute('d') ?? '');
    const exportPaths = Array.from(
      document.querySelectorAll('#export-graph > g[transform] > g > path'),
    ).map((path) => path.getAttribute('d') ?? '');
    return {
      rowCount: rowPaths.length,
      exportCount: exportPaths.length,
      exportPaths,
    };
  });
}

async function replayFile(page: Page, file: string): Promise<void> {
  await page.locator('input[type="file"]').setInputFiles(file);
  await expect(page.locator('#graph')).toBeVisible();
  await expect(page.locator('#finish-notice')).toBeVisible({ timeout: 20_000 });
}

async function saveWithName(page: Page, name: string): Promise<string> {
  await page.locator('header').getByRole('button', { name: '保存', exact: true }).click();
  await expect(page.locator('#save-filename')).toBeVisible();
  await page.locator('#save-filename').fill(name);
  const downloadPromise = page.waitForEvent('download');
  await page.getByRole('button', { name: 'ダウンロード', exact: true }).click();
  const download = await downloadPromise;
  return download.suggestedFilename();
}

test('サーバー接続の表示は、すべての状態でアドレスのコントラスト比が4.5以上', async ({
  page,
  request,
}) => {
  await openApp(page, PI_URL);
  const seen = new Set<string>();
  const check = async () => {
    const info = await connectionInfo(page);
    expect(info?.address).toBe('timegrapher.test:8099');
    expect(info?.addressColor).toBe(info?.color);
    expect(contrastRatio(info!.addressColor!, info!.background!)).toBeGreaterThanOrEqual(4.5);
    seen.add(info!.dataConnection!);
  };

  await check();
  await page.getByRole('button', { name: '接続', exact: true }).click();
  await waitForConnection(page, '接続済み');
  await check();

  await control(request, '/refuse?on=1');
  await control(request, '/drop');
  await waitForConnection(page, '再接続しています…');
  await check();
  await control(request, '/refuse?on=0');
  await waitForConnection(page, '接続済み');

  await control(request, '/unplug');
  await expect(page.locator('#errors')).toContainText(
    '機器との接続が切れました。ケーブルを確認してください。',
  );
  await expect.poll(async () => (await connectionInfo(page))?.dataConnection).toBe('lost');
  await check();

  expect([...seen].sort()).toEqual(['busy', 'lost', 'off', 'on']);
});

test('待機して離席しても、再接続後に測定が完了し、再生と同じグラフになる', async ({
  page,
  request,
}) => {
  await openApp(page, PI_URL);
  const initial = await connectionInfo(page);
  expect(initial).toMatchObject({
    source: 'サーバー',
    address: 'timegrapher.test:8099',
    label: '未接続',
    dataSource: 'server',
    dataConnection: 'off',
  });
  await expect(page.locator('#connect-dialog')).toHaveCount(0);

  await page.getByRole('button', { name: '測定待機', exact: true }).click();
  await expect(page.locator('#connect-dialog')).toHaveCount(0);
  await waitForConnection(page, '接続済み');
  await expect(page.locator('#phase-status')).toHaveText('WT-2000の赤ボタンを押してください');

  await control(request, '/refuse?on=1');
  await control(request, '/drop');
  await waitForConnection(page, '再接続しています…');

  await sendBytes(request, readFileSync(capture('04-auto-stop.bin')));
  await control(request, '/refuse?on=0');

  await waitForConnection(page, '接続済み');
  await expect(page.locator('#finish-notice')).toBeVisible({ timeout: 20_000 });
  await expect(page.locator('#point-count')).toHaveText('2,992 / 3,000 打点');
  const measured = await graphSnapshot(page);
  expect(measured.rowCount).toBe(374);
  expect(measured.exportCount).toBe(374);

  await page.getByRole('button', { name: '切断', exact: true }).click();
  await waitForConnection(page, '未接続');

  await replayFile(page, capture('04-auto-stop.bin'));
  await expect(page.locator('#point-count')).toHaveText('2,992 / 3,000 打点');
  const replayed = await graphSnapshot(page);
  expect(replayed.rowCount).toBe(measured.rowCount);
  expect(replayed.exportCount).toBe(measured.exportCount);
  expect(replayed.exportPaths).toEqual(measured.exportPaths);
});

test('測定の途中で3回切断しても、行数が同じ', async ({ page, request }) => {
  await openApp(page, PI_URL);
  await page.getByRole('button', { name: '測定待機', exact: true }).click();
  await waitForConnection(page, '接続済み');
  await expect(page.locator('#phase-status')).toHaveText('WT-2000の赤ボタンを押してください');

  const { bytes, starts } = readCapture(capture('04-auto-stop.bin'));
  const chunks = [
    bytes.subarray(starts[0], starts[100]),
    bytes.subarray(starts[100], starts[200]),
    bytes.subarray(starts[200], starts[300]),
    bytes.subarray(starts[300]),
  ];

  const counts = ['800', '1,600', '2,400'];
  await sendBytes(request, chunks[0]);
  await expect(page.locator('#point-count')).toHaveText('800 / 3,000 打点');
  await expect(page.locator('#phase-status')).toHaveText('測定しています');

  for (let i = 1; i < chunks.length; i++) {
    await control(request, '/drop');
    await waitForConnection(page, '再接続しています…');
    await waitForConnection(page, '接続済み');
    await sendBytes(request, chunks[i]);
    if (i < chunks.length - 1) {
      await expect(page.locator('#point-count')).toHaveText(
        `${counts[i]} / 3,000 打点`,
      );
    }
  }

  await expect(page.locator('#finish-notice')).toBeVisible({ timeout: 20_000 });
  await expect(page.locator('#point-count')).toHaveText('2,992 / 3,000 打点');
  const snapshot = await graphSnapshot(page);
  expect(snapshot.rowCount).toBe(starts.length);
  expect(snapshot.exportCount).toBe(starts.length);
});

test('測定中に /reset すると、描いた行を残して pi-gap を表示する', async ({ page, request }) => {
  await openApp(page, PI_URL);
  await page.getByRole('button', { name: '測定待機', exact: true }).click();
  await waitForConnection(page, '接続済み');
  await expect(page.locator('#phase-status')).toHaveText('WT-2000の赤ボタンを押してください');

  const { bytes, starts } = readCapture(capture('04-auto-stop.bin'));
  await sendBytes(request, bytes.subarray(starts[0], starts[12]));
  await expect(page.locator('#point-count')).toHaveText('96 / 3,000 打点');
  await expect(page.locator('#phase-status')).toHaveText('測定しています');

  await reset(request);
  await expect(page.locator('#errors')).toContainText(
    '切断中のデータの一部を受け取れなかったため、続きから再開できませんでした。測定をやり直してください。',
    { timeout: 15_000 },
  );
  await expect(page.locator('#phase-status')).toHaveText('切断により中断しました');
  await expect(page.locator('#point-count')).toHaveText('96 / 3,000 打点');
  await expect(page.locator('#graph')).toBeVisible();
  await expect(page.locator('#reconnect')).toBeVisible();
});

test('ケーブルを抜くと port-lost、/plug の後に［再接続］でつながる', async ({ page, request }) => {
  await openApp(page, PI_URL);
  await page.getByRole('button', { name: '接続', exact: true }).click();
  await waitForConnection(page, '接続済み');

  await control(request, '/unplug');
  await expect(page.locator('#errors')).toContainText(
    '機器との接続が切れました。ケーブルを確認してください。',
  );
  await expect(page.locator('#reconnect')).toBeVisible();

  await control(request, '/plug');
  await page.waitForTimeout(2500);
  await page.locator('#reconnect').click();
  await waitForConnection(page, '接続済み');
  await expect(page.locator('#errors')).toHaveCount(0);
  const info = await connectionInfo(page);
  expect(info).toMatchObject({
    source: 'サーバー',
    address: 'timegrapher.test:8099',
    label: '接続済み',
  });
});

test('Piから開いた画面では、初回も選択画面が出ず、コピーが無効で、保存できる', async ({
  page,
}) => {
  await openApp(page, PI_URL);
  const initial = await connectionInfo(page);
  expect(initial).toMatchObject({
    source: 'サーバー',
    address: 'timegrapher.test:8099',
    label: '未接続',
    dataSource: 'server',
  });
  await expect(page.locator('#connect-dialog')).toHaveCount(0);

  await page.getByRole('button', { name: '接続', exact: true }).click();
  await expect(page.locator('#connect-dialog')).toHaveCount(0);
  await waitForConnection(page, '接続済み');
  await expect(page.locator('#connect-dialog')).toHaveCount(0);

  await page.getByRole('button', { name: '切断', exact: true }).click();
  await waitForConnection(page, '未接続');

  const copy = page.getByRole('button', { name: 'コピー', exact: true });
  await expect(copy).toBeDisabled();
  await expect(copy).toHaveAttribute(
    'title',
    'HTTP接続ではコピーを使えません。［保存］をお使いください。',
  );
  await expect(copy).toHaveAttribute('aria-describedby', 'copy-note');
  await expect(page.locator('#copy-note')).toHaveCount(0);

  await replayFile(page, fixture('rate0.bin'));
  await expect(copy).toBeDisabled();
  await expect(copy).toHaveAttribute(
    'title',
    'HTTP接続ではコピーを使えません。［保存］をお使いください。',
  );
  await expect(copy).toHaveAttribute('aria-describedby', 'copy-note');
  await expect(page.locator('#copy-note')).toHaveText(
    'HTTP接続ではコピーを使えません。［保存］をお使いください。',
  );
  expect(await saveWithName(page, 'pi-save.png')).toBe('pi-save.png');
});

test('localhost:5173 からサーバーを選んで測定でき、再読み込み後は自動でつながり、コピーが有効', async ({
  page,
  request,
}) => {
  await openApp(page);
  await page.getByRole('button', { name: '測定待機', exact: true }).click();
  await expect(page.locator('#connect-dialog')).toBeVisible();
  await page.locator('input[name="connect-source"][value="server"]').check();
  await page.locator('#server-address').fill('127.0.0.1:8099');
  await expect(page.locator('#connect-confirm')).toHaveText('接続して待機');
  await page.locator('#connect-confirm').click();
  await expect(page.locator('#connect-dialog')).toHaveCount(0);
  await waitForConnection(page, '接続済み');
  await expect(page.locator('#phase-status')).toHaveText('WT-2000の赤ボタンを押してください');

  await sendBytes(request, readFileSync(capture('04-auto-stop.bin')));
  await expect(page.locator('#finish-notice')).toBeVisible({ timeout: 20_000 });
  await expect(page.locator('#point-count')).toHaveText('2,992 / 3,000 打点');

  await page.reload();
  await expect(page.getByRole('heading', { name: 'Time Grapher' })).toBeVisible();
  await waitForConnection(page, '接続済み');
  const info = await connectionInfo(page);
  expect(info).toMatchObject({
    source: 'サーバー',
    address: '127.0.0.1:8099',
    label: '接続済み',
    dataSource: 'server',
  });
  await expect(page.locator('#connect-dialog')).toHaveCount(0);

  await page.getByRole('button', { name: '切断', exact: true }).click();
  await waitForConnection(page, '未接続');
  await replayFile(page, fixture('rate0.bin'));
  await expect(page.getByRole('button', { name: 'コピー', exact: true })).toBeEnabled();
  await expect(page.locator('#copy-note')).toHaveCount(0);
});

test('つながらないアドレスでは pi-unreachable と［接続先を変更］が出る', async ({
  page,
}) => {
  await openApp(page);
  await page.getByRole('button', { name: '接続', exact: true }).click();
  await expect(page.locator('#connect-dialog')).toBeVisible();
  await page.locator('input[name="connect-source"][value="server"]').check();
  await page.locator('#server-address').fill('127.0.0.1:6553');
  await page.locator('#connect-confirm').click();

  await expect(page.locator('#errors')).toContainText(
    'サーバーに接続できません。アドレスと、Raspberry Piの電源、ネットワークを確認してください。',
    { timeout: 15_000 },
  );
  await expect(page.locator('#change-source-error')).toBeVisible();
  const info = await connectionInfo(page);
  expect(info).toMatchObject({
    source: 'サーバー',
    address: '127.0.0.1:6553',
    label: '未接続',
  });

  await page.locator('#change-source-error').click();
  await expect(page.locator('#connect-dialog')).toBeVisible();
  await expect(page.locator('input[name="connect-source"][value="server"]')).toBeChecked();
  await expect(page.locator('#server-address')).toHaveValue('127.0.0.1:6553');
});

test('直前の測定を取り戻すと、完了した測定のグラフと測定条件が戻る', async ({ page, request }) => {
  await openApp(page, PI_URL);
  await page.getByRole('button', { name: '測定待機', exact: true }).click();
  await waitForConnection(page, '接続済み');
  await expect(page.locator('#phase-status')).toHaveText('WT-2000の赤ボタンを押してください');

  await sendBytes(request, readFileSync(fixture('full375.bin')));
  await expect(page.locator('#finish-notice')).toBeVisible({ timeout: 20_000 });
  await expect(page.locator('#point-count')).toHaveText('3,000 / 3,000 打点');
  await expect(page.locator('#phase-status')).toHaveText('測定が終わりました');
  await expect(page.locator('#phase-detail')).toHaveText('No.12/26_13:00:00_+25C3  F=6.0');

  await page.reload();
  await expect(page.getByRole('heading', { name: 'Time Grapher' })).toBeVisible();
  await waitForConnection(page, '接続済み');
  await expect(page.locator('#recover-measurement')).toBeVisible();
  await expect(page.locator('#instructions')).toContainText('Piに直前の測定が残っています。');

  await page.locator('#recover-measurement').click();
  await expect(page.locator('#graph')).toBeVisible();
  await expect(page.locator('#finish-notice')).toBeVisible({ timeout: 20_000 });
  await expect(page.locator('#point-count')).toHaveText('3,000 / 3,000 打点');
  await expect(page.locator('#phase-status')).toHaveText('測定が終わりました');
  await expect(page.locator('#phase-detail')).toHaveText('No.12/26_13:00:00_+25C3  F=6.0');
  const recovered = await graphSnapshot(page);
  expect(recovered.rowCount).toBe(375);
  expect(recovered.exportCount).toBe(375);

  await page.getByRole('button', { name: '切断', exact: true }).click();
  await waitForConnection(page, '未接続');
  await page.getByRole('button', { name: 'リセット', exact: true }).click();
  await expect(page.locator('#instructions')).toBeVisible();
  await replayFile(page, fixture('full375.bin'));
  await expect(page.locator('#point-count')).toHaveText('3,000 / 3,000 打点');
  const replayed = await graphSnapshot(page);
  expect(recovered.exportPaths).toEqual(replayed.exportPaths);
});

test('測定の途中で再読み込みして取り戻し、残りを受けて完了できる', async ({ page, request }) => {
  const full = readFileSync(fixture('full375.bin'));
  const split = 5 + 393 * 200;
  await openApp(page, PI_URL);
  await page.getByRole('button', { name: '測定待機', exact: true }).click();
  await waitForConnection(page, '接続済み');
  await expect(page.locator('#phase-status')).toHaveText('WT-2000の赤ボタンを押してください');

  await sendBytes(request, full.subarray(0, split));
  await expect(page.locator('#point-count')).toHaveText('1,600 / 3,000 打点');
  await expect(page.locator('#phase-status')).toHaveText('測定しています');

  await page.reload();
  await expect(page.getByRole('heading', { name: 'Time Grapher' })).toBeVisible();
  await waitForConnection(page, '接続済み');
  await expect(page.locator('#recover-measurement')).toBeVisible();

  await page.locator('#recover-measurement').click();
  await expect(page.locator('#graph')).toBeVisible();
  await expect(page.locator('#point-count')).toHaveText('1,600 / 3,000 打点');
  await expect(page.locator('#phase-status')).toHaveText('測定しています');
  await expect(page.locator('#finish-notice')).toHaveCount(0);

  await sendBytes(request, full.subarray(split));
  await expect(page.locator('#finish-notice')).toBeVisible({ timeout: 20_000 });
  await expect(page.locator('#point-count')).toHaveText('3,000 / 3,000 打点');
  await expect(page.locator('#phase-status')).toHaveText('測定が終わりました');
  const snapshot = await graphSnapshot(page);
  expect(snapshot.rowCount).toBe(375);
  expect(snapshot.exportCount).toBe(375);
});

test('待機せずに全データを送った後でも、取り戻すと表示される', async ({ page, request }) => {
  await openApp(page, PI_URL);
  await page.getByRole('button', { name: '接続', exact: true }).click();
  await waitForConnection(page, '接続済み');

  await sendBytes(request, readFileSync(fixture('full375.bin')));
  await expect(page.locator('#notice')).toContainText(
    'データを受信しましたが、測定待機中ではありません',
  );
  await expect(page.locator('#recover-measurement')).toBeVisible();

  await page.locator('#recover-measurement').click();
  await expect(page.locator('#graph')).toBeVisible();
  await expect(page.locator('#finish-notice')).toBeVisible({ timeout: 20_000 });
  await expect(page.locator('#point-count')).toHaveText('3,000 / 3,000 打点');
  await expect(page.locator('#phase-status')).toHaveText('測定が終わりました');
});

test('リセットの後も、もう一度取り戻せる', async ({ page, request }) => {
  await openApp(page, PI_URL);
  await page.getByRole('button', { name: '接続', exact: true }).click();
  await waitForConnection(page, '接続済み');
  await sendBytes(request, readFileSync(fixture('full375.bin')));
  await expect(page.locator('#notice')).toContainText(
    'データを受信しましたが、測定待機中ではありません',
  );
  await expect(page.locator('#recover-measurement')).toBeVisible();
  await page.locator('#recover-measurement').click();
  await expect(page.locator('#finish-notice')).toBeVisible({ timeout: 20_000 });
  await expect(page.locator('#point-count')).toHaveText('3,000 / 3,000 打点');

  await page.getByRole('button', { name: 'リセット', exact: true }).click();
  await expect(page.locator('#recover-measurement')).toBeVisible();
  await page.locator('#recover-measurement').click();
  await expect(page.locator('#finish-notice')).toBeVisible({ timeout: 20_000 });
  await expect(page.locator('#point-count')).toHaveText('3,000 / 3,000 打点');

  await page.getByRole('button', { name: 'リセット', exact: true }).click();
  await expect(page.locator('#recover-measurement')).toBeVisible();
  await page.locator('#recover-measurement').click();
  await expect(page.locator('#finish-notice')).toBeVisible({ timeout: 20_000 });
  await expect(page.locator('#point-count')).toHaveText('3,000 / 3,000 打点');
});

test('測定前とグラフの表示中は、取り戻すボタンが出ない', async ({ page, request }) => {
  let clockCount = 0;
  page.on('websocket', (ws) => {
    ws.on('framereceived', (frame) => {
      try {
        const payload = typeof frame.payload === 'string' ? frame.payload : frame.payload.toString('utf8');
        const msg = JSON.parse(payload) as { type?: string };
        if (msg.type === 'clock') clockCount++;
      } catch {
        /* ignore */
      }
    });
  });
  await openApp(page, PI_URL);
  await page.getByRole('button', { name: '接続', exact: true }).click();
  await waitForConnection(page, '接続済み');
  await expect.poll(() => clockCount).toBeGreaterThanOrEqual(1);
  await expect(page.locator('#recover-measurement')).toHaveCount(0);

  const full = readFileSync(fixture('full375.bin'));
  await page.getByRole('button', { name: '測定待機', exact: true }).click();
  await expect(page.locator('#phase-status')).toHaveText('WT-2000の赤ボタンを押してください');
  await sendBytes(request, full.subarray(0, 5 + 393 * 10));
  await expect(page.locator('#graph')).toBeVisible();
  await expect(page.locator('#phase-status')).toHaveText('測定しています');
  await expect(page.locator('#recover-measurement')).toHaveCount(0);

  await sendBytes(request, full.subarray(5 + 393 * 10));
  await expect(page.locator('#finish-notice')).toBeVisible({ timeout: 20_000 });
  await expect(page.locator('#phase-status')).toHaveText('測定が終わりました');
  await expect(page.locator('#recover-measurement')).toHaveCount(0);
});

test('2回分の生データから取り戻したとき、保存した生データは最後の測定だけになる', async ({
  page,
  request,
}) => {
  const two = readFileSync(fixture('two_measurements.bin'));
  await openApp(page, PI_URL);
  await page.getByRole('button', { name: '接続', exact: true }).click();
  await waitForConnection(page, '接続済み');
  await sendBytes(request, two);
  await expect(page.locator('#notice')).toContainText(
    'データを受信しましたが、測定待機中ではありません',
  );
  await expect(page.locator('#recover-measurement')).toBeVisible();

  await page.locator('#recover-measurement').click();
  await expect(page.locator('#graph')).toBeVisible();
  await expect(page.locator('#finish-notice')).toBeVisible({ timeout: 20_000 });
  await expect(page.locator('#phase-status')).toHaveText('途中で終了しました');
  await expect(page.locator('#point-count')).toHaveText('40 / 3,000 打点');

  await page.locator('#raw-data summary').click();
  const downloadPromise = page.waitForEvent('download');
  await page.locator('#raw-data').getByRole('button', { name: '保存', exact: true }).click();
  const download = await downloadPromise;
  const path = await download.path();
  expect(path).not.toBeNull();
  expect(readFileSync(path!).equals(two.subarray(2008))).toBe(true);
});

test('取り戻すボタンはキーボードで押せて、文字のコントラスト比が4.5以上', async ({
  page,
  request,
}) => {
  await openApp(page, PI_URL);
  await page.getByRole('button', { name: '接続', exact: true }).click();
  await waitForConnection(page, '接続済み');
  await sendBytes(request, readFileSync(fixture('full375.bin')));
  await expect(page.locator('#recover-measurement')).toBeVisible();

  const colors = await page.locator('#recover-measurement').evaluate((el) => {
    const style = getComputedStyle(el);
    return { color: style.color, background: style.backgroundColor };
  });
  expect(contrastRatio(colors.color, colors.background)).toBeGreaterThanOrEqual(4.5);

  await page.evaluate(() => {
    const active = document.activeElement;
    if (active instanceof HTMLElement) active.blur();
  });
  let reached = false;
  for (let i = 0; i < 200; i++) {
    await page.keyboard.press('Tab');
    const id = await page.evaluate(() => document.activeElement?.id ?? '');
    if (id === 'recover-measurement') {
      reached = true;
      break;
    }
  }
  expect(reached).toBe(true);
  await page.keyboard.press('Enter');
  await expect(page.locator('#graph')).toBeVisible();
  await expect(page.locator('#finish-notice')).toBeVisible({ timeout: 20_000 });
  await expect(page.locator('#point-count')).toHaveText('3,000 / 3,000 打点');
});

test('取り戻す途中でサーバーのデータが消えていると pi-recover-gone を表示する', async ({
  page,
  request,
}) => {
  await openApp(page, PI_URL);
  await page.getByRole('button', { name: '接続', exact: true }).click();
  await waitForConnection(page, '接続済み');
  await sendBytes(request, readFileSync(fixture('full375.bin')));
  await expect(page.locator('#recover-measurement')).toBeVisible();

  await control(request, '/refuse?on=1');
  await page.locator('#recover-measurement').click();
  await reset(request);

  await expect(page.locator('#errors')).toContainText(
    '直前の測定は、サーバーに残っていませんでした。［接続］を押して、測定をやり直してください。',
  );
  await expect(page.locator('#errors')).not.toContainText(
    '切断中のデータの一部を受け取れなかったため、続きから再開できませんでした。測定をやり直してください。',
  );
  await expect(page.locator('#reconnect')).toHaveCount(0);
});
