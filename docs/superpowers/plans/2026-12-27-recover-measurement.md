# 直前の測定を取り戻す機能 実装計画

> **実装する人（opencode）へ:** タスク1から順に進める。手順の `- [ ]` を、終わるたびに `- [x]` にする。superpowersのスキルが使える環境なら `superpowers:executing-plans` に従う。計画と設計書が食い違う、または進められないときは、推測で変えずに `claude` へagmsgで確認する。

**Goal:** タブを閉じるなどして画面から消えた直前の測定を、Piのメモリから［直前の測定を取り戻す］で戻せるようにする。

**Architecture:** Piは受信ログの中で最後の測定の先頭位置を覚え、`clock` で毎秒知らせる。ブラウザはボタンが押されると、その位置を `offset` にして同じセッションへすぐにつなぎ直す。再送と描画は既存の `resume: "ok"` と `TimedBytes` をそのまま使う。

**Tech Stack:** 既存のまま（Node.js 20、TypeScript、`ws`、Elm 0.19、Vitest、elm-test、Playwright）。依存関係は増やさない。

**Spec:** `docs/superpowers/specs/2026-12-27-recover-measurement-design.md`（以下「設計書」）。先に全体を読む。

## Global Constraints

- `web/src/serial.ts` は変更しない。USB接続の動作も変えない。
- 既存のテストで変えてよいのは、`clock`／`Clock`／`onClock` の項目追加に伴う部分だけ。期待値を緩めて通さない。
- `protocol` は1のまま。`hello` と `open` の項目・動作は変えない。
- 受信データをディスクやログに書かない。
- 画面の文言は設計書4章のとおり。
- リポジトリは公開。実際のホスト名、ユーザー名、IPアドレス、鍵、パスワードを書かない。
- `main` から作ったブランチ `feat/recover-measurement` で作業し、タスクごとにコミットする。作者は既存の履歴と同じnoreplyアドレス。コミット前に `unset GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL` を実行する。**pushしない。Piへ配置しない。**
- 各タスクは、テストを書く → 失敗を確認 → 実装 → 成功を確認、の順で進める。

## Review Focus

使う人が困りやすい場面。テストは括弧内のタスクに含めた。

1. 再接続中など、`PiSource` が取り戻せないときにボタンが出て、押すと測定待機のまま止まる（タスク2、3: 両側とも `connected` を離れたら位置を消す）
2. 取り戻しのつなぎ直しが一度失敗した後、別の位置から受け取って測定の先頭が欠ける（タスク2）
3. 古いPi（`lastMeasurement` を送らない）につないでも、今までどおり測定できる（タスク2）
4. 取り戻した後に［リセット］を押しても、もう一度取り戻せる（タスク4）
5. 生データが上限に達していた状態から取り戻しても、警告が消え、保存できる（タスク2）

---

### Task 1: Piが最後の測定の先頭を知らせる

**Files:**
- Modify: `pi/src/log.ts`, `pi/src/relay.ts`, `web/src/protocol-pi.ts`
- Test: `pi/tests/log.test.ts`, `pi/tests/relay.test.ts`, `web/tests-ts/protocol-pi.test.ts`

**Interfaces（後のタスクが使う）:**
- `ReceiveLog.lastMeasurementStart: number | null`（getter）
- `ServerMessage` の `clock` は `{ type: 'clock'; now: number; lastMeasurement: number | null }`

- [x] **Step 1: ブランチを作り、設計書とこの計画書をコミットする**（`docs: add recover-measurement design and plan`）
- [x] **Step 2: `log.test.ts` に失敗するテストを書く**

目印は `MARK = 1B 40 12 41 00 1B 40 1D 2A 30 01`。

| テスト | 期待 |
|---|---|
| 何も届いていない | `null` |
| 3バイトの別データ + MARK を1回で受信して `flush()` | `3` |
| MARK、他のデータ、MARK（それぞれ `flush()`） | 2回目の先頭 |
| MARKを1バイトずつ `append` し、毎回 `flush()`（記録の境目をまたぐ） | `0` |
| MARKの後に `1B 40 12 41 00`（開始部だけ） | 最初の位置のまま |
| MARKの後に `begin('s2')` | `null` |
| `s1` にMARKの前半だけ、`begin('s2')`、後半だけ | `null` |
| `maxBytes` を超えて先頭の記録が捨てられた | `null`。後から新しいMARKが来たらその位置 |
| `../captures/01-no-beats-twice.bin` を `append` して `flush()` | `436` |
| `../captures/04-auto-stop.bin` | `null` |

- [x] **Step 3: 失敗を確認する** — `cd pi && npx vitest run tests/log.test.ts`
- [x] **Step 4: `log.ts` に実装する**

