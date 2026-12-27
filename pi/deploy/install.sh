#!/bin/sh
set -eu

if ! command -v node >/dev/null 2>&1; then
  echo "node が見つかりません。先に nodejs をインストールしてください。" >&2
  exit 1
fi

node_major=$(node -p 'process.versions.node.split(".")[0]')
if [ "$node_major" -lt 20 ]; then
  echo "node 20 以上が必要です（現在: $(node --version)）" >&2
  exit 1
fi

if ! getent passwd time-grapher >/dev/null 2>&1; then
  useradd --system --user-group --home-dir /opt/time-grapher --shell /usr/sbin/nologin time-grapher
fi

if getent group dialout >/dev/null 2>&1; then
  usermod -aG dialout time-grapher
fi

deploy_dir=$(cd "$(dirname "$0")" && pwd)
install -d -m 0755 /opt/time-grapher
rsync -a --delete --chown=root:root "$deploy_dir/app/" /opt/time-grapher/app/
rsync -a --delete --chown=root:root "$deploy_dir/web/" /opt/time-grapher/web/
install -m 0644 "$deploy_dir/time-grapher.service" /etc/systemd/system/time-grapher.service

systemctl daemon-reload
systemctl enable time-grapher.service
systemctl restart time-grapher.service

port=80
if [ -f /etc/time-grapher.env ]; then
  value=$(sed -n 's/^[[:space:]]*PORT[[:space:]]*=[[:space:]]*//p' /etc/time-grapher.env | tail -n 1)
  value=$(printf '%s' "$value" | sed -e 's/[[:space:]]*$//' -e 's/^"//' -e 's/"$//' -e "s/^'//" -e "s/'$//")
  if [ -n "$value" ]; then
    port=$value
  fi
fi

deadline=$(( $(date +%s) + 15 ))
while [ "$(date +%s)" -le "$deadline" ]; do
  if node -e '
    const port = process.argv[1];
    fetch(`http://127.0.0.1:${port}/`, { signal: AbortSignal.timeout(2000) })
      .then((res) => res.text().then((body) => process.exit(res.ok && body.includes("time-grapher-source") ? 0 : 1)))
      .catch(() => process.exit(1));
  ' "$port"; then
    echo "time-grapher: http://127.0.0.1:${port}/ で画面を確認しました"
    exit 0
  fi
  sleep 0.5
done

echo "time-grapher: http://127.0.0.1:${port}/ が応答しませんでした" >&2
journalctl -u time-grapher -n 30 >&2 || true
exit 1
