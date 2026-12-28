# Time Grapher

ウォッチテスタ WT-2000 のタイムグラフを、専用プリンターの代わりにブラウザで表示するアプリです。機械式時計の日差を画面で読み取り、画像の保存や印刷ができます。WT-2000 を PC に直接つなぐ USB 接続のほか、Raspberry Pi を中継して同じ LAN の PC から使うサーバー接続にも対応しています。

![測定が終わった画面。グラフに測定線を引き、計器に日差 +13.0 秒/日 と表示している](docs/manual/images/overview.png)

## できること

- WT-2000から届くデータを、測定しながらグラフに描く
- グラフに線を引いて、日差を読み取る
- 気に入った結果だけを、名前を付けてPNGで保存する。コピーと印刷もできる
- 25,200振動（7振動）の時計を、F=8.0 の測定から7振動で再計算して表示する
- 受信した生データを保存し、あとから再生する

USB接続では、測定データを端末の外へ送りません。サーバー接続では、同じLANの中だけで送ります。USB接続では、一度開けばオフラインでも使えます。

## 必要なもの

- WT-2000 と USB-シリアル変換ケーブル
- PC版の Chrome または Edge
- Node.js（アプリの準備と起動に使います）

## 使い始める

```bash
cd web
npm ci
npm run build
npm run preview
```

ブラウザで http://localhost:4173 を開きます。

Raspberry Pi を中継サーバーにして、同じ LAN の PC から使うこともできます。準備と配置は [pi/README.md](pi/README.md) を参照してください。

- **使い方:** [取扱説明書（PDF、A4で10ページ）](docs/manual/time-grapher-manual.pdf)
- **開発:** [web/README.md](web/README.md)
- **設計と通信の仕様:** [設計書](docs/superpowers/specs/2026-12-26-time-grapher-web-design.md)

## WT-2000について

WT-2000は[有限会社トゥロッシュ](https://www.troche.com/)の製品です。このアプリは個人が作った非公式のもので、同社とは関係ありません。このアプリについて、同社へ問い合わせないでください。

## ライセンス

[MIT License](LICENSE) © 2026 Yasuyuki Komatsubara

プログラムのほか、説明書、機器の写真、測定の記録（`captures/`）にも適用します。