検出は `flush()` で記録を作るときに行う。直前の最大10バイトを持ち越して、その記録とつなげて探す。位置は持ち越し分を引いた通し番号にする。`begin` で持ち越しと位置を消す。getterは、位置が `_startOffset` より前なら `null` を返す。全ログを毎回探し直さない。

- [x] **Step 5: `clock` のテストを書いて実装する**

`relay.test.ts`: 測定前の `clock` は `lastMeasurement: null`、MARKを受信した後の `clock` はその位置。
`protocol-pi.test.ts`: `lastMeasurement` が `0`、`436`、`null` ならそのまま。項目なし、`-1`、`1.5`、`"1"` なら `null` で、どれも `clock` 自体は有効。

- [x] **Step 6: 確認してコミットする** — `cd pi && npm test && npm run check`、`cd web && npm run test:ts`。`feat(pi): report last measurement start in clock`

### Task 2: `PiSource.recover()`

**Files:**
- Modify: `web/src/pi-source.ts`, `web/src/main.ts`
- Test: `web/tests-ts/pi-source.test.ts`

**Interfaces:**
- Consumes: Task 1の `clock.lastMeasurement`
- Produces: `PiSource.recover(): void`、`PiCallbacks.onClock: (now: number, lastMeasurement: number | null) => void`、Port受信 `{ tag: 'clock', now, lastMeasurement }`、Port送信 `{ tag: 'recover' }`、エラーコード `pi-recover-gone`

- [ ] **Step 1: 失敗するテストを書く**（既存の偽ソケットと偽タイマーを使う）

1. `recover()` で `onConnection('reconnecting', null)`、タイマーを進めずに新しいソケットができ、`open` が元のセッションと `offset = lastMeasurement` になる
2. 古いソケットに後から `data` が届いても、`onBytes` も生データも変わらない
3. 生データが空になり `onCapture(0, false)` が呼ばれる。上限（`full`）に達していても同じ
4. `hello(ok)` の後の `data` が `onBytes(bytes, at)` に渡り、生データはその分だけになる
5. 最初の `hello` が `gap` → `onError('pi-recover-gone')` の後に `onConnection('disconnected', 'pi-recover-gone')`。`pi-gap` は出ない
6. つなぎ直しに1回失敗 → 1秒後の再試行も同じ位置。そこで `gap` なら `pi-recover-gone`
7. 取り戻してつながった後、切断して再接続の `hello` が `gap` → `pi-gap`
8. 取り戻しの途中で［切断］し、つなぎ直した後の `gap` → `pi-gap`（目印が残らない）
9. `disconnected`、`connecting`、`reconnecting`、または `lastMeasurement` が `null` のときは、ソケットも生データも変えず、通知もしない
10. 再接続した直後（次の `clock` より前）は、前の `lastMeasurement` を使わず何もしない
11. `lastMeasurement` のない `clock` でも `onClock(now, null)` が呼ばれ、受信が続く

- [ ] **Step 2: 失敗を確認する** — `cd web && npx vitest run tests-ts/pi-source.test.ts`
- [ ] **Step 3: 実装する**

`lastMeasurement` は `clock` で更新し、`connected` を離れるたびに `null` にする。取り戻しの順番は設計書4.2の4。位置を変数に取ってから状態を変える。つなぎ直しは `checkNow()` の `connected` の場合と同じく `startReconnecting()` → `clearRetryTimer()` → `attemptReconnect()` を使う。`lastReceivedAt` を現在時刻にする。取り戻し中の目印は、最初の `hello`、`connect`、`disconnect`、`fail` で消す。

- [ ] **Step 4: `main.ts` をつなぐ** — `recover` は `activeSource === 'server'` のときだけ `pi.recover()` を呼ぶ。
- [ ] **Step 5: 確認してコミットする** — `cd web && npm run test:ts && npx tsc --noEmit`。`feat(web): resume from last measurement start`

### Task 3: ボタンと画面の状態

**Files:**
- Modify: `web/src/Ports.elm`, `web/src/Msg.elm`, `web/src/Main.elm`, `web/src/View.elm`, `web/src/Graph.elm`（`errorText`）, `web/src/styles.css`
- Test: `web/tests/MainTest.elm`

**Interfaces:**
- `FromJs` の `Clock Int (Maybe Int)`。`lastMeasurement` がない、`null`、または不正なら `Nothing` で、`Clock` 自体は有効
- `Ports.encodeRecover : Encode.Value`（`{ "tag": "recover" }`）
- `Msg` に `RecoverPressed`
- `Model.lastMeasurement : Maybe Int`、`Main.canRecover : Model -> Bool`、`ViewModel.canRecover : Bool`
- 画面のid: ボタン `recover-measurement`

- [ ] **Step 1: 失敗するテストを書く**

