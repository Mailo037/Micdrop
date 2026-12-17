use reqwest::Client;
use semver::Version;
use serde::Deserialize;
use sha2::{Digest, Sha256};
use std::io::Write;

const API: &str = "https://api.github.com/repos/Mailo037/Micdrop/releases?per_page=50";
const DOWNLOAD: &str = "https://github.com/Mailo037/Micdrop/releases/download/";
const ASSET: &str = if cfg!(windows) {
    "Micdrop.exe"
} else {
    "Micdrop-Linux.tar.gz"
};
const LIMIT: usize = 128 * 1024 * 1024;
const NETWORK: &str = "GitHub unavailable. Try again later.";
#[derive(Deserialize)]
struct Release {
    tag_name: String,
    draft: bool,
    assets: Vec<Asset>,
}
#[derive(Deserialize)]
struct Asset {
    name: String,
    browser_download_url: String,
    digest: Option<String>,
    size: usize,
}

fn client() -> Result<Client, String> {
    Client::builder()
        .user_agent("Micdrop desktop")
        .https_only(true)
        .timeout(std::time::Duration::from_secs(60))
        .build()
        .map_err(|_| NETWORK.into())
}
fn newest(releases: Vec<Release>) -> Option<(Version, Asset)> {
    let current = Version::parse(env!("CARGO_PKG_VERSION")).unwrap();
    releases
        .into_iter()
        .filter(|r| !r.draft)
        .filter_map(|r| {
            let version = Version::parse(r.tag_name.trim_start_matches('v')).ok()?;
            if version <= current {
                return None;
            }
            let expected = format!("{DOWNLOAD}{}/{ASSET}", r.tag_name);
            let asset = r.assets.into_iter().find(|a| {
                a.name == ASSET
                    && a.browser_download_url == expected
                    && a.size > 0
                    && a.size <= LIMIT
            })?;
            Some((version, asset))
        })
        .max_by(|a, b| a.0.cmp(&b.0))
}
async fn latest(c: &Client) -> Result<Option<(Version, Asset)>, String> {
    let releases = c
        .get(API)
        .send()
        .await
        .and_then(|r| r.error_for_status())
        .map_err(|_| NETWORK)?
        .json()
        .await
        .map_err(|_| NETWORK)?;
    Ok(newest(releases))
}
#[tauri::command]
pub async fn check_update() -> Result<Option<String>, String> {
    Ok(latest(&client()?).await?.map(|(v, _)| v.to_string()))
}
fn verified(data: &[u8], asset: &Asset) -> bool {
    asset.size == data.len()
        && asset.digest.as_deref() == Some(&format!("sha256:{}", hex::encode(Sha256::digest(data))))
}

#[cfg(target_os = "linux")]
fn executable(bytes: &[u8]) -> std::io::Result<Vec<u8>> {
    use std::io::Read;
    let mut archive =
        tar::Archive::new(flate2::read::GzDecoder::new(bytes).take((LIMIT * 2) as u64));
    for e in archive.entries()? {
        let mut file = e?;
        if file.path()?.as_ref() == std::path::Path::new("micdrop-linux-x86_64")
            && file.header().entry_type().is_file()
            && file.size() <= LIMIT as u64
        {
            let mut out = Vec::new();
            file.read_to_end(&mut out)?;
            if out.starts_with(b"\x7fELF") {
                return Ok(out);
            }
        }
    }
    Err(std::io::Error::other("Missing Linux executable"))
}
#[cfg(not(target_os = "linux"))]
fn executable(bytes: &[u8]) -> std::io::Result<Vec<u8>> {
    if bytes.starts_with(b"MZ") {
        Ok(bytes.to_vec())
    } else {
        Err(std::io::Error::other("Invalid Windows executable"))
    }
}

#[tauri::command]
pub async fn install_update(
    version: String,
    app: tauri::AppHandle,
    state: tauri::State<'_, crate::Shared>,
) -> Result<(), String> {
    if !cfg!(target_arch = "x86_64") {
        return Err("Only x64 updates are supported.".into());
    }
    let c = client()?;
    let (v, asset) = latest(&c).await?.ok_or("Already up to date.")?;
    if version != v.to_string() {
        return Err("Release changed. Check again.".into());
    }
    let mut response = c
        .get(&asset.browser_download_url)
        .send()
        .await
        .and_then(|r| r.error_for_status())
        .map_err(|_| NETWORK)?;
    let mut data = Vec::new();
    while let Some(chunk) = response.chunk().await.map_err(|_| NETWORK)? {
        if data.len() + chunk.len() > asset.size {
            return Err("Unexpected download size.".into());
        }
        data.extend_from_slice(&chunk);
    }
    if !verified(&data, &asset) {
        return Err("Update verification failed.".into());
    }
    let binary = executable(&data).map_err(|_| "Invalid update.")?;
    let mut tmp = tempfile::NamedTempFile::new().map_err(|e| e.to_string())?;
    tmp.write_all(&binary).map_err(|e| e.to_string())?;
    let path = tmp.into_temp_path();
    let session = state.session.lock().unwrap();
    if session.connected {
        return Err("Disconnect before installing.".into());
    }
    self_replace::self_replace(&path).map_err(|e| e.to_string())?;
    drop(path);
    drop(session);
    app.request_restart();
    Ok(())
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn update_integrity() {
        let asset = Asset {
            name: ASSET.into(),
            browser_download_url: format!("{DOWNLOAD}v9.0.0/{ASSET}"),
            size: 3,
            digest: Some(format!("sha256:{}", hex::encode(Sha256::digest(b"abc")))),
        };
        assert!(verified(b"abc", &asset));
        assert!(!verified(b"abd", &asset));
        let mut release = Release {
            tag_name: "v9.0.0".into(),
            assets: vec![asset],
            draft: false,
        };
        assert!(newest(vec![Release {
            tag_name: "v0.0.1".into(),
            assets: vec![],
            draft: false
        }])
        .is_none());
        release.assets[0].browser_download_url = "https://example.com/file".into();
        assert!(newest(vec![release]).is_none());
    }
}
