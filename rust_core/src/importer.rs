use anyhow::{anyhow, Result};
use serde_json::{json, Value};
use std::sync::Arc;
use tokio::sync::Semaphore;

use crate::db::Database;
use crate::innertube;
use crate::models::{ImportPlaylistResult, Track};

const YTM_BROWSE_URL: &str = "https://music.youtube.com/youtubei/v1/browse?prettyPrint=false";

pub async fn import_playlist_from_url(
    client: &reqwest::Client,
    db: &Database,
    raw_url: &str,
) -> Result<ImportPlaylistResult> {
    let mut url = raw_url.trim().to_string();
    if url.is_empty() {
        return Err(anyhow!("Pega un enlace válido de Spotify o YouTube."));
    }

    // Follow short links (spotify.link, spoti.fi, etc.)
    if url.contains("spotify.link") || url.contains("spoti.fi") {
        if let Ok(resp) = client
            .get(&url)
            .header("User-Agent", "Mozilla/5.0")
            .send()
            .await
        {
            url = resp.url().to_string();
        }
    }

    if url.contains("spotify.com/") {
        import_spotify_url(client, db, &url).await
    } else if url.contains("youtube.com") || url.contains("youtu.be") {
        import_youtube_playlist(client, db, &url).await
    } else {
        Err(anyhow!(
            "Enlace no reconocido. Usa un enlace de playlist/álbum de Spotify o de YouTube / YouTube Music."
        ))
    }
}

fn extract_spotify_kind_and_id(url: &str) -> Option<(&'static str, String)> {
    for kind in ["playlist", "album"] {
        let marker = format!("/{}/", kind);
        if let Some(idx) = url.find(&marker) {
            let rest = &url[idx + marker.len()..];
            let id: String = rest
                .chars()
                .take_while(|c| c.is_ascii_alphanumeric())
                .collect();
            if !id.is_empty() {
                return Some((kind, id));
            }
        }
    }
    None
}

async fn import_spotify_url(
    client: &reqwest::Client,
    db: &Database,
    url: &str,
) -> Result<ImportPlaylistResult> {
    let (kind, id) = extract_spotify_kind_and_id(url).ok_or_else(|| {
        anyhow!("No se encontró el ID de playlist o álbum en el enlace de Spotify.")
    })?;

    let embed_url = format!("https://open.spotify.com/embed/{}/{}", kind, id);
    let html = client
        .get(&embed_url)
        .header(
            "User-Agent",
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36",
        )
        .send()
        .await?
        .text()
        .await?;

    let start_tag = r#"<script id="__NEXT_DATA__" type="application/json">"#;
    let start_idx = html
        .find(start_tag)
        .ok_or_else(|| anyhow!("No se pudo leer la playlist de Spotify. Verifica que sea pública."))?
        + start_tag.len();
    let end_idx = html[start_idx..]
        .find("</script>")
        .ok_or_else(|| anyhow!("Formato inesperado en el enlace de Spotify."))?
        + start_idx;

    let json_str = &html[start_idx..end_idx];
    let root: Value = serde_json::from_str(json_str)?;

    let entity = root
        .pointer("/props/pageProps/state/data/entity")
        .ok_or_else(|| anyhow!("Playlist no disponible o privada en Spotify."))?;

    let playlist_name = entity
        .get("name")
        .and_then(|v| v.as_str())
        .unwrap_or("Playlist de Spotify")
        .trim()
        .to_string();

    let track_list = entity
        .get("trackList")
        .and_then(|v| v.as_array())
        .ok_or_else(|| anyhow!("La playlist de Spotify está vacía."))?;

    let total_found = track_list.len();
    if total_found == 0 {
        return Err(anyhow!("No se encontraron canciones en esa playlist."));
    }

    // Collect (index, title, artist, duration_sec)
    let mut seeds: Vec<(usize, String, String, Option<i64>)> = Vec::with_capacity(total_found);
    for (idx, item) in track_list.iter().enumerate() {
        let title = item
            .get("title")
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .trim()
            .to_string();
        let artist = item
            .get("subtitle")
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .replace('\u{00a0}', " ")
            .trim()
            .to_string();
        let dur_sec = item
            .get("duration")
            .and_then(|v| v.as_i64())
            .map(|ms| ms / 1000)
            .filter(|&s| s > 0);
        if !title.is_empty() {
            seeds.push((idx, title, artist, dur_sec));
        }
    }

    // Resolve tracks concurrently (max 5 at a time) for fast imports even on entry-level phones
    let sem = Arc::new(Semaphore::new(5));
    let mut handles = Vec::with_capacity(seeds.len());
    for (idx, title, artist, dur_sec) in seeds {
        let permit_sem = sem.clone();
        let http = client.clone();
        handles.push(tokio::spawn(async move {
            let _permit = permit_sem.acquire_owned().await.ok()?;
            let matched = innertube::match_single_song_fast(&http, &title, &artist, dur_sec).await?;
            Some((idx, matched))
        }));
    }

    let mut matched_tracks: Vec<(usize, Track)> = Vec::new();
    for h in handles {
        if let Ok(Some(pair)) = h.await {
            matched_tracks.push(pair);
        }
    }

    if matched_tracks.is_empty() {
        return Err(anyhow!("No se pudieron emparejar las canciones de la playlist."));
    }

    // Preserve original playlist order (insert reverse because get_playlist_tracks orders DESC by added_at, or insert in order)
    matched_tracks.sort_by_key(|(idx, _)| *idx);

    let playlist = db.create_playlist(&playlist_name, "Importada desde Spotify")?;
    let mut imported_count = 0usize;
    for (_, track) in matched_tracks.into_iter().rev() {
        if db.add_track_to_playlist(playlist.id, &track).is_ok() {
            imported_count += 1;
        }
    }

    let mut updated_pl = playlist;
    updated_pl.track_count = imported_count as i64;

    Ok(ImportPlaylistResult {
        playlist: updated_pl,
        imported_count,
        total_found,
    })
}

