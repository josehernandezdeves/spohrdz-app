use anyhow::{anyhow, Result};
use serde_json::{json, Value};
use std::collections::HashMap;

use crate::metadata;
use crate::models::{MusicVideoStream, StreamInfo, Track};

const YT_SEARCH_URL: &str = "https://www.youtube.com/youtubei/v1/search?prettyPrint=false";

const YTM_SEARCH_URL: &str = "https://music.youtube.com/youtubei/v1/search?prettyPrint=false";
const YTM_NEXT_URL: &str = "https://music.youtube.com/youtubei/v1/next?prettyPrint=false";
const YT_PLAYER_URL: &str = "https://www.youtube.com/youtubei/v1/player?prettyPrint=false";
const YT_VISITOR_URL: &str = "https://www.youtube.com/youtubei/v1/visitor_id?prettyPrint=false";

// Filter param for YouTube Music "Songs" (prioritizes official audio / art tracks over music videos)
const YTM_SONGS_FILTER: &str = "EgWKAQIIAWoKEAkQBRAKEAMQBA%3D%3D";

fn parse_duration_text(text: &str) -> i64 {
    let parts: Vec<i64> = text
        .trim()
        .split(':')
        .filter_map(|p| p.trim().parse::<i64>().ok())
        .collect();
    match parts.len() {
        2 => parts[0] * 60 + parts[1],
        3 => parts[0] * 3600 + parts[1] * 60 + parts[2],
        _ => 0,
    }
}

fn upgrade_cover_url(url: &str) -> String {
    if url.contains("googleusercontent.com") || url.contains("ggpht.com") {
        if let Some(idx) = url.find("=w").or_else(|| url.find("=s")) {
            return format!("{}=w800-h800-l90-rj", &url[..idx]);
        }
        return format!("{}=w800-h800-l90-rj", url);
    }
    if url.contains("i.ytimg.com/vi/") {
        return url
            .replace("/default.jpg", "/hqdefault.jpg")
            .replace("/mqdefault.jpg", "/hqdefault.jpg");
    }
    url.to_string()
}

/// Scores a candidate track to strongly prefer pure song audio over Official Videos,
/// live performances, intros/dialogues, remixes, etc.
fn score_song_candidate(
    title: &str,
    artist: &str,
    duration_sec: i64,
    is_square_thumb: bool,
    user_query: &str,
    official_duration: Option<i64>,
) -> i32 {
    let mut score: i32 = 100;
    let t_low = title.to_lowercase();
    let a_low = artist.to_lowercase();
    let q_low = user_query.to_lowercase();

    // Penalize video/non-studio keywords unless explicitly asked by the user
    let video_penalties = [
        ("official video", -65),
        ("official music video", -75),
        ("music video", -60),
        ("(mv)", -55),
        ("[mv]", -55),
        (" m/v", -55),
        ("live", -40),
        ("concert", -45),
        ("cover", -35),
        ("slowed", -45),
        ("reverb", -35),
        ("8d audio", -50),
        ("reaction", -80),
        ("karaoke", -65),
        ("instrumental", -30),
        ("lyrics", -20),
        ("letra", -20),
        ("video oficial", -70),
    ];

    for (kw, pen) in video_penalties {
        if t_low.contains(kw) && !q_low.contains(kw) {
            score += pen;
        }
    }

    // Bonus for official art tracks / Topic channels / square album covers
    if a_low.contains(" - topic") || t_low.contains("official audio") {
        score += 35;
    }
    if is_square_thumb {
        score += 25;
    }

    // Duration alignment with official metadata (Official Videos often have +15s..+90s of intro/dialogue)
    if let Some(off_dur) = official_duration {
        if off_dur > 0 && duration_sec > 0 {
            let diff = (duration_sec - off_dur).abs();
            if diff <= 5 {
                score += 40;
            } else if diff <= 10 {
                score += 20;
            } else if diff > 25 {
                score -= 45;
            }
        }
    }

    // Sanity check for very short clips or full-album uploads
    if duration_sec > 0 && (duration_sec < 45 || duration_sec > 900) {
        score -= 50;
    }

    score
}

