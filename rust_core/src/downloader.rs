use anyhow::Result;
use std::path::{Path, PathBuf};

use crate::db::Database;
use crate::innertube;
use crate::models::{DownloadStats, StreamInfo, Track};

const CHUNK_SIZE: usize = 512 * 1024; // 512 KB Range chunks to avoid GVS 403/throttling

/// Downloads full audio using chunked HTTP Range requests (206 Partial Content),
/// automatically falling back across verified stream candidates if any returns 403.
async fn download_stream_bytes(
    client: &reqwest::Client,
    video_id: &str,
) -> Result<(Vec<u8>, String)> {
    let candidates = innertube::resolve_audio_candidates_verified(client, video_id, 4).await?;
    let mut last_err = anyhow::anyhow!("No playable stream candidates");

    for cand in candidates {
        match fetch_chunked_or_full(client, &cand).await {
            Ok(bytes) if bytes.len() >= 32_768 => {
                return Ok((bytes, cand.mime_type));
            }
            Ok(bytes) => {
                last_err = anyhow::anyhow!("Empty/short audio payload ({} bytes)", bytes.len());
            }
            Err(e) => {
                last_err = e;
            }
        }
    }

    Err(last_err)
}

async fn fetch_chunked_or_full(client: &reqwest::Client, stream: &StreamInfo) -> Result<Vec<u8>> {
    let mut out: Vec<u8> = Vec::new();
    let mut start: usize = 0;
    let mut total_size: Option<usize> = None;

    loop {
        let end = start + CHUNK_SIZE - 1;
        let mut req = client
            .get(&stream.url)
            .header("Range", format!("bytes={}-{}", start, end))
            .timeout(std::time::Duration::from_secs(45));
        for (k, v) in &stream.headers {
            req = req.header(k, v);
        }

        let resp = req.send().await?;
        let status = resp.status();

        if status == reqwest::StatusCode::OK {
            // Server ignored Range and sent full body
            let full = resp.bytes().await?;
            return Ok(full.to_vec());
        }

        if status != reqwest::StatusCode::PARTIAL_CONTENT && !status.is_success() {
            anyhow::bail!("HTTP error: {}", status);
        }

        if total_size.is_none() {
            if let Some(cr) = resp.headers().get(reqwest::header::CONTENT_RANGE) {
                if let Ok(cr_str) = cr.to_str() {
                    // Format: "bytes 0-524287/3456789"
                    if let Some(slash) = cr_str.rfind('/') {
                        if let Ok(tot) = cr_str[slash + 1..].trim().parse::<usize>() {
                            total_size = Some(tot);
                            out.reserve(tot.min(32 * 1024 * 1024));
                        }
                    }
                }
            }
        }

        let chunk = resp.bytes().await?;
        if chunk.is_empty() {
            break;
        }
        out.extend_from_slice(&chunk);
        start = out.len();

        if let Some(tot) = total_size {
            if start >= tot {
                break;
            }
        } else if chunk.len() < CHUNK_SIZE {
            break;
        }
    }

    Ok(out)
}

pub fn offline_audio_dir(base_dir: &Path) -> PathBuf {
    base_dir.join("offline_audio")
}

pub fn offline_covers_dir(base_dir: &Path) -> PathBuf {
    base_dir.join("offline_covers")
}

pub fn temp_cache_dir(base_dir: &Path) -> PathBuf {
    base_dir.join("stream_cache")
}

