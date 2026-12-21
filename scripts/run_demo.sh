#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

echo "[ym-control] Building ym-server and ym-host..."
cargo build --bin ym-server --bin ym-host

cleanup() {
  echo ""
  echo "[ym-control] Stopping demo processes..."
  [[ -n "${HOST_PID:-}" ]] && kill "$HOST_PID" 2>/dev/null || true
  [[ -n "${SERVER_PID:-}" ]] && kill "$SERVER_PID" 2>/dev/null || true
}
trap cleanup EXIT INT TERM

./target/debug/ym-server --ws-addr 127.0.0.1:21115 --udp-addr 127.0.0.1:21116 &
SERVER_PID=$!

sleep 1

./target/debug/ym-host \
  --server ws://127.0.0.1:21115/ws \
  --udp-server 127.0.0.1:21116 \
  --device-id 100200300 \
  --password demo1234 \
  --name "Demo Virtual Host" \
  --virtual-display \
  --virtual-width 1280 \
  --virtual-height 720 \
  --fps 30 \
  --quality 70 &
HOST_PID=$!

echo ""
echo "[ym-control] Demo ready! Connect with ym_client:"
echo "  Server    : ws://127.0.0.1:21115/ws"
echo "  Device ID : 100 200 300"
echo "  Password  : demo1234"
echo "Press Ctrl+C to stop."

wait