/// Searches YouTube Music prioritizing Songs (pure audio tracks) and enriches the top matches
/// with clean genre/cover metadata from Deezer/iTunes.
pub async fn search_songs(
    client: &reqwest::Client,
    query: &str,
    limit: usize,
) -> Result<Vec<Track>> {
    // 1. Fetch official reference metadata in parallel-friendly way for duration & genre hints
    let ref_meta = metadata::fetch_metadata(client, query).await.ok().flatten();
    let official_dur = ref_meta.as_ref().map(|m| m.duration_sec).filter(|&d| d > 0);
    let fallback_genres = ref_meta
        .as_ref()
        .map(|m| m.genres.clone())
        .unwrap_or_default();

    // 2. Query YouTube Music InnerTube API with Songs filter (+ continuation pages when limit > 20)
    let mut raw_candidates =
        query_ytm_innertube_paginated(client, query, Some(YTM_SONGS_FILTER), limit + 8).await?;
    if raw_candidates.is_empty() {
        raw_candidates =
            query_ytm_innertube_paginated(client, query, None, limit + 8).await?;
    }

    // 3. Score & sort candidates so pure songs beat official music videos
    let mut scored: Vec<(i32, Track)> = raw_candidates
        .into_iter()
        .map(|(mut track, is_square)| {
            let sc = score_song_candidate(
                &track.title,
                &track.artist,
                track.duration_sec,
                is_square,
                query,
                official_dur,
            );
            // Attach genre from reference metadata when artist/title closely matches
            if track.genres.is_empty() && !fallback_genres.is_empty() {
                track.genres = fallback_genres.clone();
            }
            (sc, track)
        })
        .collect();

    scored.sort_by(|a, b| b.0.cmp(&a.0));

    // Deduplicate by video_id
    let mut seen = std::collections::HashSet::new();
    let mut results: Vec<Track> = Vec::new();
    for (_, mut track) in scored {
        if seen.insert(track.id.clone()) {
            // If first result matches our clean Deezer/iTunes cover & genre, upgrade if better
            if results.is_empty() {
                if let Some(ref meta) = ref_meta {
                    if track.cover_url.is_empty() && !meta.cover_url.is_empty() {
                        track.cover_url = meta.cover_url.clone();
                    }
                    if track.album.is_empty() && !meta.album.is_empty() {
                        track.album = meta.album.clone();
                    }
                    if track.genres.is_empty() && !meta.genres.is_empty() {
                        track.genres = meta.genres.clone();
                    }
                }
            }
            results.push(track);
            if results.len() >= limit {
                break;
            }
        }
    }

    Ok(results)
}

fn extract_continuation_token(val: &Value) -> Option<String> {
    match val {
        Value::Object(map) => {
            if let Some(tok) = val
                .pointer("/nextContinuationData/continuation")
                .and_then(|v| v.as_str())
            {
                if !tok.is_empty() {
                    return Some(tok.to_string());
                }
            }
            for v in map.values() {
                if let Some(found) = extract_continuation_token(v) {
                    return Some(found);
                }
            }
            None
        }
        Value::Array(arr) => {
            for v in arr {
                if let Some(found) = extract_continuation_token(v) {
                    return Some(found);
                }
            }
            None
        }
        _ => None,
    }
}

async fn query_ytm_innertube_paginated(
    client: &reqwest::Client,
    query: &str,
    params_filter: Option<&str>,
    target_count: usize,
) -> Result<Vec<(Track, bool)>> {
    let mut body = json!({
        "context": {
            "client": {
                "clientName": "WEB_REMIX",
                "clientVersion": "1.20250101.01.00",
                "hl": "es",
                "gl": "US"
            }
        },
        "query": query
    });

    if let Some(p) = params_filter {
        body["params"] = json!(p);
    }

    let resp = client
        .post(YTM_SEARCH_URL)
        .header("Origin", "https://music.youtube.com")
        .header("Referer", "https://music.youtube.com/")
        .header(
            "User-Agent",
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36",
        )
        .json(&body)
        .send()
        .await?;

    let mut root: Value = resp.json().await?;
    let mut tracks = Vec::new();
    extract_music_items(&root, &mut tracks);

    // Follow up to 2 continuation pages when user clicks "Ver más" or opens an artist profile
    let mut pages = 0;
    while tracks.len() < target_count && pages < 2 {
        let Some(cont) = extract_continuation_token(&root) else {
            break;
        };
        pages += 1;
        let cont_url = format!(
            "https://music.youtube.com/youtubei/v1/search?ctoken={}&continuation={}&type=next&prettyPrint=false",
            urlencoding::encode(&cont),
            urlencoding::encode(&cont)
        );
        let cont_body = json!({
            "context": {
                "client": {
                    "clientName": "WEB_REMIX",
                    "clientVersion": "1.20250101.01.00",
                    "hl": "es",
                    "gl": "US"
                }
            }
        });
        let Ok(cresp) = client
            .post(&cont_url)
            .header("Origin", "https://music.youtube.com")
            .header("Referer", "https://music.youtube.com/")
            .header(
                "User-Agent",
                "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36",
            )
            .json(&cont_body)
            .send()
            .await
        else {
            break;
        };
        let Ok(croot) = cresp.json::<Value>().await else {
            break;
        };
        let before = tracks.len();
        extract_music_items(&croot, &mut tracks);
        if tracks.len() == before {
            break;
        }
        root = croot;
    }

    Ok(tracks)
}

