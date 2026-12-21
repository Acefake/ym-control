pub mod capture;
pub mod codec;
pub mod host;
pub mod input;
pub mod transport;
pub mod updater;
pub mod viewer;

pub use capture::{
    create_default_capturer, CapturedFrame, ScreenCapturer, SyntheticCapturer, VirtualCursorState,
};
pub use codec::{
    DecodedFrame, EncodedFrame, JpegVideoDecoder, JpegVideoEncoder, VideoDecoder, VideoEncoder,
};
pub use host::{HostConfig, HostEngine};
pub use input::{create_default_injector, InputInjector, NoopInputInjector, RecordingInputInjector};
pub use transport::udp_p2p::probe_udp_endpoint;
pub use updater::{
    check_for_update, cleanup_old_binary, current_platform_key, download_and_verify_asset,
    extract_binary_from_archive, perform_self_update, replace_current_executable, PlatformAsset,
    UpdateCheckResult, UpdateManifest, DEFAULT_UPDATE_MANIFEST_URL,
};
pub use viewer::{ViewerConfig, ViewerEvent, ViewerSession};