fn extract_youtube_list_id(url: &str) -> Option<String> {
    let idx = url.find("list=")?;
    let rest = &url[idx + 5..];
    let id: String = rest
        .chars()
        .take_while(|c| *c != '&' && *c != '#' && !c.is_whitespace())
        .collect();
    if id.is_empty() {
        None
    } else {
        Some(id)
    }
}

fn find_playlist_title(val: &Value) -> Option<String> {
    match val {
        Value::Object(map) => {
            for header_key in ["musicResponsiveHeaderRenderer", "musicDetailHeaderRenderer"] {
                if let Some(h) = map.get(header_key) {
                    if let Some(t) = h.pointer("/title/runs/0/text").and_then(|v| v.as_str()) {
                        let trimmed = t.trim();
                        if !trimmed.is_empty() {
                            return Some(trimmed.to_string());
                        }
                    }
                }
            }
            for v in map.values() {
                if let Some(found) = find_playlist_title(v) {
                    return Some(found);
                }
            }
            None
        }
        Value::Array(arr) => {
            for v in arr {
                if let Some(found) = find_playlist_title(v) {
                    return Some(found);
                }
            }
            None
        }
        _ => None,
    }
}

async fn import_youtube_playlist(
    client: &reqwest::Client,
    db: &Database,
    url: &str,
) -> Result<ImportPlaylistResult> {
    let list_id = extract_youtube_list_id(url).ok_or_else(|| {
        anyhow!("No se encontró el parámetro 'list=' en el enlace de YouTube.")
    })?;

    let browse_id = if list_id.starts_with("VL") {
        list_id.clone()
    } else {
        format!("VL{}", list_id)
    };

    let body = json!({
        "context": {
            "client": {
                "clientName": "WEB_REMIX",
                "clientVersion": "1.20250101.01.00",
                "hl": "es",
                "gl": "US"
            }
        },
        "browseId": browse_id
    });

    let resp = client
        .post(YTM_BROWSE_URL)
        .header("Origin", "https://music.youtube.com")
        .header("Referer", "https://music.youtube.com/")
        .header(
            "User-Agent",
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36",
        )
        .json(&body)
        .send()
        .await?;

    let root: Value = resp.json().await?;
    let playlist_name = find_playlist_title(&root)
        .unwrap_or_else(|| "Playlist de YouTube".to_string());

    let mut raw_items: Vec<(Track, bool)> = Vec::new();
    innertube::extract_music_items(&root, &mut raw_items);

    let mut seen = std::collections::HashSet::new();
    let mut tracks: Vec<Track> = Vec::new();
    for (t, _) in raw_items {
        if seen.insert(t.id.clone()) {
            tracks.push(t);
        }
    }

    let total_found = tracks.len();
    if total_found == 0 {
        return Err(anyhow!(
            "No se encontraron canciones en esa playlist de YouTube. Verifica que sea pública o no listada."
        ));
    }

    let playlist = db.create_playlist(&playlist_name, "Importada desde YouTube")?;
    let mut imported_count = 0usize;
    for track in tracks.into_iter().rev() {
        if db.add_track_to_playlist(playlist.id, &track).is_ok() {
            imported_count += 1;
        }
    }

    let mut updated_pl = playlist;
    updated_pl.track_count = imported_count as i64;

    Ok(ImportPlaylistResult {
        playlist: updated_pl,
        imported_count,
        total_found,
    })
}
