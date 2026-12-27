import { defineConfig } from '@playwright/test';

export default defineConfig({
  testDir: './e2e',
  timeout: 60_000,
  expect: { timeout: 15_000 },
  use: {
    baseURL: 'http://localhost:5173',
    viewport: { width: 1600, height: 1000 },
    acceptDownloads: true,
    launchOptions: {
      args: ['--host-resolver-rules=MAP timegrapher.test 127.0.0.1'],
    },
  },
  webServer: [
    {
      command: 'npm run build && npm run preview -- --port 5173 --strictPort',
      url: 'http://localhost:5173',
      reuseExistingServer: false,
      timeout: 120_000,
    },
    {
      command: 'npm --prefix ../pi run fake',
      url: 'http://127.0.0.1:8099',
      reuseExistingServer: false,
      timeout: 120_000,
    },
  ],
});
