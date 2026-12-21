use std::collections::HashMap;
use std::io::Write;
use std::sync::Arc;

use axum::{
    extract::State,
    http::{header, StatusCode},
    response::IntoResponse,
    routing::get,
    Json, Router,
};
use flate2::{write::GzEncoder, Compression};
use sha2::{Digest, Sha256};
use tokio::net::TcpListener;
use ym_core::updater::{
    check_for_update, compare_semver, current_platform_key, download_and_verify_asset,
    extract_binary_from_archive, PlatformAsset, UpdateManifest,
};
use zip::write::SimpleFileOptions;

struct MockReleaseState {
    base_url: String,
    tar_bytes: Vec<u8>,
    tar_sha256: String,
    zip_bytes: Vec<u8>,
    tampered_bytes: Vec<u8>,
}

fn sha256_hex(data: &[u8]) -> String {
    hex::encode(Sha256::digest(data))
}

fn make_tar_gz(binary_name: &str, contents: &[u8]) -> Vec<u8> {
    let mut gz = GzEncoder::new(Vec::new(), Compression::default());
    {
        let mut builder = tar::Builder::new(&mut gz);
        let mut header = tar::Header::new_gnu();
        header.set_size(contents.len() as u64);
        header.set_mode(0o755);
        header.set_cksum();
        builder
            .append_data(&mut header, format!("bundle/{binary_name}"), contents)
            .expect("append tar entry");
        builder.finish().expect("finish tar");
    }
    gz.finish().expect("finish gzip")
}

fn make_zip(binary_name: &str, contents: &[u8]) -> Vec<u8> {
    let cursor = std::io::Cursor::new(Vec::new());
    let mut writer = zip::ZipWriter::new(cursor);
    writer
        .start_file(binary_name, SimpleFileOptions::default())
        .expect("start zip entry");
    writer.write_all(contents).expect("write zip entry");
    writer.finish().expect("finish zip").into_inner()
}

#[test]
fn semver_comparison_handles_prefixes_and_multi_digit() {
    assert!(compare_semver("0.1.0", "0.2.0").is_lt());
    assert!(compare_semver("v0.2.0", "0.10.0").is_lt());
    assert!(compare_semver("1.0.0", "v1.0.0").is_eq());
    assert!(compare_semver("1.2.3-beta.1", "1.2.3").is_eq());
    assert!(compare_semver("2.0.0", "1.9.9").is_gt());
}

#[tokio::test]
async fn updater_check_verify_and_extract_archives() {
    let payload = b"#!/bin/sh\necho ym-control-updated\n";
    let tar_bytes = make_tar_gz("ym-host", payload);
    let tar_sha256 = sha256_hex(&tar_bytes);
    let zip_bytes = make_zip("ym-host.exe", payload);
    let zip_sha256 = sha256_hex(&zip_bytes);
    let mut tampered_bytes = tar_bytes.clone();
    tampered_bytes[0] ^= 0xff;

    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    let base_url = format!("http://{addr}");

    let state = Arc::new(MockReleaseState {
        base_url: base_url.clone(),
        tar_bytes,
        tar_sha256: tar_sha256.clone(),
        zip_bytes,
        tampered_bytes,
    });

    let app = Router::new()
        .route(
            "/latest.json",
            get(|State(s): State<Arc<MockReleaseState>>| async move {
                let mut assets = HashMap::new();
                assets.insert(
                    current_platform_key().to_owned(),
                    PlatformAsset {
                        name: "ym-control-v0.2.0.tar.gz".into(),
                        url: format!("{}/good.tar.gz", s.base_url),
                        sha256: s.tar_sha256.clone(),
                    },
                );
                Json(UpdateManifest {
                    version: "0.2.0".into(),
                    tag: "v0.2.0".into(),
                    published_at: Some("2026-12-21T00:00:00Z".into()),
                    release_url: format!("{}/releases/v0.2.0", s.base_url),
                    notes: "Test release notes".into(),
                    assets,
                })
            }),
        )
        .route(
            "/good.tar.gz",
            get(|State(s): State<Arc<MockReleaseState>>| async move {
                (
                    StatusCode::OK,
                    [(header::CONTENT_TYPE, "application/gzip")],
                    s.tar_bytes.clone(),
                )
                    .into_response()
            }),
        )
        .route(
            "/good.zip",
            get(|State(s): State<Arc<MockReleaseState>>| async move {
                (
                    StatusCode::OK,
                    [(header::CONTENT_TYPE, "application/zip")],
                    s.zip_bytes.clone(),
                )
                    .into_response()
            }),
        )
        .route(
            "/tampered.tar.gz",
            get(|State(s): State<Arc<MockReleaseState>>| async move {
                (
                    StatusCode::OK,
                    [(header::CONTENT_TYPE, "application/gzip")],
                    s.tampered_bytes.clone(),
                )
                    .into_response()
            }),
        )
        .with_state(state);

    let server_task = tokio::spawn(async move {
        let _ = axum::serve(listener, app).await;
    });

    let manifest_url = format!("{base_url}/latest.json");
    let check = check_for_update(&manifest_url, "0.1.0")
        .await
        .expect("check_for_update");
    assert!(check.has_update);
    assert_eq!(check.latest_version, "0.2.0");
    assert_eq!(check.notes, "Test release notes");
    let tar_asset = check.asset.expect("asset for current platform");

    let check_latest = check_for_update(&manifest_url, "0.2.0")
        .await
        .expect("check up to date");
    assert!(!check_latest.has_update);

    let tmp_dir = std::env::temp_dir().join(format!("ym-updater-test-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&tmp_dir);
    std::fs::create_dir_all(&tmp_dir).unwrap();

    // Valid tar.gz download + SHA-256 check + extraction
    let tar_path = tmp_dir.join("ym-control-v0.2.0.tar.gz");
    download_and_verify_asset(&tar_asset, &tar_path)
        .await
        .expect("download good tar.gz");
    let extracted_bin = tmp_dir.join("ym-host");
    extract_binary_from_archive(&tar_path, "ym-host", &extracted_bin).expect("extract tar.gz");
    assert_eq!(std::fs::read(&extracted_bin).unwrap(), payload);

    // Valid zip download + SHA-256 check + extraction
    let zip_asset = PlatformAsset {
        name: "ym-control-v0.2.0.zip".into(),
        url: format!("{base_url}/good.zip"),
        sha256: zip_sha256,
    };
    let zip_path = tmp_dir.join("ym-control-v0.2.0.zip");
    download_and_verify_asset(&zip_asset, &zip_path)
        .await
        .expect("download good zip");
    let extracted_exe = tmp_dir.join("ym-host.exe");
    extract_binary_from_archive(&zip_path, "ym-host.exe", &extracted_exe).expect("extract zip");
    assert_eq!(std::fs::read(&extracted_exe).unwrap(), payload);

    // Tampered archive must fail SHA-256 verification and delete partial file
    let bad_asset = PlatformAsset {
        name: "tampered.tar.gz".into(),
        url: format!("{base_url}/tampered.tar.gz"),
        sha256: tar_sha256,
    };
    let bad_path = tmp_dir.join("tampered.tar.gz");
    assert!(download_and_verify_asset(&bad_asset, &bad_path)
        .await
        .is_err());
    assert!(!bad_path.exists(), "tampered file must be removed");

    let _ = std::fs::remove_dir_all(&tmp_dir);
    server_task.abort();
}
