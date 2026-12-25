# ym-control

开源、无限制、可自建服务的跨平台远程桌面控制软件（**Rust 核心引擎 + Flutter 全端 UI**），面向 **Windows / macOS / Linux / iOS / Android / Web**。

> An open-source, self-hosted, restriction-free cross-platform remote desktop control MVP powered by a Rust core engine and a Flutter multi-platform client.

## 架构总览

```mermaid
flowchart LR
    Viewer["Flutter 客户端 (Win/Mac/iOS/Android/Web)"]
    Server["ym-server (自建信令 + 零知识中继 + UDP 探测)"]
    Host["ym-host (Rust 被控端)"]

    Viewer -- "WS 信令 + E2E 加密二进制帧" --> Server
    Host -- "WS 信令 + E2E 加密二进制帧" --> Server
    Host -. "UDP 端点探测 (P2P 打洞预留)" .-> Server
```

- **零知识端到端加密（E2E）**：`X25519` 密钥交换 + `HKDF-SHA256` 派生双向密钥与认证密钥 + `ChaCha20-Poly1305` AEAD（单调计数器防重放），自建中继服务器无法解密任何画面或键鼠指令。
- **二进制媒体帧头**：26 字节定长帧头 + 原始压缩帧字节（零 JSON/Base64 膨胀），静态画面自动哈希跳过编码。
- **多端兼容**：同一套协议与加密规范已通过 Rust/Dart 确定性测试向量互通验证。

## 目录结构

| 路径 | 说明 |
| :--- | :--- |
| `crates/ym-protocol` | 共享线协议、信令消息、`VideoFrameHeader`、E2E 加密库 |
| `crates/ym-server` | 自建信令服务、零知识二进制中继、UDP 端点探测服务 |
| `crates/ym-core` | 屏幕采集、JPEG 编解码、输入注入、`HostEngine`、`ViewerSession` |
| `crates/ym-host` | 被控端命令行程序（支持真实桌面采集与 `--virtual-display` 虚拟演示屏） |
| `crates/ym-ffi` | 面向原生客户端的 C-ABI 动态/静态库（含 `include/ym_ffi.h`） |
| `apps/ym_client` | Flutter 跨平台主控端（Windows / macOS / Linux / iOS / Android / Web） |
| `docker/` | `ym-server` 多阶段 Dockerfile 与 `docker-compose.yml` |
| `docs/ARCHITECTURE.md` | 详细协议规范、延迟拆解与下一阶段演进路线 |

## 快速开始（MVP 本地体验）

### 1. 一键启动自建服务端 + 虚拟被控端

```bash
# macOS / Linux
./scripts/run_demo.sh
```

```powershell
# Windows (PowerShell)
.\scripts\run_demo.ps1
```

脚本会启动：
- 信令 / 中继服务：`ws://127.0.0.1:21115/ws`（健康检查 `http://127.0.0.1:21115/health`）
- UDP 探测端口：`127.0.0.1:21116`
- 虚拟演示被控端：设备 ID `100 200 300`，访问密码 `demo1234`

> 提示：在 Windows / macOS / Linux 桌面上运行真实桌面控制时，直接运行：
> ```bash
> cargo run --release --bin ym-host -- --server ws://<服务器IP>:21115/ws
> ```
> 程序会自动生成 9 位设备 ID 与随机访问密码。

### 2. Docker 部署自建服务器

```bash
docker compose -f docker/docker-compose.yml up -d --build
```

开放端口：`21115/tcp`（WebSocket / HTTP 健康检查）与 `21116/udp`（UDP 探测）。

### 3. 启动 Flutter 客户端

```bash
cd apps/ym_client
flutter pub get
flutter run -d chrome   # 或 macos / windows / linux / android / ios
```

打开后输入服务器地址（默认 `ws://127.0.0.1:21115/ws`）、设备 ID `100 200 300` 和密码 `demo1234` 即可体验远程画面、光标互动、触控板模式、快捷键与实时 RTT / FPS / 码率监控。

## 跨网远程（含免费零服务器方案）

`v0.1.2` 已原生支持 **`wss://` TLS 加密连接**、地址自动补全（粘贴 `https://...` 自动转为 `wss://.../ws`）、服务器连通性测试、被控端诊断日志以及 Windows/macOS 系统托盘常驻。

跨设备或跨网使用时，**被控端与主控端需填入同一个共享信令服务器地址**（画面与键鼠全程端到端加密，服务器无法解密）：

