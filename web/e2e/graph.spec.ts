import { test, expect, type Page } from '@playwright/test';
import { readFileSync } from 'node:fs';

const fixture = (name: string) => `tests-ts/fixtures/${name}`;
const capture = (name: string) => `tests/fixtures/captures/${name}`;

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

test('再生でグラフが描かれ、条件と打点数が表示される', async ({ page }) => {
  await openApp(page);
  await replay(page, fixture('rate_plus20.bin'));
  await expect(page.locator('#phase-status')).toHaveText('途中終了');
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
        .toContain('32 48');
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
      return {
        orientation: o,
        point: { x: sp.x, y: sp.y },
        tick: { x: rect.x + rect.width / 2, y: rect.y + rect.height / 2 },
      };
    }, orientation);
  };

  const h = await measure('horizontal');
  expect(h.error).toBeUndefined();
  expect(Math.abs(h.point!.x - h.tick!.x)).toBeLessThanOrEqual(2);

  const v = await measure('vertical');
  expect(v.error).toBeUndefined();
  expect(Math.abs(v.point!.y - v.tick!.y)).toBeLessThanOrEqual(2);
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
    .toContain('32 48');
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

test('縦横の両方で印刷 PDF が1ページになる', async ({ page }) => {
  await openApp(page);
  await replay(page, fixture('rate0.bin'));

  const countPages = (pdf: Buffer) => {
    const text = pdf.toString('latin1');
    return (text.match(/\/Type\s*\/Page\b(?!s)/g) ?? []).length;
  };

  const horizontalPdf = await page.pdf({ printBackground: true, preferCSSPageSize: true });
  expect(countPages(horizontalPdf)).toBe(1);

  await page.getByLabel('縦', { exact: true }).check();
  await expect
    .poll(async () => page.locator('#graph g[transform]').first().getAttribute('transform'))
    .toContain('32 48');
  const verticalPdf = await page.pdf({ printBackground: true, preferCSSPageSize: true });
  expect(countPages(verticalPdf)).toBe(1);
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
  await replay(page, fixture('rate_plus20.bin'));
  const scrollLeft = await page.locator('#graph-scroll').evaluate((el) => el.scrollLeft);
  expect(scrollLeft).toBeGreaterThan(0);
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
  await expect(page.locator('#phase-status')).toHaveText('測定終了');
  await expect(page.locator('#point-count')).toHaveText('3,000 / 3,000 打点');

  await page.locator('input[type="file"]').setInputFiles(fixture('no_trailer.bin'));
  await expect(page.locator('#phase-status')).toHaveText('再生終了', { timeout: 20_000 });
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