async fn query_ytm_innertube(
    client: &reqwest::Client,
    query: &str,
    params_filter: Option<&str>,
) -> Result<Vec<(Track, bool)>> {
    query_ytm_innertube_paginated(client, query, params_filter, 20).await
}

/// Fast single-track matcher for playlist imports (skips extra Deezer/iTunes lookups
/// because Spotify already provides the exact official title, artist, and duration).
pub async fn match_single_song_fast(
    client: &reqwest::Client,
    title: &str,
    artist: &str,
    official_duration_sec: Option<i64>,
) -> Option<Track> {
    let query = format!("{} {}", title.trim(), artist.trim());
    let mut raw = query_ytm_innertube(client, &query, Some(YTM_SONGS_FILTER))
        .await
        .ok()
        .unwrap_or_default();
    if raw.is_empty() {
        raw = query_ytm_innertube(client, &query, None)
            .await
            .ok()
            .unwrap_or_default();
    }
    if raw.is_empty() {
        return None;
    }

    let mut best_score = i32::MIN;
    let mut best_track: Option<Track> = None;
    for (track, is_square) in raw {
        let sc = score_song_candidate(
            &track.title,
            &track.artist,
            track.duration_sec,
            is_square,
            &query,
            official_duration_sec,
        );
        if sc > best_score {
            best_score = sc;
            best_track = Some(track);
        }
    }
    best_track
}

pub(crate) fn extract_music_items(val: &Value, out: &mut Vec<(Track, bool)>) {
    match val {
        Value::Object(map) => {
            if let Some(item) = map.get("musicResponsiveListItemRenderer") {
                if let Some(parsed) = parse_ytm_list_item(item) {
                    out.push(parsed);
                }
            }
            for v in map.values() {
                extract_music_items(v, out);
            }
        }
        Value::Array(arr) => {
            for v in arr {
                extract_music_items(v, out);
            }
        }
        _ => {}
    }
}

fn parse_ytm_list_item(item: &Value) -> Option<(Track, bool)> {
    // Extract videoId from playlistItemData or overlay playNavigationEndpoint
    let video_id = item
        .pointer("/playlistItemData/videoId")
        .and_then(|v| v.as_str())
        .or_else(|| {
            item.pointer("/overlay/musicItemThumbnailOverlayRenderer/content/musicPlayButtonRenderer/playNavigationEndpoint/watchEndpoint/videoId")
                .and_then(|v| v.as_str())
        })
        .or_else(|| {
            item.pointer("/flexColumns/0/musicResponsiveListItemFlexColumnRenderer/text/runs/0/navigationEndpoint/watchEndpoint/videoId")
                .and_then(|v| v.as_str())
        })?
        .to_string();

    if video_id.is_empty() {
        return None;
    }

    // Title
    let title = item
        .pointer("/flexColumns/0/musicResponsiveListItemFlexColumnRenderer/text/runs/0/text")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .trim()
        .to_string();
    if title.is_empty() {
        return None;
    }

    // Artist, Album & Duration from flexColumns[1]
    let mut artist = String::new();
    let mut album = String::new();
    let mut duration_sec: i64 = 0;

    if let Some(runs) = item
        .pointer("/flexColumns/1/musicResponsiveListItemFlexColumnRenderer/text/runs")
        .and_then(|v| v.as_array())
    {
        let mut text_parts: Vec<String> = Vec::new();
        for run in runs {
            if let Some(t) = run.get("text").and_then(|v| v.as_str()) {
                let trimmed = t.trim();
                if trimmed.is_empty() || trimmed == "•" || trimmed == "·" || trimmed == "&" || trimmed == "," {
                    continue;
                }
                if trimmed.contains(':') && trimmed.chars().all(|c| c.is_ascii_digit() || c == ':') {
                    duration_sec = parse_duration_text(trimmed);
                } else if trimmed.eq_ignore_ascii_case("song")
                    || trimmed.eq_ignore_ascii_case("canción")
                    || trimmed.eq_ignore_ascii_case("video")
                {
                    continue;
                } else {
                    text_parts.push(trimmed.to_string());
                }
            }
        }
        if !text_parts.is_empty() {
            artist = text_parts[0].clone();
        }
        if text_parts.len() >= 2 {
            // Skip view counts like "12M plays"
            let candidate_album = &text_parts[1];
            if !candidate_album.to_lowercase().contains("views")
                && !candidate_album.to_lowercase().contains("plays")
                && !candidate_album.to_lowercase().contains("reproducciones")
            {
                album = candidate_album.clone();
            }
        }
    }

    // Thumbnail & aspect ratio check
    let mut cover_url = String::new();
    let mut is_square = false;
    if let Some(thumbs) = item
        .pointer("/thumbnail/musicThumbnailRenderer/thumbnail/thumbnails")
        .and_then(|v| v.as_array())
    {
        if let Some(best) = thumbs.last() {
            if let Some(u) = best.get("url").and_then(|v| v.as_str()) {
                cover_url = upgrade_cover_url(u);
            }
            let w = best.get("width").and_then(|v| v.as_i64()).unwrap_or(0);
            let h = best.get("height").and_then(|v| v.as_i64()).unwrap_or(0);
            if w > 0 && h > 0 && (w - h).abs() <= 16 {
                is_square = true;
            }
        }
    }

    let clean_artist = artist.replace(" - Topic", "").trim().to_string();

    Some((
        Track {
            id: video_id,
            title,
            artist: if clean_artist.is_empty() {
                "Artista desconocido".to_string()
            } else {
                clean_artist
            },
            album,
            duration_sec,
            cover_url,
            local_cover_path: None,
            genres: Vec::new(),
            audio_path: None,
            is_liked: false,
            play_count: 0,
            last_played_at: None,
        },
        is_square,
    ))
}