- サーバー接続、`Connected`、`Idle`、行なし、再生なしで `Clock 1000 (Just 0)` → `canRecover` が `True`（位置0でも出る）
- 条件を1つずつ欠く: USB、`Reconnecting`、`Clock 1000 Nothing`、`Armed`、`Measuring`、`Ended`、行あり、`playing` → `False`
- `connected` 以外の接続状態が届いたとき、および新しい接続を始めたとき → `lastMeasurement` が `Nothing`
- ［リセット］では `lastMeasurement` を消さない
- `RecoverPressed`: 条件を満たせば `Armed`、`startTime`・`lastDataTime` が `Nothing`。続く `reconnecting` → `connected` でも `Armed` のまま。条件を欠けばModelは変わらず `Cmd.none`
- `recover` の符号化が `{"tag":"recover"}`
- 取り戻した測定を、現在より1時間前の `at` を持つ `TimedBytes` で行ごとに受け取る → 時間切れにならず `Ended`（正常終了）、全行がそろう
- `pi-recover-gone` は `connected` で消える

- [ ] **Step 2: 失敗を確認する** — `cd web && npm run test:elm`
- [ ] **Step 3: 実装する**

`RecoverPressed` は `canRecover` を確かめてから `armModel` を呼び、`encodeRecover` を `Cmd.batch` で加える。表示は `#instructions` の「測定の手順」の下に、次の文言で出す。ボタンは既存の副次的な見た目（`plain`）を使う。

- 説明: `Piに直前の測定が残っています。`
- ボタン: `直前の測定を取り戻す`
- `pi-recover-gone`: `直前の測定は、サーバーに残っていませんでした。［接続］を押して、測定をやり直してください。`（行内のボタンは付けない）

- [ ] **Step 4: 確認してコミットする** — `cd web && npm test && npm run check && npm run build`。`feat(web): add recover last measurement button`

### Task 4: E2E

**Files:**
- Modify: `web/e2e/server.spec.ts`

`web/tests-ts/fixtures/full375.bin`（375行、3,000打点、先頭にMARKあり）を使う。新しいE2Eは既存の偽サーバーで動かし、固定の待ち時間を入れない。

- [ ] **Step 1: テストを書く**

1. 全データを送って完了 → 再読み込み → ボタンが出る → 押す → 375行、3,000打点、測定条件が戻る。再生したグラフと行のパスが一致する
2. 途中まで送る → 再読み込み → 押す → 残りを送る → 375行で正常終了
3. 待機せずに全データを送る → 押す → 表示される
4. ［リセット］→ 押す → 戻る。もう一度［リセット］→ 押す → 戻る
5. 測定前（次の `clock` を1回以上受け取った後）はボタンがない。グラフの表示中もない
6. `two_measurements.bin` を送って取り戻し、［生データ］を保存 → 2008バイト目以降と完全に一致する
7. ボタンはキーボード（TabとEnter）で押せる。文字のコントラスト比は4.5以上
8. ボタンが出た後に `/refuse?on=1`、押す、`/reset`（拒否も解除される）→ `pi-recover-gone` の文言が出る

- [ ] **Step 2: 全体を確認してコミットする** — `cd web && npm run build && npm run e2e`（既存も含め全件）。`test(web): cover recovering last measurement`

### Task 5: 文書

**Files:**
- Modify: `docs/superpowers/specs/2026-12-27-pi-relay-design.md`（35、153、282行付近）、`docs/superpowers/specs/2026-12-26-time-grapher-web-design.md`（332行付近）、`pi/README.md`（123行）、`docs/manual/index.html`、必要なら `docs/manual/manual.css` と `web/scripts/make-manual.mjs`、生成物

- [ ] **Step 1: 設計書6章のとおりに文書を直す**

取扱説明書の91行付近は、初回・更新後と、ふだん（`npm run preview` だけ）を分ける。97行付近は、［自動接続］が有効ならサーバーにも次回から自動でつながることを加える（USBの条件は今のまま）。戻せない場合は「Piの再起動・電源断」「ケーブルの抜き差し」「USB接続で測った測定」と書く。測定線とタイトルが戻らないことも書く。

- [ ] **Step 2: `cd web && npm run manual` でPDFを作り直し、10ページのままであることと、全ページの見た目を画像で確かめる**（はみ出し、欠け、重なり、余分な空白がないこと）
- [ ] **Step 3: 最終確認** — `pi` と `web` の両方で `npm test`、`npm run check`、`npm run build`、最後に `npm run e2e`。`git diff main -- web/src/serial.ts` が空であること
- [ ] **Step 4: コミットする** — `docs: explain recovering the last measurement`

## 完了の報告

agmsgで `claude` へ、最後のコミット、各テストの件数と結果、計画から変えた点、確認できなかった点を送る。Piへの配置と実機確認は、レビュー後に依頼者の許可を得てから行う。
