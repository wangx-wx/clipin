#!/usr/bin/env bash
set -euo pipefail

# 真实 Clipin.app 自动化压测脚本：
# 构建 Release 包 -> 启动内置 --stress-test 模式 -> 外部 vmmap / heap / leaks 采样 -> 自动反注册并清理临时包。
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

APP_PATH="$ROOT_DIR/dist/Clipin.app"
BIN_PATH="$APP_PATH/Contents/MacOS/Clipin"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
OUT_LOG="$(mktemp -t clipin-stress-log)"

cleanup() {
    if [[ -n "${APP_PID:-}" ]] && kill -0 "$APP_PID" 2>/dev/null; then
        kill "$APP_PID" 2>/dev/null || true
    fi
    "$LSREGISTER" -u "$APP_PATH" 2>/dev/null || true
    rm -rf "$APP_PATH" "$OUT_LOG"
}
trap cleanup EXIT

echo "==> Building Release Clipin.app..."
bash scripts/build.sh >/dev/null

echo "==> Launching real Clipin.app in --stress-test mode ($*)..."
"$BIN_PATH" --stress-test "$@" >"$OUT_LOG" 2>&1 &
APP_PID=$!

TAIL_PID=""
tail -f "$OUT_LOG" &
TAIL_PID=$!

LEAKS_CHECKED=0
while kill -0 "$APP_PID" 2>/dev/null; do
    if [[ "$LEAKS_CHECKED" -eq 0 ]] && grep -q "AUDIT_SETTLE_BEGIN" "$OUT_LOG" 2>/dev/null; then
        LEAKS_CHECKED=1
        sleep 2
        echo "==> Running Apple heap & leaks check during settle window (PID=$APP_PID)..."
        echo "--- heap (target classes) ---"
        heap "$APP_PID" 2>&1 | grep -E 'COUNT|PinPanelController|EditorController|HistoryPanelController|PinView|EditorView|NSImage|CGImage|NSBitmapImageRep' | head -n 25 || true
        echo "--- leaks summary ---"
        leaks "$APP_PID" 2>&1 | grep -E 'Process |leaks for|total leaked|ROOT LEAK' | head -n 20 || true
    fi
    sleep 1
done

wait "$APP_PID"
EXIT_CODE=$?
kill "$TAIL_PID" 2>/dev/null || true
wait "$TAIL_PID" 2>/dev/null || true
echo "==> Stress test finished (exit=$EXIT_CODE), dist/Clipin.app cleaned."
exit "$EXIT_CODE"