async fn fetch_visitor_data(client: &reqwest::Client, client_name: &str, client_version: &str, user_agent: &str) -> String {
    let body = json!({
        "context": {
            "client": {
                "clientName": client_name,
                "clientVersion": client_version,
                "hl": "es",
                "gl": "US"
            }
        }
    });
    if let Ok(resp) = client
        .post(YT_VISITOR_URL)
        .header("User-Agent", user_agent)
        .header("Content-Type", "application/json")
        .json(&body)
        .send()
        .await
    {
        if let Ok(v) = resp.json::<Value>().await {
            if let Some(vd) = v.pointer("/responseContext/visitorData").and_then(|x| x.as_str()) {
                return vd.to_string();
            }
        }
    }
    String::new()
}

/// Verifies a candidate stream URL actually returns HTTP 200/206 past the 1 MiB
/// preview threshold (YouTube GVS often serves bytes 0..1MiB and then 403s).
/// Falls back to bytes 0-16383 only if the track itself is smaller than 1.2 MB (HTTP 416).
async fn verify_stream_url(client: &reqwest::Client, url: &str, user_agent: &str) -> bool {
    if let Ok(resp) = client
        .get(url)
        .header("User-Agent", user_agent)
        .header("Range", "bytes=1200000-1216383")
        .send()
        .await
    {
        let status = resp.status();
        if status.is_success() {
            if let Ok(bytes) = resp.bytes().await {
                return bytes.len() >= 1024;
            }
        } else if status == reqwest::StatusCode::RANGE_NOT_SATISFIABLE {
            // Track is smaller than 1.2 MB; verify the beginning instead
            if let Ok(resp2) = client
                .get(url)
                .header("User-Agent", user_agent)
                .header("Range", "bytes=0-16383")
                .send()
                .await
            {
                if resp2.status().is_success() {
                    if let Ok(bytes) = resp2.bytes().await {
                        return bytes.len() >= 1024;
                    }
                }
            }
        }
    }
    false
}

struct InnerTubeClientProfile {
    name: &'static str,
    version: &'static str,
    client_id: &'static str,
    user_agent: &'static str,
    os_name: Option<&'static str>,
    os_version: Option<&'static str>,
    device_make: Option<&'static str>,
    device_model: Option<&'static str>,
    android_sdk: Option<u32>,
}

/// Resolves a verified, playable audio stream URL for a YouTube/YTM video_id.
/// Prioritizes IOS_PRODUCER (exempt from GVS poToken 403s) with VISIONOS, ANDROID,
/// and IOS fallbacks, verifying every candidate past the 1 MiB GVS cutoff.
pub async fn resolve_audio_stream(client: &reqwest::Client, video_id: &str) -> Result<StreamInfo> {
    let mut all = resolve_audio_candidates_verified(client, video_id, 1).await?;
    all.pop().ok_or_else(|| anyhow!("No playable audio stream found"))
}

