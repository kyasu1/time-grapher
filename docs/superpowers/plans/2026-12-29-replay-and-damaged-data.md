# 再生する測定の選択と、乱れた電文の読み取り 実装計画

> **実装する人（opencode）へ:** タスク1から順に進める。手順の `- [ ]` を、終わるたびに `- [x]` にする。superpowersのスキルが使える環境なら `superpowers:executing-plans` に従う。計画と設計書が食い違う、または進められないときは、推測で変えずに `claude` へagmsgで確認する。

**Goal:** 行の先頭が化けた電文を最後まで読み、複数の測定が入ったファイルのどの測定も再生でき、「7振動で表示」を測定条件によらず使えるようにする。

**Architecture:** `Protocol` に、行の直後だけで働く状態 `RowStart` を加える。`Replay.elm` が同じ解析器でファイルを測定ごとに分け、`Main` は選んだ測定を既存の再生の仕組みに流す。「7振動で表示」は出す条件をやめ、有効・無効で表す。

**Tech Stack:** 既存のまま（Elm 0.19、elm-test、Vitest、Playwright）。依存関係は増やさない。

**Spec:** `docs/superpowers/specs/2026-12-29-replay-and-damaged-data-design.md`（以下「設計書」）と `docs/superpowers/specs/2026-12-28-seven-beat-view-design.md` 3章。先に両方を読む。

## Global Constraints

- `web/src/*.ts`、`pi/`、`SevenBeat.elm`、`Geometry.elm`、`RateLine.elm`、`PrintGraph.elm` は変更しない。
- `web/tests/ProtocolTest.elm` の既存のテストは変えずに通す。ほかの既存テストで変えてよいのは、`F=8.0` 以外でチェックボックスが出ないことを確かめている箇所、`ViewModel`・`Model` の項目変更に伴う箇所、`manual.test.ts` の該当する文だけ。
- 文言は次のとおり: `7振動で表示`、`前の測定`、`次の測定`、`3回中3回目`（数字は実際の値）、`行の先頭が乱れていましたが、続けて読み取りました。`
- 依頼者の実データをリポジトリに加えない。テストのデータは、公開済みの採取データか合成データから作る。
- リポジトリは公開。実際のホスト名、ユーザー名、IPアドレスを書かない。
- ブランチ `feat/seven-beat-length` の続きで作業し、タスクごとにコミットする。作者は既存の履歴と同じnoreplyアドレス。コミットと同じコマンドの中で `unset GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL` を先に実行する。**pushしない。Piへ配置しない。**
- 各タスクは、テストを書く → 失敗を確認 → 実装 → 成功を確認、の順で進める。

## Review Focus

使う人が困りやすい場面。テストは括弧内のタスクに含めた。

1. 正常な電文の終了部を行の先頭と取り違え、測定が終わらなくなる（タスク1）
2. 7振動でない時計で押すと、入っていないのにチェックが付いたまま見える（タスク2: E2Eで `not.toBeChecked`）
3. 再生中や接続中に測定を切り替え、受信中のグラフが消える（タスク3）
4. 再生の後に接続して新しい測定を始めても、「3回中3回目」が残る（タスク3）
5. 最後が押し間違いの短い測定だと、目的の測定が出ない（タスク3: 前の測定へ戻れる）

---

### Task 1: 乱れた行の先頭を読む

**Files:**
- Modify: `web/src/Protocol.elm`, `web/src/Graph.elm`（`errorText` に1行）
- Test: `web/tests/ProtocolTest.elm`（追加だけ）

**Interfaces:**
- Produces: `Protocol` の公開関数は変えない。新しい警告コード `row-header-damaged`。

- [x] **Step 1: 失敗するテストを書く。** 既存の補助関数（`feedAll`、`image`、`trailer`、`endBytes`、`splitChunks`）を使う。
  - `damaged a b = [ a, 0x40, b, 0x2A, 0x30, 0x01 ]` を2行目以降の先頭にした3行の電文 + 終了部で、`( a, b )` が `(0,0) (1,0) (0,0x80) (3,0) (0,1) (0,0x1D) (0x1B,0)` のどれでも、`ProtocolWarning` を除いたイベントが、先頭が `1B 40 1D 2A 30 01` の電文と一致する。`row-header-damaged` の警告は2件。
  - 画像に `[ 0x0A, 0x12, 0x1B, 0x1D, 0x0A ]` を含む行でも同じ。
  - 正常な複数行の電文では `row-header-damaged` が0件。
  - 行の直後が `[ 0x00, 0x40, 0x00, 0x2A, 0x31 ]` のときは行と認めず、その後の `0A` で `TextLine [ 0x00, 0x40, 0x00, 0x2A, 0x31 ]` が出る。
  - 化けた電文を1、7、64、255、1000バイトと一括で渡し、イベントの列が等しい。
