$ErrorActionPreference = "Stop"

if (-not (Get-Command cloudflared -ErrorAction SilentlyContinue)) {
    Write-Host "未检测到 cloudflared，请先安装后再运行本脚本：" -ForegroundColor Yellow
    Write-Host "  winget install Cloudflare.cloudflared" -ForegroundColor Cyan
    Write-Host "或前往 https://developers.cloudflare.com/cloudflare-one/connections/connect-networks/downloads/ 下载。" -ForegroundColor Cyan
    exit 1
}

Write-Host "==========================================================" -ForegroundColor Green
Write-Host "  YM Control - Cloudflare Quick Tunnel (零服务器跨网)" -ForegroundColor Green
Write-Host "==========================================================" -ForegroundColor Green
Write-Host "1. 请保持本机（被控端）YM Control 打开，服务器保持默认 ws://127.0.0.1:21115/ws"
Write-Host "2. 启动后在下方日志中找到类似 https://xxxx.trycloudflare.com 的地址"
Write-Host "3. 把该地址粘贴到主控端的「设置 -> 信令/中继服务器」保存（v0.1.2 会自动转换为 wss://.../ws）"
Write-Host "4. 输入本机的 9 位设备控制码与访问密码即可跨网远程控制（按 Ctrl+C 停止隧道）"
Write-Host "==========================================================" -ForegroundColor Green
Write-Host ""

cloudflared tunnel --url http://127.0.0.1:21115