pub async fn resolve_audio_candidates_verified(
    client: &reqwest::Client,
    video_id: &str,
    max_candidates: usize,
) -> Result<Vec<StreamInfo>> {
    let clients = [
        InnerTubeClientProfile {
            name: "IOS_PRODUCER",
            version: "0.147.945",
            client_id: "92",
            user_agent: "com.google.ios.youtubeproducer/0.147.945 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)",
            os_name: Some("iPhone"),
            os_version: Some("18.3.2.22D82"),
            device_make: Some("Apple"),
            device_model: Some("iPhone16,2"),
            android_sdk: None,
        },
        InnerTubeClientProfile {
            name: "VISIONOS",
            version: "1.02",
            client_id: "101",
            user_agent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15",
            os_name: Some("visionOS"),
            os_version: Some("26.5.23O471"),
            device_make: Some("Apple"),
            device_model: Some("RealityDevice17,1"),
            android_sdk: None,
        },
        InnerTubeClientProfile {
            name: "ANDROID",
            version: "20.10.38",
            client_id: "3",
            user_agent: "com.google.android.youtube/20.10.38 (Linux; U; Android 14) gzip",
            os_name: Some("Android"),
            os_version: Some("14"),
            device_make: None,
            device_model: None,
            android_sdk: Some(34),
        },
        InnerTubeClientProfile {
            name: "IOS",
            version: "20.10.4",
            client_id: "5",
            user_agent: "com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)",
            os_name: Some("iPhone"),
            os_version: Some("18.3.2.22D82"),
            device_make: Some("Apple"),
            device_model: Some("iPhone16,2"),
            android_sdk: None,
        },
    ];

    let mut last_err = String::from("No playable audio stream found");
    let mut verified = Vec::new();

    for profile in clients {
        let visitor_data =
            fetch_visitor_data(client, profile.name, profile.version, profile.user_agent).await;

        let mut client_obj = json!({
            "clientName": profile.name,
            "clientVersion": profile.version,
            "userAgent": profile.user_agent,
            "hl": "es",
            "gl": "US"
        });
        if !visitor_data.is_empty() {
            client_obj["visitorData"] = json!(visitor_data);
        }
        if let Some(os) = profile.os_name {
            client_obj["osName"] = json!(os);
        }
        if let Some(ver) = profile.os_version {
            client_obj["osVersion"] = json!(ver);
        }
        if let Some(make) = profile.device_make {
            client_obj["deviceMake"] = json!(make);
        }
        if let Some(model) = profile.device_model {
            client_obj["deviceModel"] = json!(model);
        }
        if let Some(sdk) = profile.android_sdk {
            client_obj["androidSdkVersion"] = json!(sdk);
        }

        let payload = json!({
            "videoId": video_id,
            "contentCheckOk": true,
            "racyCheckOk": true,
            "context": {
                "client": client_obj
            }
        });

        let mut req = client
            .post(YT_PLAYER_URL)
            .header("User-Agent", profile.user_agent)
            .header("Content-Type", "application/json")
            .header("X-YouTube-Client-Name", profile.client_id)
            .header("X-YouTube-Client-Version", profile.version);
        if !visitor_data.is_empty() {
            req = req.header("X-Goog-Visitor-Id", &visitor_data);
        }

        let resp = match req.json(&payload).send().await {
            Ok(r) => r,
            Err(e) => {
                last_err = e.to_string();
                continue;
            }
        };

        let root: Value = match resp.json().await {
            Ok(v) => v,
            Err(e) => {
                last_err = e.to_string();
                continue;
            }
        };

        let candidates = collect_audio_candidates(&root, video_id, profile.user_agent);
        for cand in candidates {
            if verify_stream_url(client, &cand.url, profile.user_agent).await {
                verified.push(cand);
                if verified.len() >= max_candidates {
                    return Ok(verified);
                }
            }
        }

        if let Some(reason) = root.pointer("/playabilityStatus/reason").and_then(|v| v.as_str()) {
            last_err = format!("{}: {}", profile.name, reason);
        } else {
            last_err = format!("{}: streams rejected (403)", profile.name);
        }
    }

    if !verified.is_empty() {
        return Ok(verified);
    }
    Err(anyhow!(last_err))
}

fn collect_audio_candidates(root: &Value, video_id: &str, user_agent: &str) -> Vec<StreamInfo> {
    let mut out = Vec::new();
    let mut headers = HashMap::new();
    headers.insert("User-Agent".to_string(), user_agent.to_string());

    // 1. Progressive formats (itag 18 mp4 with AAC audio — reliably HTTP 200 without poToken)
    if let Some(formats) = root.pointer("/streamingData/formats").and_then(|v| v.as_array()) {
        for fmt in formats {
            let mime = fmt.get("mimeType").and_then(|v| v.as_str()).unwrap_or("");
            if let Some(url) = fmt.get("url").and_then(|v| v.as_str()) {
                if !url.is_empty() && mime.contains("mp4") {
                    let bitrate = fmt.get("bitrate").and_then(|v| v.as_i64()).unwrap_or(128_000);
                    out.push(StreamInfo {
                        track_id: video_id.to_string(),
                        url: url.to_string(),
                        mime_type: mime.to_string(),
                        bitrate,
                        is_local: false,
                        headers: headers.clone(),
                    });
                }
            }
        }
    }

    // 2. Adaptive audio-only formats (sorted with mp4 AAC preferred over webm)
    if let Some(adaptive) = root
        .pointer("/streamingData/adaptiveFormats")
        .and_then(|v| v.as_array())
    {
        let mut adaptive_list: Vec<(i64, StreamInfo)> = Vec::new();
        for fmt in adaptive {
            let mime = fmt.get("mimeType").and_then(|v| v.as_str()).unwrap_or("");
            if !mime.starts_with("audio/") {
                continue;
            }
            let url = match fmt.get("url").and_then(|v| v.as_str()) {
                Some(u) if !u.is_empty() => u,
                _ => continue,
            };
            let bitrate = fmt.get("bitrate").and_then(|v| v.as_i64()).unwrap_or(0);
            let bonus: i64 = if mime.contains("audio/mp4") { 500_000 } else { 50_000 };
            adaptive_list.push((
                bitrate + bonus,
                StreamInfo {
                    track_id: video_id.to_string(),
                    url: url.to_string(),
                    mime_type: mime.to_string(),
                    bitrate,
                    is_local: false,
                    headers: headers.clone(),
                },
            ));
        }
        adaptive_list.sort_by(|a, b| b.0.cmp(&a.0));
        for (_, s) in adaptive_list.into_iter().take(2) {
            out.push(s);
        }
    }

    out
}