- [x] **Step 2:** `cd web && npx elm-test tests/ProtocolTest.elm` で、追加したテストの失敗を確認する。
- [x] **Step 3:** 設計書2.3のとおり実装する。`RowStart { bytes : List Int }` を加え、`RowTrailer` の2つの行き先を `RowStart { bytes = [] }` にする。合わないときは、ためたバイトを `Command { text = [], overflowed = False }` から `feed` で順に処理し、イベントを順番どおりつなぐ。`Graph.errorText` に文言を加える。
- [x] **Step 4:** `npx elm-test` がすべて通る。
- [x] **Step 5:** コミット `fix(web): keep reading rows with damaged headers`

### Task 2: 「7振動で表示」をいつも出す

**Files:**
- Modify: `web/src/Main.elm`, `web/src/View.elm`, `web/src/styles.css`（無効のときに薄くする）
- Test: `web/tests/MainTest.elm`, `web/e2e/graph.spec.ts`

**Interfaces:**
- Produces: `ViewModel.sevenBeat : { checked : Bool, enabled : Bool }`。`checked = model.sevenBeat /= Nothing`、`enabled = canToggleSevenBeat model`。
- Produces: `canToggleSevenBeat` は「`phase /= Measuring` かつ行がある」。条件文は見ない。

- [ ] **Step 1: テストを直し、加える。**
  - MainTest: `F=6.0` と条件が空の測定（7振動の行）でも `canToggleSevenBeat` が `True` で、オンにすると変換される。`Measuring` と行なしは `False` で、`ToggleSevenBeat` を送っても変わらない。
  - E2E: 起動直後はチェックボックスが見えて `toBeDisabled`。`02-early-stop.bin` と `04-auto-stop.bin` の再生後は `toBeEnabled`。`04` で押すと「7振動の並びが見つかりませんでした。元のグラフを表示しています。」が出て、`not.toBeChecked`、`#graph` のHTMLは押す前と同じ。押すときは `check()` ではなく `click()` を使う（`check()` はチェックが付かないと失敗する）。
  - E2E: 再生中（`Measuring`）は `toBeDisabled`。
- [ ] **Step 2:** `npx elm-test tests/MainTest.elm` の失敗を確認する。
- [ ] **Step 3:** 実装する。
- [ ] **Step 4:** `npx elm-test` と、該当するE2Eが通る。
- [ ] **Step 5:** コミット `feat(web): always show the seven-beat checkbox`

### Task 3: 再生する測定を選ぶ

**Files:**
- Create: `web/src/Replay.elm`, `web/tests/ReplayTest.elm`
- Modify: `web/src/Main.elm`, `web/src/Msg.elm`, `web/src/View.elm`, 必要なら `web/src/styles.css`
- Test: `web/tests/MainTest.elm`, `web/e2e/graph.spec.ts`

**Interfaces:**
- Consumes: タスク1の `Protocol.feed`、`Protocol.initial`
- Produces: `Replay.split : List Int -> List (List Int)`（古い順。行のないファイルは `[]`）
- Produces: `Msg.ReplayMeasurement Int`（0始まりの番号）
- Produces: `Model.replay : Maybe { measurements : Array (List Int), index : Int }`
- Produces: `ViewModel.replay : Maybe { index : Int, count : Int, enabled : Bool }`（2回未満は `Nothing`。`enabled` は既存の `replayAllowed` と同じ条件）