1. **方案 A：免费云托管 `wss://`（无需购买 VPS，推荐长期使用）**
   - 在 [Render](https://render.com) 选择 **New → Blueprint**，导入本仓库（已提供 [render.yaml](render.yaml)，默认 `YM_DISABLE_UDP=true` 并自动适配 `$PORT`）。
   - 部署完成后会获得 `https://xxx.onrender.com`，两台设备在 **设置 → 自建信令 / 中继服务器** 中直接粘贴该地址保存即可（免费实例空闲约 15 分钟会休眠，重连时自动唤醒）。
2. **方案 B：零账号临时穿透（Cloudflare Quick Tunnel）**
   - 被控端保持 YM Control 打开（默认 `ws://127.0.0.1:21115/ws`），运行：
     - Windows：`.\scripts\quick_tunnel.ps1`
     - macOS / Linux：`./scripts/quick_tunnel.sh`
   - 把终端打印的 `https://xxx.trycloudflare.com` 填到主控端 **设置** 保存，即可直接跨网连接。
3. **方案 C：免费组网工具（Tailscale / EasyTier）**
   - 两台设备加入同一虚拟局域网，主控端填入 `ws://<被控端虚拟IP>:21115/ws`。
4. **方案 D：自有 Linux VPS 一键部署（含 `systemd` 开机自启 + SHA-256 校验）**
   ```bash
   curl -fsSL https://raw.githubusercontent.com/Acefake/ym-control/main/scripts/install_server.sh | sudo bash
   ```
   放行 `21115/tcp` 与 `21116/udp` 后，两台设备填入脚本打印的 `ws://<服务器IP>:21115/ws`（也可套 Caddy 反代升级为 `wss://域名/ws`）。

## 平台能力矩阵（MVP）

| 平台 | 主控端（Viewer） | 被控端（Host） |
| :--- | :---: | :---: |
| Windows | ✅ Flutter 客户端 | ✅ `xcap` 抓屏 + `enigo` 键鼠注入 |
| macOS | ✅ Flutter 客户端 | ✅ `xcap` 抓屏 + `enigo` 键鼠注入（需授予屏幕录制/辅助功能权限） |
| Linux | ✅ Flutter 客户端 | ✅ `x11rb` X11 抓屏 + XTEST 注入（无 X11 自动回退虚拟屏） |
| Android | ✅ 触控直击 / 触控板双模式 | 🚧 Phase 2（`MediaProjection` + `AccessibilityService`） |
| iOS | ✅ 触控直击 / 触控板双模式 | 🚧 Phase 2（`ReplayKit` 共享画面；受 iOS 系统限制不支持第三方全局触控注入） |
| Web | ✅ 浏览器免安装直连 | — |

## 下载预编译发行版（GitHub Releases）

每次推送 `v*` 标签或手动触发 `.github/workflows/release.yml` 后，CI 会自动构建并发布全平台安装包与便携版（含 `latest.json` 更新清单与 `SHA256SUMS.txt`）：

- **Windows 安装包（推荐）**：`ym-control-vX.Y.Z-windows-x64-setup.exe`（Inno Setup 安装向导，含桌面快捷方式、开始菜单与卸载程序）
- **Windows 便携版**：`ym-control-vX.Y.Z-windows-x64.zip`（解压即用）
- **macOS 安装镜像（推荐）**：`ym-control-vX.Y.Z-macos-arm64.dmg`（拖入 `Applications` 即可；已内置 `ym-host`/`ym-server`/`libym_ffi.dylib`）
- **macOS 便携版**：`ym-control-vX.Y.Z-macos-arm64.tar.gz`
- **Linux (`x64`)**：`ym-control-vX.Y.Z-linux-x64.tar.gz`（含 `ym-server`、`ym-host`、`libym_ffi.so`）
- **Android**：`ym-control-vX.Y.Z-android.apk`
- **Web**：`ym-control-vX.Y.Z-web.zip`

下载地址：[GitHub Releases](https://github.com/Acefake/ym-control/releases/latest)

### 在哪里查看「设备控制码」和「访问密码」？

安装并打开桌面端 **YM Control** 后，首页左侧的 **「允许控制本机」** 卡片就会直接显示：
- **本机设备控制码**（9 位数字，例如 `482 910 375`，点击旁边按钮一键复制）
- **访问密码**（支持显示/隐藏、一键复制、刷新随机密码、自定义密码）
- 桌面端会自动启动内置的 `ym-host` 被控服务（若服务器地址为默认 `ws://127.0.0.1:21115/ws` 还会自动拉起本机中继服务，并在顶部显示局域网其他设备可填写的 `ws://<本机IP>:21115/ws`）。

在另一台设备的 **YM Control** 右侧 **「控制远程设备」** 输入该设备控制码与访问密码即可连接。

## 自动更新

所有组件默认指向 `https://github.com/Acefake/ym-control/releases/latest/download/latest.json`，下载后强制执行 **SHA-256 校验**，防止损坏或篡改：

- **被控端 / 服务端 CLI（`ym-host` / `ym-server`）**：
  ```bash
  # 检查是否有新版本
  ym-host --check-update

  # 立即下载、校验并替换当前可执行文件
  ym-host --self-update

  # 启动时自动检测更新并重启切换（适合长期挂机）
  ym-host --auto-update --server ws://<服务器IP>:21115/ws

  # 自定义镜像源 / 私有发布源
  ym-host --update-url https://mirror.example.com/ym-control/latest.json --check-update
  ```
- **Flutter 客户端（`ym_client`）**：
  - 启动时默认后台静默检查更新，发现新版本会在首页顶部显示横幅，点击 **更新** 可查看更新日志并一键下载安装；
  - **Windows 安装版**：自动优先下载 `setup.exe` 并静默升级重启；便携版下载 `.zip` 原地替换重启；
  - **macOS**：下载并校验后替换 `.app` 并自动重启；
  - **Android**：下载并校验后通过 `FileProvider` 拉起系统 APK 安装器；
  - 可在 **设置 → 应用更新** 中关闭自动检查或替换为自定义 `latest.json` 地址。

## 开发与测试

```bash
# Rust 工作区测试与静态检查
cargo test --workspace
cargo clippy --workspace --all-targets -- -D warnings

# 构建 C-ABI FFI 库
./scripts/build_ffi.sh

# Flutter 分析、测试（含 Rust/Dart 加密向量互通测试）与 Web 构建
cd apps/ym_client
flutter analyze
flutter test
flutter build web --release
```

## 开源协议

[MIT License](LICENSE)
