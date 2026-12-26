# Time Grapher Web

WT-2000 のタイムグラフ出力を USB-シリアル経由で受信し、ブラウザで表示・日差の読み取り・PNG保存・印刷・生データの再生ができる Web アプリです。
フロントエンドは Elm、ブラウザ API は TypeScript、ビルドは Vite、CSS は Tailwind CSS で構成しています。バックエンドはなく、静的ファイルだけで動作します。

## 必要なもの

- Node.js と npm
- デスクトップ版の Chrome または Edge（Web Serial API は HTTPS または `localhost` でのみ動きます）
- WT-2000 と USB-シリアル変換ケーブル（実機で使う場合）

## セットアップ

```bash
cd web
npm ci
```

## 開発・ビルド・配置

```bash
npm run dev       # 開発サーバー（http://localhost:5173）
npm run build     # 本番ビルド（dist/ に静的ファイルを出力）
npm run preview   # 本番ビルドをローカルで確認（http://localhost:4173）
```

`npm run build` で生成される `dist/` を HTTPS で配信できる静的ホスティングに置けば配置できます。
PWA（オフライン起動）と `start_url: "/"`、アイコンの絶対パスを使っているため、ルート直下に配置してください。
外部フォント、CDN、解析サービスへの通信は行いません。

## テスト

```bash
npm test           # Elm テスト（elm-test）と TypeScript テスト（vitest）
npm run check      # TypeScript 型検査 + elm make --optimize
npm run e2e        # Playwright（ビルドと preview を自動起動して E2E を実行）
```

初回の E2E 実行前には Playwright の Chromium が必要です。

```bash
npx playwright install chromium
```

合成テストデータは次のコマンドで `tests-ts/fixtures/` に再生成できます。

```bash
npm run fixture
```

実機から採取したデータは `tests/fixtures/captures/` にあり、再生テストで使っています。

## 操作の概要

1. 時計を WT-2000 にセットする
2. ［測定待機］を押す（初回はブラウザのポート選択画面でポートを選ぶ）
3. WT-2000 で『タイムグラフ』を選び、赤ボタンを押す
4. 受信したグラフが表示される。3000打点で自動停止するか、WT-2000 の緑ボタンと青ボタンの同時押し、またはアプリの［測定を終了］で終了する
5. 必要に応じて測定線をドラッグで引き、日差を読み取る
6. ［保存］（Ctrl/Cmd+S）で PNG を保存、［コピー］（Ctrl/Cmd+C）、［印刷］（Ctrl/Cmd+P）
7. 「生データ」から受信したバイト列の保存・消去・再生ができる（再生は切断中のみ）

設定は `localStorage` の `time-grapher.settings` に保存されます。タイトル・測定結果・測定線は保存しません。

## 注意

- 実機（WT-2000）を使った完成アプリでの受信確認は未実施です。設計書 11.3 節の実機確認を実施し、実機データと仕様に食い違いがあれば実機データを優先して更新してください。
- 対象ブラウザはデスクトップ版 Chrome / Edge です。Firefox は動作確認の対象外です。
