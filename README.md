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

## 平台能力矩阵（MVP）

| 平台 | 主控端（Viewer） | 被控端（Host） |
| :--- | :---: | :---: |
| Windows | ✅ Flutter 客户端 | ✅ `xcap` 抓屏 + `enigo` 键鼠注入 |
| macOS | ✅ Flutter 客户端 | ✅ `xcap` 抓屏 + `enigo` 键鼠注入（需授予屏幕录制/辅助功能权限） |
| Linux | ✅ Flutter 客户端 | ✅ `x11rb` X11 抓屏 + XTEST 注入（无 X11 自动回退虚拟屏） |
| Android | ✅ 触控直击 / 触控板双模式 | 🚧 Phase 2（`MediaProjection` + `AccessibilityService`） |
| iOS | ✅ 触控直击 / 触控板双模式 | 🚧 Phase 2（`ReplayKit` 共享画面；受 iOS 系统限制不支持第三方全局触控注入） |
| Web | ✅ 浏览器免安装直连 | — |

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
