# Raspberry Pi 中継サーバー

WT-2000 を Raspberry Pi 4B につなぎ、同じ LAN の PC のブラウザから測定できるようにするための準備と配置の手順です。サーバーは電文の意味を解釈せず、受信データをディスクに保存しません。解析、測定状態、描画は今までどおりブラウザ（Elm）で行います。

## 用意するもの

- Raspberry Pi 4B と microSD カード
- WT-2000 と USB-シリアル変換ケーブル
- 同じ LAN につながった Mac（配置に使います）
- 公開鍵認証で SSH できるようにした Pi

## 1. Raspberry Pi OS Lite を書き込む

Raspberry Pi Imager で Raspberry Pi OS Lite（64-bit）を microSD カードに書き込みます。Imager の設定画面を開き、書き込む前に次を設定します。

- ホスト名: `timegrapher`（例）
- ユーザー名とパスワード
- Wi-Fi（使う場合）
- SSH を有効にし、公開鍵認証を設定する

画面はつながずに起動します。安定のため、可能なら有線 LAN を使ってください。

## 2. SSH で入り、OS と必要なパッケージを入れる

```bash
ssh <ユーザー>@timegrapher.local
sudo apt update
sudo apt full-upgrade -y
sudo apt install -y nodejs rsync
node --version
```

`node --version` が v20 以上であることを確認します。

## 3. ModemManager を止める

`ModemManager` が動いていると、シリアルポートを勝手に開いたり、文字を送ったりすることがあります。

```bash
systemctl status ModemManager
```

動いている場合は、止めて起動時にも動かないようにします。

```bash
sudo systemctl disable --now ModemManager
```

## 4. Mac から配置する

リポジトリのフォルダで、配置先のユーザーとホストを指定して実行します。

```bash
pi/deploy/deploy.sh <ユーザー>@timegrapher.local
```

このスクリプトは、`web` と `pi` で `npm ci` と `npm run build` を行い、本番用の `app/` と `web/` を一時フォルダに用意します。`@serialport/bindings-cpp` の `linux-arm64` 向けビルド済みバイナリがあることを確認してから Pi へ接続し、`~/.cache/time-grapher-deploy/` へ `rsync -az --delete` で送ります。最後に Pi 上で `sudo sh ~/.cache/time-grapher-deploy/install.sh` を実行し、`/opt/time-grapher` への配置、サービスの登録と再起動、画面の応答確認を行います。

- 接続先は `<ユーザー>@<ホスト>` の形で指定します。`.local` で名前が解決できない場合は、ルーターで調べた Pi の IP アドレスを使ってください。
- `/etc/time-grapher.env` は作成も変更もしません。設定を変えたいときは、下の「設定」を参照して手動で編集し、サービスを再起動してください。

## 5. ブラウザで開く

同じ LAN の PC の Chrome で、次を開きます。

```text
http://timegrapher.local/
```

Pi から配信された画面では、接続先は自動的に「サーバー」になります。開いたら［測定待機］を押し、WT-2000 のある静かな場所へ移動して赤ボタンを押します。

PC で開いた Time Grapher から使う場合は、［接続］または［測定待機］を押し、接続先に「サーバー」を選んでアドレスに `timegrapher.local` を入力します。

`.local` で開けない場合は、ルーターで調べた Pi の IP アドレスを使って `http://<PiのIPアドレス>/` を開いてください。macOS では、Chrome にローカルネットワークの利用を許可する必要がある場合があります。「システム設定 > プライバシーとセキュリティ > ローカルネットワーク」で Chrome を許可します。

## 更新する

同じ手順で `deploy.sh` をもう一度実行します。`web` と `pi` をビルドし直し、Pi の `/opt/time-grapher` を置き換えます。`/etc/time-grapher.env` は変わりません。

## 状態とログを見る

```bash
systemctl status time-grapher
journalctl -u time-grapher -f
```

ログには、ポートの状態（`ready` / `missing` / `ambiguous` / `error`）、接続、切断だけが出ます。受信データは出ません。`journalctl` で権限が必要な場合は `sudo` を付けてください。

## 設定する（SERIAL_PATH と PORT）

設定は任意の `/etc/time-grapher.env` に書きます。`deploy.sh` と `install.sh` はこのファイルを作成も変更もしません。設定したら、サービスを再起動します。

```bash
sudo nano /etc/time-grapher.env
```

例:

```text
SERIAL_PATH=/dev/serial/by-id/<変換ケーブルのID>
PORT=8080
```

```bash
sudo systemctl restart time-grapher
```

- `PORT`: 初期値は `80` です。別のポートにした場合は、ブラウザで `http://timegrapher.local:<PORT>/` のようにポートを付けます。
- `SERIAL_PATH`: 初期値は `/dev/serial/by-id/` の中から見つかったポートです。変換ケーブルが複数見つかるときや、特定のポートを使いたいときに指定します。1つだけ見つかっている場合は通常不要です。

## 困ったとき

- **`.local` で開けない:** ルーターで調べた Pi の IP アドレスで開きます。macOS では Chrome にローカルネットワークの利用を許可します。
- **ケーブルが見つからない:** Pi で `ls -l /dev/serial/by-id/` を実行し、変換ケーブルのポートが1本だけ出ることを確認します。何も出ないときは USB 接続と変換ケーブルを確認します。複数出るときは `SERIAL_PATH` を設定します。
- **ポートが開かない・機器が `missing` のまま:** `systemctl status ModemManager` で動いていないか確認します。動いていれば `sudo systemctl disable --now ModemManager` で止めて、`sudo systemctl restart time-grapher` を実行します。

## 注意

このサーバーにはログインも HTTPS もありません。同じ LAN にいる人は、画面と測定データを見られます。ルーターでポートを外へ公開せず、信頼できる LAN の中だけで使ってください。

## 制限

- ページを再読み込みしたりタブを閉じたりして測定結果が消えても、サーバー接続では、グラフがないときに表示される［直前の測定を取り戻す］ボタンで、Piに残っている直前の1回の測定を戻せます。Piの再起動・電源断の後、ケーブルを抜き差しした後、USB接続で測った測定は戻せません。測定線とタイトルは戻りません。
- サーバー接続では、`serialport` がフレーミングエラーを通知しないため、USB 接続で出ていた `serial-error` の警告は出ません。電文の乱れは解析器の警告で分かります。
- Pi から開いた画面では、HTTP 接続のため［コピー］は使えません。Service Worker も登録されないため、オフライン起動は使えません。［保存］、印刷、設定の記憶、生データの保存と再生は使えます。

## 実機で確かめること

次は自動テストでは確認できません。実機と Raspberry Pi で確認してください。

- [ ] 1. 変換ケーブルが Pi で認識され、`/dev/serial/by-id/` に出る。
- [ ] 2. PC で待機し、赤ボタンを押して、自動停止まで測定できる。
- [ ] 3. 測定中に PC をスリープさせ、測定が終わってから復帰しても、全体が表示される。
- [ ] 4. 測定中にケーブルを抜くと切断と表示され、挿し直した後に［再接続］できる。
- [ ] 5. Pi の電源を入れ直すと、何も操作しなくても使える状態に戻る。
- [ ] 6. PC に直接つなぎ、接続先を USB にして今までどおり測定できる。
- [ ] 7. PC の `localhost` で開いた画面から、接続先をサーバーにして測定できる。
- [ ] 8. サーバー接続で測定の途中にタブを閉じ、開き直して［直前の測定を取り戻す］を押し、自動停止まで描ける。
