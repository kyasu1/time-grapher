# 「7振動で表示」機能 実装計画

> **実装する人（opencode）へ:** タスク1から順に進める。手順の `- [ ]` を、終わるたびに `- [x]` にする。superpowersのスキルが使える環境なら `superpowers:executing-plans` に従う。計画と設計書が食い違う、または進められないときは、推測で変えずに `claude` へagmsgで確認する。

**Goal:** WT-2000が `F=8.0` と誤認した7振動の時計の測定を、チェックボックス「7振動で表示」で1本の線のグラフに切り替えられるようにする。

**Architecture:** 計算は純粋関数の `SevenBeat.elm` に閉じ込め、受信した行から変換後の `Array Row` を作る。`Main` は変換結果と測定線を表示ごとに持ち、`View` には数値用の元の `Measurement` と描画用の `Measurement` を分けて渡す。`Graph` と `PrintGraph` は変更しない。

**Tech Stack:** 既存のまま（Elm 0.19、elm-test、Vitest、Playwright）。依存関係は増やさない。

**Spec:** `docs/superpowers/specs/2026-12-28-seven-beat-view-design.md`（以下「設計書」）。先に全体を読む。計算の定数と順序は設計書4章のとおりにする。

## Global Constraints

- `Protocol.elm`、`Geometry.elm`、`Graph.elm`、`PrintGraph.elm`、`web/src/*.ts`、`pi/` は変更しない。
- 既存のテストで変えてよいのは、`Row` と `ViewModel` の項目追加に伴う部分だけ。期待値を緩めて通さない。
- 文言は次のとおり: `7振動で表示`、` → 7振動で再計算`（測定条件の後ろ）、`7振動の並びが見つかりませんでした。元のグラフを表示しています。`
- 生データ、打点数、終了の状態は、受信したデータのまま変えない。
- リポジトリは公開。実際のホスト名、ユーザー名、IPアドレスを書かない。
- `main` から作ったブランチ `feat/seven-beat-view` で作業し、タスクごとにコミットする。作者は既存の履歴と同じnoreplyアドレス。コミットと同じコマンドの中で `unset GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL` を先に実行する。**pushしない。Piへ配置しない。**
- 各タスクは、テストを書く → 失敗を確認 → 実装 → 成功を確認、の順で進める。

## Review Focus

使う人が困りやすい場面。テストは括弧内のタスクに含めた。

1. 変換した表示のまま［測定待機］や［待機を解除］を押すと、元の表示に戻せなくなる（タスク2: 出す条件は `Ended` に限らない）
2. 変換した表示のまま次の測定が始まり、新しい測定に古いグラフが重なる（タスク2）
3. 普通の8振動の時計で誤って押し、偽の線が出る（タスク1、2）
4. 途中終了した短い測定で、少ない点から無理に線を作る（タスク1: 300点未満は変換しない）
5. 切り替えた後に測定線をドラッグ・削除すると、もう一方の表示の線が変わる（タスク2）

---

### Task 1: 計算モジュール

**Files:**
- Create: `web/src/SevenBeat.elm`, `web/tests/SevenBeatTest.elm`
- Modify: `web/src/Types.elm`（`Row` に `bytes : List Int`）, `web/src/Measurement.elm`
- Modify（項目追加だけ）: `web/tests/GridPreviewTest.elm`, `web/tests/MainTest.elm`
- Test data（作成済み）: `web/tests/OmegaDots.elm`, `captures/05-f7-as-f8.bin`, `web/tests/fixtures/captures/05-f7-as-f8.bin`

**Interfaces（後のタスクが使う）:**

```elm
-- Measurement.elm。applyEvent の2か所もこれを使う
makeRow : Int -> List Int -> Row

-- SevenBeat.elm
type alias Dot = { slot : Int, column : Float }          -- column は設計書4.1の c
type alias Placed = { beat : Int, offset : Float, onLine : Bool }  -- offset は t + e（8振動のドット）

extractDots : Array Row -> List Dot
place : List Dot -> { placed : List Placed, ratio : Float }        -- 4.2と4.3。beat は最小値を引く前の k
convert : Array Row -> Maybe (Array Row)                 -- 4.4の判定と4.5。変換しないときは Nothing
```

- [x] **Step 1: ブランチを作り、設計書、この計画書、テスト用データをコミットする**（`docs: add seven-beat view design and plan`）
- [x] **Step 2: `SevenBeatTest.elm` に失敗するテストを書く**