- [ ] **Step 1: `ReplayTest.elm` を書く。** 1つの測定 `m` は、開始部 `1B 40 12 41 00 1B 40`、2行、終了部とする。
  - `split [] == []`、`split [ 0x1B, 0x40, 0x12, 0x41, 0x00 ] == []`、`split m == [ m ]`
  - `split (m1 ++ m2 ++ m3) == [ m1, m2, m3 ]`
  - 終了部のない `open` で、`split (m1 ++ open) == [ m1, open ]`
  - `split (m1 ++ [ 0x1B, 0x40, 0x12, 0x41, 0x00 ]) == [ m1 ]`、`split ([ 0x00, 0x0A ] ++ m1) == [ [ 0x00, 0x0A ] ++ m1 ]`
  - 2行目の先頭が `00 40 00 2A 30 01` に化け、画像に `0A` を含む測定が、1つのまま分かれる。
- [ ] **Step 2: MainTest に加える。** 3回分（打点の列を変えて区別する）の `FileLoaded` の後、`PlaybackTick` を終わるまで送る。
  - 3回目の行が表示され、`replay` の `index` は2。`ReplayMeasurement 1` で2回目、`ReplayMeasurement 0` で1回目になる。
  - `ReplayMeasurement 3`、`-1`、再生中、`Connected` のときは、モデルが変わらない。
  - 測定線を引き「7振動で表示」を入れてから切り替えると、両方とも消える。
  - `ResetPressed`（実際のMsg名に合わせる）で `Nothing`。接続して待機しただけでは残り、最初の行が届くと `Nothing`。
  - 行のないファイルでは `replay` が `Nothing` で、今までどおり終わる。
- [ ] **Step 3:** 失敗を確認し、実装する。`split` は末尾再帰か `List.foldl` で書き、4 MiBでもスタックがあふれないようにする。`startReplay` の再生を始める部分を、ファイルの読み込みと `ReplayMeasurement` の両方から使う。再生中に届く行では `replay` を消さない。
- [ ] **Step 4:** 設計書3.3の並びを `View` に加える。`3回中3回目` は `id="replay-position"`。無効の条件は `Attr.disabled`。幅が狭いときは折り返し、ほかの操作と重ならないこと。
- [ ] **Step 5: E2Eを加える。** 設計書5章の連結データを `Buffer` で作り、`setInputFiles({ name, mimeType, buffer })` で渡す。化かすのは、最初の `05` の241行目以降の行の先頭（`1B` と `1D` を `00` に）。
  - 最初は `3回中3回目`、`3,000 / 3,000 打点`、［次の測定］が無効。
  - ［前の測定］で `3回中2回目`、`336 / 3,000 打点`、`F=5.0`。
  - もう一度で `3回中1回目`、`3,000 / 3,000 打点`、見出しは［測定が終わりました］、`F=8.0`、`#warnings` に「行の先頭が乱れていましたが、続けて読み取りました。 ×135」、［前の測定］が無効。
  - 「7振動で表示」を入れると `→ 7振動で再計算` が出る。［次の測定］でオフに戻る。
  - 1回だけのファイル（`05`）では `#replay-position` がない。
  - 4 MiBに近いファイル（`05` を28回連結）を選び、`28回中28回目` が20秒以内に出る。
- [ ] **Step 6:** `npx elm-test` とE2Eが通る。
- [ ] **Step 7:** コミット `feat(web): choose which measurement to replay`

### Task 4: 説明書と全体の確認

**Files:**
- Modify: `docs/manual/index.html`、`npm run manual` が作る画像とPDF、`web/tests-ts/manual.test.ts`

- [ ] **Step 1: 本文を直す。** `manual.test.ts` の該当する文も合わせる。
  - ［7振動で表示］の行: `25,200振動（7振動）の時計を1本の線で表示。グラフがあり、測定中でないときに使える。`
  - 生データの再生の段落の最後に加える: `複数回の測定が入ったファイルは最後の測定を表示し、［前の測定］［次の測定］で切り替えられます。`
- [ ] **Step 2:** `npm run manual` で画像とPDFを作り直す。PDFが10ページのままで、画像の操作の並びが切れたり重なったりしていないことを目で確かめる。
- [ ] **Step 3:** `web` で `npm test`、`npm run check`、`npm run build`、`npm run e2e` がすべて通る。
- [ ] **Step 4:** コミット `docs: explain replay selection and seven-beat checkbox`
- [ ] **Step 5:** `claude` へagmsgで、コミット、各テストの件数、計画から変えた点、残った問題を報告する。
