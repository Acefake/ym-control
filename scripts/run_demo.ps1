$ErrorActionPreference = "Stop"

$RootDir = Split-Path -Parent $PSScriptRoot
Set-Location $RootDir

Write-Host "[ym-control] Building ym-server and ym-host..." -ForegroundColor Cyan
cargo build --bin ym-server --bin ym-host
if ($LASTEXITCODE -ne 0) {
    exit $LASTEXITCODE
}

$ServerExe = Join-Path $RootDir "target\debug\ym-server.exe"
$HostExe = Join-Path $RootDir "target\debug\ym-host.exe"

$ServerProc = $null
$HostProc = $null

try {
    $ServerProc = Start-Process -FilePath $ServerExe `
        -ArgumentList "--ws-addr", "127.0.0.1:21115", "--udp-addr", "127.0.0.1:21116" `
        -NoNewWindow -PassThru

    Start-Sleep -Seconds 1

    $HostProc = Start-Process -FilePath $HostExe `
        -ArgumentList @(
            "--server", "ws://127.0.0.1:21115/ws",
            "--udp-server", "127.0.0.1:21116",
            "--device-id", "100200300",
            "--password", "demo1234",
            "--name", "Demo Virtual Host",
            "--virtual-display",
            "--virtual-width", "1280",
            "--virtual-height", "720",
            "--fps", "30",
            "--quality", "70"
        ) `
        -NoNewWindow -PassThru

    Write-Host ""
    Write-Host "[ym-control] Demo ready! Connect with ym_client:" -ForegroundColor Green
    Write-Host "  Server    : ws://127.0.0.1:21115/ws"
    Write-Host "  Device ID : 100 200 300"
    Write-Host "  Password  : demo1234"
    Write-Host "Press Ctrl+C to stop."

    while (-not $ServerProc.HasExited -and -not $HostProc.HasExited) {
        Start-Sleep -Milliseconds 500
    }
}
finally {
    Write-Host ""
    Write-Host "[ym-control] Stopping demo processes..." -ForegroundColor Yellow
    if ($HostProc -and -not $HostProc.HasExited) {
        Stop-Process -Id $HostProc.Id -Force -ErrorAction SilentlyContinue
    }
    if ($ServerProc -and -not $ServerProc.HasExited) {
        Stop-Process -Id $ServerProc.Id -Force -ErrorAction SilentlyContinue
    }
}