/// Downloads an audio track to a small rolling local cache (keeps max 8 files)
/// as a rock-solid fallback when direct ExoPlayer HTTP streaming fails.
pub async fn cache_stream_to_file(
    client: &reqwest::Client,
    base_dir: &Path,
    video_id: &str,
) -> Result<String> {
    let dir = temp_cache_dir(base_dir);
    tokio::fs::create_dir_all(&dir).await?;

    // Check if already cached
    for ext in ["mp4", "m4a", "webm"] {
        let existing = dir.join(format!("{}.{}", video_id, ext));
        if existing.exists() {
            if let Ok(m) = std::fs::metadata(&existing) {
                if m.len() > 32_768 {
                    return Ok(existing.to_string_lossy().to_string());
                } else {
                    let _ = std::fs::remove_file(&existing);
                }
            }
        }
    }

    let (bytes, mime_type) = download_stream_bytes(client, video_id).await?;
    let ext = if mime_type.contains("video/mp4") {
        "mp4"
    } else if mime_type.contains("webm") {
        "webm"
    } else {
        "m4a"
    };
    let out_path = dir.join(format!("{}.{}", video_id, ext));
    tokio::fs::write(&out_path, &bytes).await?;

    // Trim cache to latest 8 files to save storage on entry-level phones
    if let Ok(entries) = std::fs::read_dir(&dir) {
        let mut files: Vec<(std::time::SystemTime, PathBuf)> = entries
            .flatten()
            .filter_map(|e| {
                let p = e.path();
                let m = e.metadata().ok()?.modified().ok()?;
                Some((m, p))
            })
            .collect();
        if files.len() > 8 {
            files.sort_by_key(|(t, _)| *t);
            let remove_count = files.len() - 8;
            for (_, old_path) in files.into_iter().take(remove_count) {
                let _ = std::fs::remove_file(old_path);
            }
        }
    }

    Ok(out_path.to_string_lossy().to_string())
}

/// Downloads the pure audio stream and HD cover image into the app's private storage
/// so the track can be played 100% offline inside the app.
pub async fn download_track_offline(
    client: &reqwest::Client,
    db: &Database,
    base_dir: &Path,
    mut track: Track,
) -> Result<Track> {
    let audio_dir = offline_audio_dir(base_dir);
    let covers_dir = offline_covers_dir(base_dir);
    tokio::fs::create_dir_all(&audio_dir).await?;
    tokio::fs::create_dir_all(&covers_dir).await?;

    // 1. Download verified audio bytes via chunked Range requests (with multi-client fallback)
    let (audio_bytes, mime_type) = download_stream_bytes(client, &track.id).await?;
    let ext = if mime_type.contains("video/mp4") {
        "mp4"
    } else if mime_type.contains("webm") {
        "webm"
    } else {
        "m4a"
    };
    let audio_path = audio_dir.join(format!("{}.{}", track.id, ext));
    tokio::fs::write(&audio_path, &audio_bytes).await?;

    // 3. Download cover image for offline display
    let mut local_cover: Option<String> = None;
    if !track.cover_url.is_empty() {
        if let Ok(resp) = client.get(&track.cover_url).send().await {
            if let Ok(bytes) = resp.bytes().await {
                let cover_path = covers_dir.join(format!("{}.jpg", track.id));
                if tokio::fs::write(&cover_path, &bytes).await.is_ok() {
                    local_cover = Some(cover_path.to_string_lossy().to_string());
                }
            }
        }
    }

    let audio_path_str = audio_path.to_string_lossy().to_string();
    track.audio_path = Some(audio_path_str.clone());
    track.local_cover_path = local_cover.clone();

    db.upsert_track(&track)?;
    db.set_offline_paths(&track.id, Some(&audio_path_str), local_cover.as_deref())?;

    Ok(track)
}

pub async fn delete_offline_track(db: &Database, track_id: &str) -> Result<()> {
    if let Some(track) = db.get_track(track_id)? {
        if let Some(audio_path) = track.audio_path {
            let _ = tokio::fs::remove_file(&audio_path).await;
        }
        if let Some(cover_path) = track.local_cover_path {
            let _ = tokio::fs::remove_file(&cover_path).await;
        }
    }
    db.set_offline_paths(track_id, None, None)?;
    Ok(())
}

pub fn get_download_stats(db: &Database) -> Result<DownloadStats> {
    let raw_tracks = db.get_downloaded_tracks()?;
    let mut valid_tracks = Vec::new();
    let mut total_bytes: u64 = 0;

    for t in raw_tracks {
        if let Some(ref p) = t.audio_path {
            if let Ok(meta) = std::fs::metadata(p) {
                if meta.len() >= 32_768 {
                    total_bytes += meta.len();
                    valid_tracks.push(t);
                } else {
                    // Clean up corrupt/0-byte downloads automatically
                    let _ = std::fs::remove_file(p);
                    let _ = db.set_offline_paths(&t.id, None, None);
                }
            }
        }
    }

    Ok(DownloadStats {
        track_count: valid_tracks.len() as i64,
        total_bytes,
        tracks: valid_tracks,
    })
}
