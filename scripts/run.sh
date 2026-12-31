#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
bash scripts/build.sh
# 先退出旧实例，确保跑的是新构建（权限也按新签名重新判定）。
pkill -x Clipin 2>/dev/null || true
sleep 0.3
open dist/Clipin.app