/// Fetches coherent Radio / Up Next recommendations directly from YouTube Music's
/// RDAMVM neural radio endpoint (matches vibe, mood, language, era, and subgenre).
pub async fn fetch_radio_tracks(
    client: &reqwest::Client,
    seed_video_id: &str,
    fallback_genres: &[String],
    limit: usize,
) -> Result<Vec<Track>> {
    let body = json!({
        "context": {
            "client": {
                "clientName": "WEB_REMIX",
                "clientVersion": "1.20250101.01.00",
                "hl": "es",
                "gl": "US"
            }
        },
        "videoId": seed_video_id,
        "playlistId": format!("RDAMVM{}", seed_video_id),
        "isAudioOnly": true
    });

    let resp = client
        .post(YTM_NEXT_URL)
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
    let mut raw = Vec::new();
    extract_panel_videos(&root, fallback_genres, &mut raw);

    let mut seen = std::collections::HashSet::new();
    seen.insert(seed_video_id.to_string());
    let mut out = Vec::new();
    for t in raw {
        if seen.insert(t.id.clone()) {
            out.push(t);
            if out.len() >= limit {
                break;
            }
        }
    }
    Ok(out)
}

fn extract_panel_videos(val: &Value, fallback_genres: &[String], out: &mut Vec<Track>) {
    match val {
        Value::Object(map) => {
            if let Some(item) = map.get("playlistPanelVideoRenderer") {
                if let Some(parsed) = parse_panel_video(item, fallback_genres) {
                    out.push(parsed);
                }
            }
            for v in map.values() {
                extract_panel_videos(v, fallback_genres, out);
            }
        }
        Value::Array(arr) => {
            for v in arr {
                extract_panel_videos(v, fallback_genres, out);
            }
        }
        _ => {}
    }
}

fn parse_panel_video(item: &Value, fallback_genres: &[String]) -> Option<Track> {
    let video_id = item.get("videoId")?.as_str()?.trim().to_string();
    if video_id.is_empty() {
        return None;
    }

    let title = item
        .pointer("/title/runs/0/text")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .trim()
        .to_string();
    if title.is_empty() {
        return None;
    }

    let artist = item
        .pointer("/longBylineText/runs/0/text")
        .or_else(|| item.pointer("/shortBylineText/runs/0/text"))
        .and_then(|v| v.as_str())
        .unwrap_or("Artista")
        .replace(" - Topic", "")
        .trim()
        .to_string();

    let duration_sec = item
        .pointer("/lengthText/runs/0/text")
        .and_then(|v| v.as_str())
        .map(parse_duration_text)
        .unwrap_or(0);

    let cover_url = item
        .pointer("/thumbnail/thumbnails")
        .and_then(|v| v.as_array())
        .and_then(|arr| arr.last())
        .and_then(|t| t.get("url"))
        .and_then(|v| v.as_str())
        .map(upgrade_cover_url)
        .unwrap_or_default();

    Some(Track {
        id: video_id,
        title,
        artist,
        album: String::new(),
        duration_sec,
        cover_url,
        local_cover_path: None,
        genres: fallback_genres.to_vec(),
        audio_path: None,
        is_liked: false,
        play_count: 0,
        last_played_at: None,
    })
}

