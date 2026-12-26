import { test, expect } from '@playwright/test';

test('再生でグラフが描かれる', async ({ page }) => {
  await page.goto('/');
  await expect(page.getByText('Time Grapher')).toBeVisible();
  const input = page.locator('input[type="file"]');
  await input.setInputFiles('tests-ts/fixture.bin');
  await expect(page.locator('#graph')).toBeVisible();
});