合成データは枠 `n`（0〜2999）ごとに作る。`p = 5760 / F × (1 − r / 86400)`、`k = floor((n × 720 + 400 − 100) / p)`、`c = (100 + k × p + 片振り) mod 360`（片振りは `k` が奇数のときだけ足す）。雑音は外部パッケージを使わず、`n` が5の倍数の枠の `c` を `modBy 360 (n × 137)` に置き換える（20%）。

日差は、`onLine` の点を `beat` ごとに最初の1つだけ使い、`offset` の回帰直線の傾き `b` から `-b / (720 × 8 / 7) × 86400` で求める。

| `place` のテスト | 期待 |
|---|---|
| F=7、r = 0、5、−60、100 | `ratio >= 0.95`、日差が r ± 0.2 |
| F=7、r = 5、片振り10ドット | 同上 |
| F=7、r = 10、雑音20% | `ratio >= 0.7`、日差が 10 ± 0.2 |
| `OmegaDots.doubledColumns`（値を2で割って `c` にする） | `ratio >= 0.95`、日差が −5.4 ± 0.2 |
| F=8、r = 0 と −30 | `ratio < 0.7` |
| でたらめな点（`x0 = 1`、`x = modBy 65536 (x × 1103 + 12345)` を枠ごとに進め、`c = modBy 360 x`） | `ratio < 0.7` |

| `extractDots` のテスト | 期待 |
|---|---|
| 枠線（0、383）と、`n = 4` の中心線（192）だけの行 | 点なし |
| `n = 5` の column 192 と 193 | `{ slot = 5, column = 180.5 }` |
| 横線（column 12〜372の4刻み）と column 201、202 が同じ枠にある | `column = 189.5` の1点 |

| `convert` のテスト | 期待 |
|---|---|
| 空の配列 / 299点の7振動 / 3000点の8振動 | `Nothing` |
| 3000枠の7振動（r = 0）を行のバイト列にしたもの | `Just`、328または329行、`index` が0からの連番 |
| 同上の `beat` 140 の行 | 横線の点（column 12、16、…、372）がすべて立つ |
| 同上の column 0 と 383、192 | それぞれ2拍ごと、4拍ごとに立つ |

- [x] **Step 3: 失敗を確認する** — `cd web && npx elm-test tests/SevenBeatTest.elm`。`SevenBeat` がないため失敗する。
- [x] **Step 4: 実装する**

再帰は末尾再帰か `List.foldl` にする（3,000点でスタックを使い切らない）。`mod` は負の値でも0以上になるようにする。`place` に空のリストを渡したら `{ placed = [], ratio = 0 }`。`Row` は `Measurement.makeRow` で作る。

- [x] **Step 5: 確認する** — `npm run test:elm && npm run check` がすべて通る。
- [x] **Step 6: コミットする**（`feat(web): recalculate seven-beat graphs from F=8.0 data`）

### Task 2: 切り替えと状態

**Files:**
- Modify: `web/src/Msg.elm`, `web/src/Main.elm`, `web/src/View.elm`, 必要なら `web/src/styles.css`
- Test: `web/tests/MainTest.elm`

**Interfaces:**
- Consumes: `SevenBeat.convert`
- Produces:
  - `Msg.ToggleSevenBeat`
  - `Model.sevenBeat : Maybe (Array Row)`（`Just` のときオン）、`Model.otherRateLines : List RateLine`（表示していない側の測定線）
  - `Main.canToggleSevenBeat : Model -> Bool` と `Main.graphMeasurement : Model -> Measurement`（どちらも公開する）
  - `ViewModel.graphMeasurement : Measurement`、`ViewModel.sevenBeat : Maybe Bool`（`Nothing` は表示しない、`Just` はチェックの状態）

- [x] **Step 1: `MainTest.elm` に失敗するテストを書く**

| テスト | 期待 |
|---|---|
| 行あり、条件に `F=8.0`、`Ended` / `Armed` / `Idle` | `canToggleSevenBeat == True` |
| `Measuring` / 行なし / `F=6.0` / 条件が空 | `False`。`ToggleSevenBeat` を送っても変わらない |
| 7振動の行で `ToggleSevenBeat` | `sevenBeat` が `Just`。`graphMeasurement` の `rows` は変換後、`condition` は元 + ` → 7振動で再計算`。`measurement` は変わらない |
| もう一度送る | `sevenBeat == Nothing`、`graphMeasurement == measurement` |
| 8振動の行で送る | `sevenBeat == Nothing`、`notice` に見つからない旨の文言 |
| 元の表示で線A → オン → 線Bを作る → オフ → オン | 表示中の線は順に A、なし、B、A、B |
| オンの間に `DeleteAllRateLines` → オフ | 線Aが残っている |
| 切り替え | `selectedRateLineId == Nothing`、`dragState == NotDragging` |
| オンのまま待機し、新しい測定の最初の行を受信 | `sevenBeat == Nothing`、`rateLines` と `otherRateLines` が空 |
| オンのまま `ResetPressed` | 同上 |