fn extract_yt_video_renderers(val: &Value, out: &mut Vec<(String, String, String, i64)>) {
    match val {
        Value::Object(map) => {
            if let Some(vr) = map.get("videoRenderer") {
                let vid = vr.get("videoId").and_then(|v| v.as_str()).unwrap_or("").trim();
                if !vid.is_empty() {
                    let title: String = vr
                        .pointer("/title/runs")
                        .and_then(|v| v.as_array())
                        .map(|arr| {
                            arr.iter()
                                .filter_map(|r| r.get("text").and_then(|t| t.as_str()))
                                .collect::<Vec<_>>()
                                .join("")
                        })
                        .unwrap_or_default();
                    let channel: String = vr
                        .pointer("/ownerText/runs/0/text")
                        .and_then(|v| v.as_str())
                        .unwrap_or("")
                        .trim()
                        .to_string();
                    let dur_str = vr
                        .pointer("/lengthText/simpleText")
                        .and_then(|v| v.as_str())
                        .unwrap_or("");
                    let dur = parse_duration_text(dur_str);
                    out.push((vid.to_string(), title, channel, dur));
                }
            }
            for v in map.values() {
                extract_yt_video_renderers(v, out);
            }
        }
        Value::Array(arr) => {
            for v in arr {
                extract_yt_video_renderers(v, out);
            }
        }
        _ => {}
    }
}

async fn find_best_music_video(
    client: &reqwest::Client,
    title: &str,
    artist: &str,
    fallback_id: &str,
) -> (String, String, String) {
    let query = format!("{} {} official music video", artist.trim(), title.trim());
    let body = json!({
        "context": {
            "client": {
                "clientName": "WEB",
                "clientVersion": "2.20260708.00.00",
                "hl": "es",
                "gl": "US"
            }
        },
        "query": query,
        "params": "EgIQAQ%3D%3D"
    });

    let resp = match client
        .post(YT_SEARCH_URL)
        .header(
            "User-Agent",
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36",
        )
        .json(&body)
        .send()
        .await
    {
        Ok(r) => r,
        Err(_) => return (fallback_id.to_string(), title.to_string(), artist.to_string()),
    };

    let Ok(root) = resp.json::<Value>().await else {
        return (fallback_id.to_string(), title.to_string(), artist.to_string());
    };

    let mut items = Vec::new();
    extract_yt_video_renderers(&root, &mut items);
    if items.is_empty() {
        return (fallback_id.to_string(), title.to_string(), artist.to_string());
    }

    let artist_low = artist.to_lowercase();
    let title_low = title.to_lowercase();
    let mut best_score = i32::MIN;
    let mut best = (fallback_id.to_string(), title.to_string(), artist.to_string());

    for (vid, vtitle, vch, dur) in items.into_iter().take(10) {
        let vt = vtitle.to_lowercase();
        let vc = vch.to_lowercase();
        let mut sc: i32 = 100;

        if vt.contains("official music video") || vt.contains("official video") || vt.contains("video oficial") || vt.contains("video musical") {
            sc += 55;
        } else if vt.contains("m/v") || vt.contains("(mv)") || vt.contains("[mv]") || vt.contains("videoclip") {
            sc += 45;
        }
        if vc.contains("vevo") || (!artist_low.is_empty() && vc.contains(&artist_low)) {
            sc += 25;
        }
        if !title_low.is_empty() && vt.contains(&title_low) {
            sc += 20;
        }

        for bad in ["lyric", "letra", "karaoke", "reaction", "reacción", "cover", "audio", "slowed", "reverb", "8d", "remix", "instrumental", "tutorial"] {
            if vt.contains(bad) && !title_low.contains(bad) {
                sc -= 45;
            }
        }
        if vt.contains("live") || vt.contains("en vivo") || vt.contains("concert") {
            sc -= 20;
        }
        if dur >= 90 && dur <= 600 {
            sc += 20;
        } else if dur > 0 && (dur < 60 || dur > 900) {
            sc -= 60;
        }

        if sc > best_score {
            best_score = sc;
            best = (vid, vtitle, vch);
        }
    }

    best
}

async fn verify_hls_manifest(client: &reqwest::Client, url: &str, user_agent: &str) -> bool {
    if let Ok(resp) = client
        .get(url)
        .header("User-Agent", user_agent)
        .send()
        .await
    {
        if resp.status().is_success() {
            if let Ok(text) = resp.text().await {
                return text.contains("#EXTM3U");
            }
        }
    }
    false
}

