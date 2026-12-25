#!/usr/bin/env bash
set -euo pipefail

APP_DST="$HOME/Library/Input Methods/TransKey.app"
echo "==> Stopping TransKey..."
pkill -x TransKey 2>/dev/null || true
sleep 0.3

if [[ -d "$APP_DST" ]]; then
  echo "==> Removing $APP_DST..."
  rm -rf "$APP_DST"
  echo "✅ TransKey 已卸载。"
else
  echo "TransKey 未安装在 $APP_DST。"
fi
