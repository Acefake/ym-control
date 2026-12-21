use std::cmp::Ordering;
use std::collections::HashMap;
use std::fs::{self, File};
use std::io::{self, Write};
use std::path::{Path, PathBuf};
use std::time::Duration;

use anyhow::Context;
use flate2::read::GzDecoder;
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use tar::Archive;
use zip::ZipArchive;

pub const DEFAULT_UPDATE_MANIFEST_URL: &str =
    "https://github.com/Acefake/ym-control/releases/latest/download/latest.json";

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct PlatformAsset {
    pub name: String,
    pub url: String,
    pub sha256: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct UpdateManifest {
    pub version: String,
    pub tag: String,
    #[serde(default)]
    pub published_at: Option<String>,
    pub release_url: String,
    #[serde(default)]
    pub notes: String,
    #[serde(default)]
    pub assets: HashMap<String, PlatformAsset>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct UpdateCheckResult {
    pub current_version: String,
    pub latest_version: String,
    pub has_update: bool,
    pub release_url: String,
    pub notes: String,
    pub asset: Option<PlatformAsset>,
}

pub fn current_platform_key() -> &'static str {
    match (std::env::consts::OS, std::env::consts::ARCH) {
        ("windows", "x86_64") => "windows-x64",
        ("macos", "aarch64") => "macos-arm64",
        ("macos", "x86_64") => "macos-x64",
        ("linux", "x86_64") => "linux-x64",
        ("linux", "aarch64") => "linux-arm64",
        _ => "unknown",
    }
}

fn parse_semver_triplet(raw: &str) -> (u64, u64, u64) {
    let trimmed = raw.trim().trim_start_matches(['v', 'V']);
    let core = trimmed
        .split(['-', '+'])
        .next()
        .unwrap_or(trimmed);
    let mut parts = core.split('.');
    let major = parts.next().and_then(|s| s.parse::<u64>().ok()).unwrap_or(0);
    let minor = parts.next().and_then(|s| s.parse::<u64>().ok()).unwrap_or(0);
    let patch = parts.next().and_then(|s| s.parse::<u64>().ok()).unwrap_or(0);
    (major, minor, patch)
}

pub fn compare_semver(current: &str, latest: &str) -> Ordering {
    parse_semver_triplet(current).cmp(&parse_semver_triplet(latest))
}

fn build_http_client(current_version: &str, timeout: Duration) -> anyhow::Result<reqwest::Client> {
    reqwest::Client::builder()
        .user_agent(format!("ym-control/{current_version}"))
        .timeout(timeout)
        .build()
        .context("failed to build HTTP client for updater")
}

pub async fn check_for_update(
    manifest_url: &str,
    current_version: &str,
) -> anyhow::Result<UpdateCheckResult> {
    let client = build_http_client(current_version, Duration::from_secs(15))?;
    let resp = client
        .get(manifest_url)
        .send()
        .await
        .with_context(|| format!("failed to fetch update manifest from {manifest_url}"))?
        .error_for_status()
        .with_context(|| format!("update manifest server returned error for {manifest_url}"))?;

    let manifest: UpdateManifest = resp
        .json()
        .await
        .context("failed to parse update manifest JSON")?;

    let has_update = compare_semver(current_version, &manifest.version).is_lt();
    let asset = manifest.assets.get(current_platform_key()).cloned();

    Ok(UpdateCheckResult {
        current_version: current_version.trim_start_matches(['v', 'V']).to_owned(),
        latest_version: manifest.version.trim_start_matches(['v', 'V']).to_owned(),
        has_update,
        release_url: manifest.release_url,
        notes: manifest.notes,
        asset,
    })
}

pub async fn download_and_verify_asset(
    asset: &PlatformAsset,
    dest_path: &Path,
) -> anyhow::Result<()> {
    let client = build_http_client(env!("CARGO_PKG_VERSION"), Duration::from_secs(300))?;
    let mut resp = client
        .get(&asset.url)
        .send()
        .await
        .with_context(|| format!("failed to download update asset from {}", asset.url))?
        .error_for_status()
        .with_context(|| format!("download server returned error for {}", asset.url))?;

    if let Some(parent) = dest_path.parent() {
        fs::create_dir_all(parent).ok();
    }

    let mut file = File::create(dest_path)
        .with_context(|| format!("failed to create {}", dest_path.display()))?;
    let mut hasher = Sha256::new();

    let download_res: anyhow::Result<()> = async {
        while let Some(chunk) = resp.chunk().await.context("failed reading asset chunk")? {
            file.write_all(&chunk)
                .with_context(|| format!("failed writing {}", dest_path.display()))?;
            hasher.update(&chunk);
        }
        file.flush()?;
        Ok(())
    }
    .await;

    if let Err(err) = download_res {
        drop(file);
        let _ = fs::remove_file(dest_path);
        return Err(err);
    }
    drop(file);

    let actual_hex = hex::encode(hasher.finalize());
    let expected_hex = asset.sha256.trim().to_ascii_lowercase();
    if expected_hex.is_empty() || actual_hex != expected_hex {
        let _ = fs::remove_file(dest_path);
        anyhow::bail!(
            "SHA-256 verification failed for {}: expected {expected_hex}, got {actual_hex}",
            asset.name
        );
    }

    Ok(())
}

pub fn extract_binary_from_archive(
    archive_path: &Path,
    binary_name: &str,
    dest_path: &Path,
) -> anyhow::Result<()> {
    let lower_name = archive_path
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or_default()
        .to_ascii_lowercase();

    let mut found = false;

    if lower_name.ends_with(".zip") {
        let file = File::open(archive_path)
            .with_context(|| format!("failed to open zip {}", archive_path.display()))?;
        let mut archive = ZipArchive::new(file)
            .with_context(|| format!("invalid zip archive {}", archive_path.display()))?;
        for i in 0..archive.len() {
            let mut entry = archive.by_index(i)?;
            if entry.is_dir() {
                continue;
            }
            let entry_base = Path::new(entry.name())
                .file_name()
                .and_then(|n| n.to_str());
            if entry_base == Some(binary_name) {
                let mut out = File::create(dest_path)
                    .with_context(|| format!("failed to create {}", dest_path.display()))?;
                io::copy(&mut entry, &mut out)?;
                out.flush()?;
                found = true;
                break;
            }
        }
    } else if lower_name.ends_with(".tar.gz") || lower_name.ends_with(".tgz") {
        let file = File::open(archive_path)
            .with_context(|| format!("failed to open tarball {}", archive_path.display()))?;
        let gz = GzDecoder::new(file);
        let mut archive = Archive::new(gz);
        for entry_res in archive.entries()? {
            let mut entry = entry_res?;
            let path = entry.path()?;
            let entry_base = path.file_name().and_then(|n| n.to_str());
            if entry.header().entry_type().is_file() && entry_base == Some(binary_name) {
                let mut out = File::create(dest_path)
                    .with_context(|| format!("failed to create {}", dest_path.display()))?;
                io::copy(&mut entry, &mut out)?;
                out.flush()?;
                found = true;
                break;
            }
        }
    } else {
        anyhow::bail!("unsupported archive format: {}", archive_path.display());
    }

    if !found {
        let _ = fs::remove_file(dest_path);
        anyhow::bail!(
            "binary '{binary_name}' not found inside archive {}",
            archive_path.display()
        );
    }

    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let mut perms = fs::metadata(dest_path)?.permissions();
        perms.set_mode(0o755);
        fs::set_permissions(dest_path, perms)?;
    }

    Ok(())
}

