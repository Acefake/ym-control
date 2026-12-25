#!/usr/bin/env bash
set -euo pipefail

YM_REPO="${YM_REPO:-Acefake/ym-control}"
YM_WS_PORT="${YM_WS_PORT:-21115}"
YM_UDP_PORT="${YM_UDP_PORT:-21116}"
YM_INSTALL_DIR="${YM_INSTALL_DIR:-/usr/local/bin}"

MANIFEST_URL="https://github.com/${YM_REPO}/releases/latest/download/latest.json"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

echo "==> Fetching latest release manifest from ${MANIFEST_URL}"
curl -fsSL "${MANIFEST_URL}" -o "${TMP_DIR}/latest.json"

if command -v python3 >/dev/null 2>&1; then
  read -r ASSET_URL ASSET_SHA256 ASSET_VER < <(python3 - "${TMP_DIR}/latest.json" <<'PY'
import json, sys
data = json.load(open(sys.argv[1], encoding="utf-8"))
asset = data["assets"]["linux-x64"]
print(asset["url"], asset["sha256"], data.get("tag", ""))
PY
)
elif command -v jq >/dev/null 2>&1; then
  ASSET_URL="$(jq -r '.assets["linux-x64"].url' "${TMP_DIR}/latest.json")"
  ASSET_SHA256="$(jq -r '.assets["linux-x64"].sha256' "${TMP_DIR}/latest.json")"
  ASSET_VER="$(jq -r '.tag // ""' "${TMP_DIR}/latest.json")"
else
  echo "Error: python3 or jq is required to parse latest.json" >&2
  exit 1
fi

if [[ -z "${ASSET_URL}" || "${ASSET_URL}" == "null" ]]; then
  echo "Error: linux-x64 asset not found in latest.json" >&2
  exit 1
fi

echo "==> Downloading ym-server ${ASSET_VER}: ${ASSET_URL}"
TAR_PATH="${TMP_DIR}/ym-control-linux-x64.tar.gz"
curl -fsSL "${ASSET_URL}" -o "${TAR_PATH}"

echo "==> Verifying SHA-256 checksum"
ACTUAL_SHA="$(sha256sum "${TAR_PATH}" | awk '{print $1}')"
if [[ "${ACTUAL_SHA}" != "${ASSET_SHA256}" ]]; then
  echo "Error: SHA-256 mismatch! expected=${ASSET_SHA256} actual=${ACTUAL_SHA}" >&2
  exit 1
fi

tar -xzf "${TAR_PATH}" -C "${TMP_DIR}"
BIN_SRC="$(find "${TMP_DIR}" -type f -name ym-server | head -n 1)"
if [[ -z "${BIN_SRC}" ]]; then
  echo "Error: ym-server binary not found inside archive" >&2
  exit 1
fi

mkdir -p "${YM_INSTALL_DIR}"
install -m 0755 "${BIN_SRC}" "${YM_INSTALL_DIR}/ym-server"
echo "==> Installed ${YM_INSTALL_DIR}/ym-server"

if command -v systemctl >/dev/null 2>&1 && [[ "$(id -u)" -eq 0 ]]; then
  cat >/etc/systemd/system/ym-server.service <<UNIT
[Unit]
Description=YM Control Signaling and Zero-Knowledge Relay Server
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
ExecStart=${YM_INSTALL_DIR}/ym-server --ws-addr 0.0.0.0:${YM_WS_PORT} --udp-addr 0.0.0.0:${YM_UDP_PORT}
Restart=always
RestartSec=3
Environment=RUST_LOG=info

[Install]
WantedBy=multi-user.target
UNIT
  systemctl daemon-reload
  systemctl enable --now ym-server.service
  sleep 1
  systemctl --no-pager --full status ym-server.service || true
else
  echo "Note: systemd not available or not running as root."
  echo "Start manually with:"
  echo "  ${YM_INSTALL_DIR}/ym-server --ws-addr 0.0.0.0:${YM_WS_PORT} --udp-addr 0.0.0.0:${YM_UDP_PORT}"
fi

PUBLIC_IP="$(curl -fsS --max-time 3 https://api.ipify.org 2>/dev/null || hostname -I 2>/dev/null | awk '{print $1}' || echo '<YOUR_SERVER_IP>')"
HEALTH_OUT="$(curl -fsS --max-time 3 "http://127.0.0.1:${YM_WS_PORT}/health" 2>/dev/null || echo 'pending')"

echo ""
echo "=========================================================="
echo "  ym-server installed (${ASSET_VER})"
echo "  Health check : ${HEALTH_OUT}"
echo "  Client URL   : ws://${PUBLIC_IP}:${YM_WS_PORT}/ws"
echo "  Firewall     : allow TCP ${YM_WS_PORT} and UDP ${YM_UDP_PORT}"
echo ""
echo "  Optional HTTPS / wss:// reverse proxy with Caddy:"
echo "    your-domain.example.com {"
echo "        reverse_proxy 127.0.0.1:${YM_WS_PORT}"
echo "    }"
echo "  Then configure clients to: wss://your-domain.example.com/ws"
echo "=========================================================="
