use anyhow::Result;
use std::path::{Path, PathBuf};

use crate::db::Database;
use crate::innertube;
use crate::models::{DownloadStats, Track};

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

    let stream = innertube::resolve_audio_stream(client, video_id).await?;
    let ext = if stream.mime_type.contains("video/mp4") {
        "mp4"
    } else if stream.mime_type.contains("webm") {
        "webm"
    } else {
        "m4a"
    };
    let out_path = dir.join(format!("{}.{}", video_id, ext));

    let mut req = client
        .get(&stream.url)
        .timeout(std::time::Duration::from_secs(90));
    for (k, v) in &stream.headers {
        req = req.header(k, v);
    }
    let resp = req.send().await?;
    if !resp.status().is_success() {
        anyhow::bail!("Stream HTTP error: {}", resp.status());
    }
    let bytes = resp.bytes().await?;
    if bytes.len() < 32_768 {
        anyhow::bail!("Audio stream returned empty/invalid payload ({} bytes)", bytes.len());
    }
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

    // 1. Resolve verified stream
    let stream = innertube::resolve_audio_stream(client, &track.id).await?;
    let ext = if stream.mime_type.contains("video/mp4") {
        "mp4"
    } else if stream.mime_type.contains("webm") {
        "webm"
    } else {
        "m4a"
    };
    let audio_path = audio_dir.join(format!("{}.{}", track.id, ext));

    // 2. Download audio bytes with strict HTTP status + size validation
    let mut req = client
        .get(&stream.url)
        .timeout(std::time::Duration::from_secs(90));
    for (k, v) in &stream.headers {
        req = req.header(k, v);
    }
    let resp = req.send().await?;
    if !resp.status().is_success() {
        anyhow::bail!("Download HTTP error: {}", resp.status());
    }
    let audio_bytes = resp.bytes().await?;
    if audio_bytes.len() < 32_768 {
        anyhow::bail!("Downloaded file was invalid ({} bytes)", audio_bytes.len());
    }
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
