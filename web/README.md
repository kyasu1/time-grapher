# Time Grapher Web

WT-2000 のタイムグラフ出力を USB-シリアル経由、または Raspberry Pi の中継サーバー経由で受信し、ブラウザで表示・日差の読み取り・PNG保存・印刷・生データの再生ができる Web アプリです。
フロントエンドは Elm、ブラウザ API は TypeScript、ビルドは Vite、CSS は Tailwind CSS で構成しています。USB接続ではバックエンドはなく、静的ファイルだけで動作します。サーバー接続では Pi の中継サーバー（[../pi/README.md](../pi/README.md)）を使います。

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

時計を WT-2000 にセットし、［測定待機］を押してから WT-2000 で『タイムグラフ』を選んで赤ボタンを押すと、受信したグラフが表示されます。初めて［接続］または［測定待機］を押すときは、接続先（USB またはサーバー）を選びます。測定線を引いて日差を読み取り、［保存］で PNG を保存できます。設定はブラウザに保存されますが、タイトル・測定結果・測定線は保存されません。

サーバー接続の準備と配置は [../pi/README.md](../pi/README.md) を参照してください。

画面の見方、測定手順、印刷、困ったときの対処は、印刷用の取扱説明書 `docs/manual/time-grapher-manual.pdf`（原稿は `docs/manual/index.html`）を参照してください。

WT-2000の開発元はトゥロッシュ（https://www.troche.com/）です。このアプリの開発元ではありません。

## 注意

- 2026-12-26に、WT-2000の実機とデスクトップ版 Chrome で測定できることを確認しました。
- 対象ブラウザはデスクトップ版 Chrome / Edge です。Firefox は動作確認の対象外です。