async fn resolve_video_stream_for_id(
    client: &reqwest::Client,
    video_id: &str,
    title: &str,
    channel: &str,
) -> Result<MusicVideoStream> {
    let clients = [
        InnerTubeClientProfile {
            name: "IOS_PRODUCER",
            version: "0.147.945",
            client_id: "92",
            user_agent: "com.google.ios.youtubeproducer/0.147.945 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)",
            os_name: Some("iPhone"),
            os_version: Some("18.3.2.22D82"),
            device_make: Some("Apple"),
            device_model: Some("iPhone16,2"),
            android_sdk: None,
        },
        InnerTubeClientProfile {
            name: "VISIONOS",
            version: "1.02",
            client_id: "101",
            user_agent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15",
            os_name: Some("visionOS"),
            os_version: Some("26.5.23O471"),
            device_make: Some("Apple"),
            device_model: Some("RealityDevice17,1"),
            android_sdk: None,
        },
        InnerTubeClientProfile {
            name: "ANDROID",
            version: "20.10.38",
            client_id: "3",
            user_agent: "com.google.android.youtube/20.10.38 (Linux; U; Android 14) gzip",
            os_name: Some("Android"),
            os_version: Some("14"),
            device_make: None,
            device_model: None,
            android_sdk: Some(34),
        },
    ];

    let mut last_err = String::from("No se encontró un stream de video reproducible");

    for profile in clients {
        let visitor_data =
            fetch_visitor_data(client, profile.name, profile.version, profile.user_agent).await;

        let mut client_obj = json!({
            "clientName": profile.name,
            "clientVersion": profile.version,
            "userAgent": profile.user_agent,
            "hl": "es",
            "gl": "US"
        });
        if !visitor_data.is_empty() {
            client_obj["visitorData"] = json!(visitor_data);
        }
        if let Some(os) = profile.os_name {
            client_obj["osName"] = json!(os);
        }
        if let Some(ver) = profile.os_version {
            client_obj["osVersion"] = json!(ver);
        }
        if let Some(make) = profile.device_make {
            client_obj["deviceMake"] = json!(make);
        }
        if let Some(model) = profile.device_model {
            client_obj["deviceModel"] = json!(model);
        }
        if let Some(sdk) = profile.android_sdk {
            client_obj["androidSdkVersion"] = json!(sdk);
        }

        let payload = json!({
            "videoId": video_id,
            "contentCheckOk": true,
            "racyCheckOk": true,
            "context": { "client": client_obj }
        });

        let mut req = client
            .post(YT_PLAYER_URL)
            .header("User-Agent", profile.user_agent)
            .header("Content-Type", "application/json")
            .header("X-YouTube-Client-Name", profile.client_id)
            .header("X-YouTube-Client-Version", profile.version);
        if !visitor_data.is_empty() {
            req = req.header("X-Goog-Visitor-Id", &visitor_data);
        }

        let Ok(resp) = req.json(&payload).send().await else {
            continue;
        };
        let Ok(root) = resp.json::<Value>().await else {
            continue;
        };

        let mut headers = HashMap::new();
        headers.insert("User-Agent".to_string(), profile.user_agent.to_string());

        // 1. Prefer verified HLS manifest (muxed H.264 video + AAC audio, adaptive quality, exempt from 403)
        if let Some(hls) = root
            .pointer("/streamingData/hlsManifestUrl")
            .and_then(|v| v.as_str())
        {
            if !hls.is_empty() && verify_hls_manifest(client, hls, profile.user_agent).await {
                return Ok(MusicVideoStream {
                    video_id: video_id.to_string(),
                    title: title.to_string(),
                    channel: channel.to_string(),
                    url: hls.to_string(),
                    is_hls: true,
                    headers,
                });
            }
        }

        // 2. Fallback: progressive muxed MP4 formats (itag 18/22)
        if let Some(formats) = root.pointer("/streamingData/formats").and_then(|v| v.as_array()) {
            for fmt in formats {
                let mime = fmt.get("mimeType").and_then(|v| v.as_str()).unwrap_or("");
                if let Some(url) = fmt.get("url").and_then(|v| v.as_str()) {
                    if !url.is_empty()
                        && mime.contains("video/mp4")
                        && verify_stream_url(client, url, profile.user_agent).await
                    {
                        return Ok(MusicVideoStream {
                            video_id: video_id.to_string(),
                            title: title.to_string(),
                            channel: channel.to_string(),
                            url: url.to_string(),
                            is_hls: false,
                            headers,
                        });
                    }
                }
            }
        }

        if let Some(reason) = root.pointer("/playabilityStatus/reason").and_then(|v| v.as_str()) {
            last_err = format!("{}: {}", profile.name, reason);
        }
    }

    Err(anyhow!(last_err))
}

/// Finds the official music video on YouTube for a track and resolves a verified
/// HLS or MP4 video+audio stream ready for in-app playback.
pub async fn resolve_music_video(
    client: &reqwest::Client,
    title: &str,
    artist: &str,
    fallback_video_id: &str,
) -> Result<MusicVideoStream> {
    let (vid, vtitle, vchannel) = find_best_music_video(client, title, artist, fallback_video_id).await;
    match resolve_video_stream_for_id(client, &vid, &vtitle, &vchannel).await {
        Ok(stream) => Ok(stream),
        Err(_) if vid != fallback_video_id && !fallback_video_id.is_empty() => {
            resolve_video_stream_for_id(client, fallback_video_id, title, artist).await
        }
        Err(e) => Err(e),
    }
}