fn old_binary_path(current_exe: &Path) -> PathBuf {
    let mut os = current_exe.as_os_str().to_os_string();
    os.push(".old");
    PathBuf::from(os)
}

pub fn cleanup_old_binary() {
    if let Ok(exe) = std::env::current_exe() {
        let old = old_binary_path(&exe);
        if old.exists() {
            let _ = fs::remove_file(&old);
        }
    }
}

pub fn replace_current_executable(new_binary_path: &Path) -> anyhow::Result<PathBuf> {
    let current_exe =
        std::env::current_exe().context("failed to determine current executable path")?;
    let old_exe = old_binary_path(&current_exe);

    if old_exe.exists() {
        let _ = fs::remove_file(&old_exe);
    }

    #[cfg(target_os = "windows")]
    {
        fs::rename(&current_exe, &old_exe).with_context(|| {
            format!(
                "failed to move running executable {} to {}",
                current_exe.display(),
                old_exe.display()
            )
        })?;
        if let Err(err) = fs::rename(new_binary_path, &current_exe) {
            let _ = fs::rename(&old_exe, &current_exe);
            return Err(err).with_context(|| {
                format!(
                    "failed to move new executable {} into {}",
                    new_binary_path.display(),
                    current_exe.display()
                )
            });
        }
    }

    #[cfg(not(target_os = "windows"))]
    {
        fs::rename(new_binary_path, &current_exe).with_context(|| {
            format!(
                "failed to replace {} with {}",
                current_exe.display(),
                new_binary_path.display()
            )
        })?;
    }

    Ok(current_exe)
}

pub async fn perform_self_update(
    manifest_url: &str,
    current_version: &str,
    binary_base_name: &str,
) -> anyhow::Result<Option<String>> {
    let check = check_for_update(manifest_url, current_version).await?;
    if !check.has_update {
        return Ok(None);
    }

    let asset = check.asset.with_context(|| {
        format!(
            "no release asset available for platform '{}' in v{}",
            current_platform_key(),
            check.latest_version
        )
    })?;

    let current_exe =
        std::env::current_exe().context("failed to determine current executable path")?;
    let exe_dir = current_exe
        .parent()
        .context("current executable has no parent directory")?;

    let archive_path = std::env::temp_dir().join(format!(
        "ym-update-{}-{}",
        std::process::id(),
        asset.name
    ));
    let staged_binary = exe_dir.join(format!("{binary_base_name}.new"));

    let binary_name = if cfg!(target_os = "windows") {
        format!("{binary_base_name}.exe")
    } else {
        binary_base_name.to_owned()
    };

    let result: anyhow::Result<()> = async {
        download_and_verify_asset(&asset, &archive_path).await?;
        extract_binary_from_archive(&archive_path, &binary_name, &staged_binary)?;
        replace_current_executable(&staged_binary)?;
        Ok(())
    }
    .await;

    let _ = fs::remove_file(&archive_path);
    if result.is_err() {
        let _ = fs::remove_file(&staged_binary);
    }
    result?;

    Ok(Some(check.latest_version))
}
