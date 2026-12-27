#!/usr/bin/env bash
set -euo pipefail

if [ "$#" -ne 1 ]; then
  echo "使い方: $0 <ユーザー>@<ホスト>" >&2
  exit 2
fi

target=$1
repo_root=$(cd "$(dirname "$0")/../.." && pwd)

# 1. web と pi をビルドする
(cd "$repo_root/web" && npm ci && npm run build)
(cd "$repo_root/pi" && npm ci && npm run build)

# 2. 本番用の一式を一時フォルダに用意する
staging=$(mktemp -d)
trap 'rm -rf "$staging"' EXIT

mkdir -p "$staging/app"
cp "$repo_root/pi/dist/server.cjs" "$staging/app/server.cjs"
cp "$repo_root/pi/package.json" "$staging/app/package.json"
cp "$repo_root/pi/package-lock.json" "$staging/app/package-lock.json"
cp -R "$repo_root/web/dist" "$staging/web"
cp "$repo_root/pi/deploy/install.sh" "$staging/install.sh"
cp "$repo_root/pi/deploy/time-grapher.service" "$staging/time-grapher.service"

(cd "$staging/app" && npm ci --omit=dev --ignore-scripts)

# 3. arm64 向けのビルド済みバイナリがあることを確かめる
if [ ! -d "$staging/app/node_modules/@serialport/bindings-cpp/prebuilds/linux-arm64" ]; then
  echo "中止: @serialport/bindings-cpp に linux-arm64 の prebuild がありません" >&2
  exit 1
fi

# 4. ここで初めて Pi へ接続し、展開用のフォルダへ送る
ssh "$target" 'mkdir -p ~/.cache/time-grapher-deploy'
rsync -az --delete -e ssh "$staging/" "$target:~/.cache/time-grapher-deploy/"

# 5. install.sh を sudo で実行する（~ は sudo の前に展開される）
ssh -t "$target" 'sudo sh ~/.cache/time-grapher-deploy/install.sh'