- [x] **Step 2: 失敗を確認する** — `npx elm-test tests/MainTest.elm`
- [x] **Step 3: 実装する**

`rateLines` を空にしている既存の箇所のうち、リセット（835行付近）と新しい測定の最初の行（1161行付近）で、`otherRateLines` と `sevenBeat` も戻す。`DeleteAllRateLines` では戻さない。再生は最初の行で戻る。

`View` では、`Graph.view`（2か所）、`PrintGraph.view`、画面上部の測定条件の文字に `graphMeasurement` を使う。打点数、状態の文言、終了の表示は `measurement` のまま。チェックボックスは［自動スクロール］の次に、既存の `checkLabel "7振動で表示"` で置く。

- [x] **Step 4: 確認する** — `npm test && npm run check`
- [x] **Step 5: コミットする**（`feat(web): add seven-beat view toggle`）

### Task 3: 画面を通した確認

**Files:**
- Test: `web/e2e/graph.spec.ts`

- [x] **Step 1: E2Eを書く**（データは `capture('05-f7-as-f8.bin')`）

| テスト | 期待 |
|---|---|
| 再生後 | チェックボックスが出て、オフ。条件に `F=8.0` |
| オンにする | 画面、`#export-graph`、印刷用の条件（`data-print-kind="condition"`）のすべてに `→ 7振動で再計算`。打点数は `3,000` のまま |
| オフに戻す | グラフのSVGが、オンにする前と完全に一致する |
| オンのまま保存 | PNGが保存され、オフのときのPNGと内容が違う |
| オンのまま生データを保存 | 元のファイルとバイト単位で一致する |
| オンのまま別のファイルを再生 | チェックボックスは、`F=5.0` の `04-auto-stop.bin` では出ない。グラフは新しい測定になる |
| `02-early-stop.bin` を再生 | チェックボックスが出ない |

再生したデータの生データ保存が、現在の仕様でできない場合は、`server.spec.ts` と同じ偽のサーバー経由で確かめる。

- [x] **Step 2: 確認する** — `npm run build && npm run e2e` がすべて通る。オンのスクリーンショットを撮り、線が1本で、右へ向かって緩やかに下がる（遅れ約5秒/日）ことを目で確かめる。
- [x] **Step 3: コミットする**（`test(web): cover seven-beat view end to end`）

### Task 4: 文書

**Files:**
- Modify: `docs/manual/index.html`, `docs/manual/time-grapher-manual.pdf`, `docs/manual/images/`（変わったものだけ）, `docs/superpowers/specs/2026-12-26-time-grapher-web-design.md`, `README.md`

- [ ] **Step 1: 取扱説明書に加える**
  - 使い方: 「25,200振動（7振動）の時計は、WT-2000が `F=8.0` と表示し、グラフが7本の線に分かれます。測定後に［7振動で表示］を入れると1本の線になります。元の生データは変わりません。」
  - 振り角は表示できないこと、線から外れた点の位置は正確でないこと。
  - 「困ったとき」に「グラフが同じ間隔の何本もの線に分かれる」を加える。
- [ ] **Step 2: 元の設計書を更新する** — 1章「対象外」の「タイムグラフ以外の測定値の表示」の近くに、7振動の表示は新しい設計書を参照と書く。11章の実機データの一覧に `05-f7-as-f8.bin` を加える。`README.md` の「できること」に1行加える。
- [ ] **Step 3: PDFを作り直す** — `npm run build && npm run manual`。10ページのままで、全ページを目で確かめる。`npm run test:ts` が通る。
- [ ] **Step 4: 全体を確認する** — `npm test && npm run check && npm run build && npm run e2e`
- [ ] **Step 5: コミットし、`claude` へagmsgで報告する**（`docs: explain seven-beat view`）。報告には、コミットの一覧、テストの件数と結果、計画から変えた点、残った懸念を書く。
