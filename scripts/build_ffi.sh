#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

echo "[ym-control] Building ym-ffi release library..."
cargo build --release -p ym-ffi

echo "[ym-control] Built artifacts in target/release/:"
ls -lh target/release/libym_ffi.* target/release/ym_ffi.* 2>/dev/null || true
