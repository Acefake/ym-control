#!/usr/bin/env bash
set -euo pipefail

if ! command -v cloudflared >/dev/null 2>&1; then
  echo "cloudflared not found. Install it first:"
  echo "  macOS : brew install cloudflared"
  echo "  Linux : https://developers.cloudflare.com/cloudflare-one/connections/connect-networks/downloads/"
  exit 1
fi

echo "=========================================================="
echo "  YM Control - Cloudflare Quick Tunnel (Zero-Server WAN)"
echo "=========================================================="
echo "1. Keep YM Control open on this host with default ws://127.0.0.1:21115/ws"
echo "2. Copy the generated https://xxxx.trycloudflare.com URL below"
echo "3. Paste it into the controller's Settings -> Server URL (auto-converts to wss://.../ws)"
echo "4. Enter this host's 9-digit Control Code and Password to connect (Ctrl+C to stop)"
echo "=========================================================="
echo ""

exec cloudflared tunnel --url http://127.0.0.1:21115
