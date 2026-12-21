# ym-control 架构与协议文档

本文档描述 `ym-control` v0.1 MVP 的线协议、端到端加密、延迟优化策略及后续演进路线。

## 1. 模块分层

1. **`ym-protocol`**：跨语言协议与加密基元（零平台依赖）。
2. **`ym-server`**：Axum WebSocket 信令与零知识二进制转发 + Tokio UDP 探测监听。
3. **`ym-core`**：可插拔的 `ScreenCapturer`、`VideoEncoder` / `VideoDecoder`、`InputInjector`，以及 `HostEngine` / `ViewerSession`。
4. **`ym-host`**：面向桌面的 CLI 被控端宿主程序（无显示环境可启用 `--virtual-display`）。
5. **`ym-ffi`**：导出 `ym_ffi_version`、`ym_generate_keypair`、`ym_derive_session_keys`、`ym_compute_password_proof`、`ym_encrypt_packet`、`ym_decrypt_packet` 的 C-ABI 库。
6. **`apps/ym_client`**：基于 Flutter 的跨平台主控端（桌面/移动/Web 共享一套 Dart 实现，原生端通过条件导出探测 `libym_ffi`）。

## 2. 端到端加密（E2E）

每次会话建立时：
1. Host 在 `HostRegister` 中注册本机 `X25519` 公钥。
2. Viewer 在 `ViewerConnect` 中携带临时 `X25519` 公钥。
3. `ym-server` 生成唯一 `session_id` 并交换双方公钥（`SessionOffer` / `SessionPaired`）。
4. 双方各自执行 `X25519` ECDH，使用 `HKDF-SHA256`（`salt = session_id UTF-8`, `info = "ym-control-v1-session-keys"`）派生 96 字节：
   - `0..32`: `c2h_key`（Viewer → Host）
   - `32..64`: `h2c_key`（Host → Viewer）
   - `64..96`: `auth_key`（用于计算密码摘要 `SHA256(auth_key || password)`）
5. 数据面每个包使用 `ChaCha20-Poly1305` AEAD 加密：
   - 线格式：`[version: 1B (0x01)][counter: 8B BE][ciphertext + 16B Poly1305 tag]`
   - Nonce：`[0, 0, 0, 0] || counter (8B BE)`
   - AAD：`[0x01]`
   - 接收方维护单调递增计数器检查，拒绝任何重放或乱序包。

## 3. 中继封包与数据包格式

中继二进制封包格式（Server 仅读取 `session_id` 并透传密文）：
`[session_id_len: u16 BE][session_id UTF-8][encrypted_payload]`

解密后的 `DataPacket` 首字节为类型标识：

| 类型 | 名称 | 编码方式 |
| :--- | :--- | :--- |
| `0x01` | `AuthRequest` | JSON |
| `0x02` | `AuthResponse` | JSON |
| `0x03` | `VideoFrame` | 26 字节二进制定长头 + 原始视频帧字节 |
| `0x04` | `Input` | JSON（`InputEvent`） |
| `0x05` | `Ping` | `client_timestamp_us: u64 BE` |
| `0x06` | `Pong` | `client_timestamp_us: u64 BE` + `host_timestamp_us: u64 BE` |
| `0x07` | `StreamConfig` | JSON |
| `0x08` | `ClipboardSync` | JSON |
| `0x09` | `Disconnect` | JSON |

`VideoFrame` 26 字节定长头（类型字节之后）：
- `0`: `codec: u8` (`1=JpegFull`, `2=JpegTile`, `3=H264`, `4=Hevc`, `5=Av1`)
- `1`: `is_keyframe: u8`
- `2..4`: `screen_width: u16 BE`
- `4..6`: `screen_height: u16 BE`
- `6..8`: `rect_x: u16 BE`
- `8..10`: `rect_y: u16 BE`
- `10..12`: `rect_w: u16 BE`
- `12..14`: `rect_h: u16 BE`
- `14..22`: `timestamp_us: u64 BE`
- `22..26`: `frame_seq: u32 BE`

## 4. 低延迟控制（MVP）与演进路线（Phase 2 / 3）

MVP 已实现的低延迟基础：
- 采集线程与网络发送之间采用容量为 2 的有界通道，慢网络自动丢弃旧帧，避免延迟堆积。
- `JpegVideoEncoder` 使用采样 FNV-1a 哈希检测静止画面，静止时零带宽占用。
- Flutter 端 `_decoding` 门控避免解码器积压，同时保证信令/控制流按严格顺序解密。

后续向 UU 远程 / Moonlight 级延迟（10～25 ms 内网）演进：
1. **传输升级（Phase 2）**：基于已预留的 UDP Rendezvous 探测端点，接入 `QUIC` / `WebRTC DataChannel` / 自定义 UDP+FEC 打洞直连，失败无缝回退 WS/TCP 中继。
2. **硬件编解码（Phase 2）**：在 `VideoEncoder` / `VideoDecoder` trait 后接入 NVENC / QSV / AMF / Apple VideoToolbox / Android MediaCodec（H.264 / H.265 / AV1），客户端通过 Flutter `Texture` 原生 GPU 零拷贝上屏。
3. **移动端被控端（Phase 3）**：Android 接入 `MediaProjection` + `AccessibilityService`（免 Root 触控）；iOS 接入 `ReplayKit` Broadcast Extension 屏幕共享。
4. **桌面高级能力（Phase 3）**：多屏切换、虚拟显示器/隐私屏、Wayland/PipeWire 采集与 `libei` 注入、双向音频、断点续传文件传输、系统级后台服务与开机自启。
