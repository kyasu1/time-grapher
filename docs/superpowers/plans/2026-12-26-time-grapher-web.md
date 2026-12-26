# Time Grapher Web 実装計画

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** `docs/superpowers/specs/2026-12-26-time-grapher-web-design.md` の設計書どおりに、既存の `web/` の不完全な実装を完成させる。

**Architecture:** Elm（状態・解析・測定・SVG描画）+ TypeScript（Web Serial・ファイル・クリップボード・印刷・Shift_JIS）を Ports で接続する。解析・座標・測定状態は純粋関数に保ち、テスト可能にする。

**Tech Stack:** Elm 0.19.3, Vite 8, Tailwind CSS 4, TypeScript 7, Web Serial, vite-plugin-pwa, elm-test, vitest, Playwright.

**Spec:** `docs/superpowers/specs/2026-12-26-time-grapher-web-design.md`

## Global Constraints

- 設計書の全要件を実装する。日本語UIのみ。外部への通信・外部フォント・CDN・解析サービスを使わない。
- `TimeGrapher/` は参照・変更・言及しない（`web/` から参照しない）。
- ポートは `toJs` / `fromJs` の2つだけ。タグは設計書6.3節のものに限る。
- Elm の解析・座標・測定状態は純粋関数。TypeScript は電文の意味を解釈しない。
- 実機確認は完成アプリで未実施であることを完了報告に明記する。
- 各タスクはテストを先に書き、失敗を確認してから実装する（TDD）。

## Review Focus

- 未接続・切断中の待機や再生、ポート選択キャンセル時に状態が壊れないか。
- 保存欄を開いたまま新測定が始まった場合に古い測定を保存しないか。
- 打点なし（F=0.0）と枠線だけの行を取り違えないか。
- 印刷で縦横どちらも1ページに収まり、操作画面が印刷されないか。
- オフライン起動と設定の再読み込み、localStorage 使用不可時の継続。
- 375行超過、テキスト256バイト超過、不正ヘッダ・トレーラの警告。

---

### Task 1: テスト用実機データと合成データ生成

**Files:**
- Modify: `web/scripts/make-fixture.mjs`
- Create: `web/tests/fixtures/captures/*.bin`（`captures/01-no-beats.bin`, `02-early-stop.bin`, `03-watch-removed.bin`, `04-auto-stop.bin` をコピー）
- Create: `web/tests-ts/fixtures/*.bin`（合成データ）

**Interfaces:**
- `make-fixture.mjs` は設計書11.1の列式で rate 0/+20/-20/+60、2本線、100行終了、終了部なし、日本語テキスト、2回分連結を生成する。

- [ ] 合成データ生成スクリプトを書き、実機データをコピーする
- [ ] 生成した fixture をテストで使う準備をする

### Task 2: Protocol / Geometry / Settings の仕様適合

**Files:**
- Modify: `web/src/Types.elm`, `web/src/Protocol.elm`, `web/src/Geometry.elm`, `web/src/Settings.elm`
- Test: `web/tests/ProtocolTest.elm`, `web/tests/GeometryTest.elm`, `web/tests/SettingsTest.elm`

**Interfaces:**
- `Types.Phase = Idle | Armed | Measuring | Ended EndReason`、`EndReason = Completed | StoppedEarly | StoppedInApp | TimedOut | ConnectionLost | ReplayEnded`
- `Protocol.feed : Parser -> Int -> (Parser, List Event)`（分割不変、警告、256バイト上限）
- `Geometry.rowPoints`, `Geometry.rowPath`, `Geometry.rate`, `Geometry.formatRate`（小数1桁、符号）、`Geometry.sideTicks`, `Geometry.endTicks`, `Geometry.toScreen/fromScreen`
- `Settings.decode`（項目ごとの欠落・不正フォールバック）

- [ ] Protocol テストを追加（分割不変、画像内命令無視、スキップ、Seek復帰、2回分分離、警告）
- [ ] Geometry テストを追加（ビット→座標、日差±20、座標往復）
- [ ] Settings テストを追加（欠落・不正の項目別フォールバック）
- [ ] 実装を修正する

### Task 3: Measurement 状態機械

**Files:**
- Modify: `web/src/Measurement.elm`
- Test: `web/tests/MeasurementTest.elm`

**Interfaces:**
- `initial`, `arm`, `disarm`, `reset`, `applyEvent`, `finish`, `timeoutCheck`, `staleCheck` 等の純粋関数。

- [ ] 測定テストを追加（行0、376行目警告1回、切断で ConnectionLost、375/100行での Completed/StoppedEarly、Idle/Ended無視、659/660秒、10秒途切れ、2回目のID/測定線消去）
- [ ] 実装する

### Task 4: RateLine 操作

**Files:**
- Create: `web/src/RateLine.elm`
- Test: `web/tests/RateLineTest.elm`

**Interfaces:**
- ドラッグ距離5px未満は作成しない、ハンドル判定12px、座標クランプ、キーボード1/10ドット移動、ラベル表示。

- [ ] テストを追加
- [ ] 実装する

### Task 5: Elm 本体（Main/Ports/View/Graph）

**Files:**
- Modify: `web/src/Main.elm`, `web/src/Msg.elm`, `web/src/Ports.elm`, `web/src/View.elm`, `web/src/Graph.elm`, `web/src/styles.css`

- [ ] 状態遷移・待機・終了・通知・タイマー・再生・保存欄・エラー・生データを設計書どおりに実装
- [ ] SVG グラフ（目盛り三角常時、ラベル切替、向き・倍率、自動スクロール、測定線、印刷用 export-graph）を実装
- [ ] 画面（手順、非対応表示、警告、アクセシビリティ、レスポンシブ）を実装
- [ ] `npm test` / `npm run check` / `npm run build` を通す

### Task 6: TypeScript（serial/capture/export/main）

**Files:**
- Modify: `web/src/serial.ts`, `web/src/capture.ts`, `web/src/export.ts`, `web/src/main.ts`, `web/src/text.ts`（追加可）
- Test: `web/tests-ts/*.test.ts`

- [ ] ポートモックで serial のテストを追加（オープン設定・DTR・切断順序・二重切断・切断検知・再接続・継続可能エラー・Shift_JIS・4MiB上限）
- [ ] 実装を修正する
- [ ] 保存ファイル名・設定キーの修正

### Task 7: E2E（Playwright）

**Files:**
- Modify: `web/e2e/graph.spec.ts`, `web/playwright.config.ts`
- Add tests for spec 11.2 E2E list.

- [ ] 保存欄、新測定キャンセル、+20目盛り一致、PNG寸法、印刷1ページ、設定復元、オフライン起動のE2Eを追加し通す

### Task 8: 仕上げとREADME

**Files:**
- Create: `web/README.md`
- Modify: `web/package.json`, `web/vite.config.ts` as needed

- [ ] README に起動・ビルド・配置・PWA・テストを記載
- [ ] `npm test`、`npm run check`、`npm run build`、`npm run e2e` を実行し確認
