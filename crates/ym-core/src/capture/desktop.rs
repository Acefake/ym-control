use std::sync::mpsc::{self, Receiver, SyncSender};
use std::thread;

use anyhow::Context;
use xcap::Monitor;
use ym_protocol::DisplayInfo;

use super::{CapturedFrame, ScreenCapturer};

/// Dedicated-thread wrapper around `xcap::Monitor` because Windows `HMONITOR` contains
/// a raw `*mut c_void` pointer (`!Send`). Keeping `Monitor` pinned to its creating thread
/// keeps `DesktopCapturer` safely `Send` with zero `unsafe` code.
pub struct DesktopCapturer {
    info: DisplayInfo,
    req_tx: SyncSender<()>,
    resp_rx: Receiver<anyhow::Result<CapturedFrame>>,
}

impl DesktopCapturer {
    pub fn new() -> anyhow::Result<Self> {
        let (init_tx, init_rx) = mpsc::channel::<anyhow::Result<DisplayInfo>>();
        let (req_tx, req_rx) = mpsc::sync_channel::<()>(0);
        let (resp_tx, resp_rx) = mpsc::sync_channel::<anyhow::Result<CapturedFrame>>(0);

        thread::Builder::new()
            .name("ym-desktop-capture".into())
            .spawn(move || {
                let mut monitors = match Monitor::all().context("failed to enumerate monitors") {
                    Ok(m) => m,
                    Err(err) => {
                        let _ = init_tx.send(Err(err));
                        return;
                    }
                };
                if monitors.is_empty() {
                    let _ = init_tx.send(Err(anyhow::anyhow!("no monitors found")));
                    return;
                }

                let index = monitors.iter().position(|m| m.is_primary()).unwrap_or(0);
                let monitor = monitors.swap_remove(index);
                let info = DisplayInfo {
                    index: index as u32,
                    name: monitor.name().to_owned(),
                    width: monitor.width().min(u16::MAX as u32) as u16,
                    height: monitor.height().min(u16::MAX as u32) as u16,
                    is_primary: monitor.is_primary(),
                    scale_factor: monitor.scale_factor(),
                };
                if init_tx.send(Ok(info)).is_err() {
                    return;
                }

                while req_rx.recv().is_ok() {
                    let result = capture_monitor(&monitor);
                    if resp_tx.send(result).is_err() {
                        break;
                    }
                }
            })
            .context("failed to spawn desktop capture worker thread")?;

        let info = init_rx
            .recv()
            .context("desktop capture thread exited during init")??;

        Ok(Self {
            info,
            req_tx,
            resp_rx,
        })
    }
}

fn capture_monitor(monitor: &Monitor) -> anyhow::Result<CapturedFrame> {
    let image = monitor
        .capture_image()
        .context("monitor capture_image failed")?;
    let width = image.width().min(u16::MAX as u32) as u16;
    let height = image.height().min(u16::MAX as u32) as u16;
    let rgba = image.as_raw();
    let pixel_count = width as usize * height as usize;
    let mut rgb = Vec::with_capacity(pixel_count * 3);

    let count = pixel_count.min(rgba.len() / 4);
    for i in 0..count {
        let s = i * 4;
        rgb.push(rgba[s]);
        rgb.push(rgba[s + 1]);
        rgb.push(rgba[s + 2]);
    }

    Ok(CapturedFrame { width, height, rgb })
}

impl ScreenCapturer for DesktopCapturer {
    fn display_info(&self) -> DisplayInfo {
        self.info.clone()
    }

    fn capture(&mut self) -> anyhow::Result<CapturedFrame> {
        self.req_tx
            .send(())
            .context("desktop capture worker thread stopped")?;
        let frame = self
            .resp_rx
            .recv()
            .context("desktop capture worker thread dropped response")??;
        self.info.width = frame.width;
        self.info.height = frame.height;
        Ok(frame)
    }
}
