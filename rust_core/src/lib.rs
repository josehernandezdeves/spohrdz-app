mod db;
mod downloader;
mod importer;
mod innertube;
mod metadata;
mod models;
mod palette;
mod recommender;
mod shazam;
mod shazam_hanning;

use once_cell::sync::{Lazy, OnceCell};
use std::ffi::{CStr, CString};
use std::os::raw::c_char;
use std::path::PathBuf;
use std::sync::Arc;
use tokio::runtime::Runtime;

use crate::db::Database;
use crate::models::{ApiResponse, StreamInfo, Track};

struct AppState {
    db: Arc<Database>,
    http: reqwest::Client,
    data_dir: PathBuf,
}

static RUNTIME: Lazy<Runtime> = Lazy::new(|| {
    tokio::runtime::Builder::new_multi_thread()
        .worker_threads(2)
        .enable_all()
        .build()
        .expect("Failed to create Tokio runtime")
});

static STATE: OnceCell<AppState> = OnceCell::new();

fn c_str_to_string(ptr: *const c_char) -> String {
    if ptr.is_null() {
        return String::new();
    }
    unsafe { CStr::from_ptr(ptr).to_string_lossy().into_owned() }
}

fn string_to_c_char(s: String) -> *mut c_char {
    CString::new(s)
        .unwrap_or_else(|_| CString::new(r#"{"ok":false,"error":"nul_byte"}"#).unwrap())
        .into_raw()
}

fn get_state() -> Result<&'static AppState, String> {
    STATE
        .get()
        .ok_or_else(|| "Engine not initialized. Call spohrdz_init first.".to_string())
}

#[no_mangle]
pub extern "C" fn spohrdz_free_string(ptr: *mut c_char) {
    if !ptr.is_null() {
        unsafe {
            let _ = CString::from_raw(ptr);
        }
    }
}

#[no_mangle]
pub extern "C" fn spohrdz_init(data_dir_ptr: *const c_char) -> *mut c_char {
    let dir_str = c_str_to_string(data_dir_ptr);
    if STATE.get().is_some() {
        return string_to_c_char(ApiResponse::success(true));
    }

    let data_dir = PathBuf::from(&dir_str);
    let db_path = data_dir.join("spohrdz.db");

    let db = match Database::open(&db_path) {
        Ok(d) => Arc::new(d),
        Err(e) => return string_to_c_char(ApiResponse::<bool>::err(e)),
    };

    let http = match reqwest::Client::builder()
        .local_address(std::net::IpAddr::V4(std::net::Ipv4Addr::UNSPECIFIED))
        .timeout(std::time::Duration::from_secs(15))
        .connect_timeout(std::time::Duration::from_secs(8))
        .build()
    {
        Ok(c) => c,
        Err(_) => match reqwest::Client::builder()
            .timeout(std::time::Duration::from_secs(15))
            .connect_timeout(std::time::Duration::from_secs(8))
            .build()
        {
            Ok(c) => c,
            Err(e) => return string_to_c_char(ApiResponse::<bool>::err(e)),
        },
    };

    let _ = STATE.set(AppState { db, http, data_dir });
    string_to_c_char(ApiResponse::success(true))
}

#[no_mangle]
pub extern "C" fn spohrdz_search(query_ptr: *const c_char, limit: i32) -> *mut c_char {
    let query = c_str_to_string(query_ptr);
    let state = match get_state() {
        Ok(s) => s,
        Err(e) => return string_to_c_char(ApiResponse::<Vec<Track>>::err(e)),
    };

    let _ = state.db.save_search_query(&query);
    let lim = if limit <= 0 { 15 } else { limit as usize };

    let res = RUNTIME.block_on(async {
        let tracks = innertube::search_songs(&state.http, &query, lim).await?;
        Ok::<Vec<Track>, anyhow::Error>(state.db.hydrate_tracks(tracks))
    });

    match res {
        Ok(tracks) => string_to_c_char(ApiResponse::success(tracks)),
        Err(e) => string_to_c_char(ApiResponse::<Vec<Track>>::err(e)),
    }
}

#[no_mangle]
pub extern "C" fn spohrdz_resolve_stream(video_id_ptr: *const c_char) -> *mut c_char {
    let video_id = c_str_to_string(video_id_ptr);
    let state = match get_state() {
        Ok(s) => s,
        Err(e) => return string_to_c_char(ApiResponse::<StreamInfo>::err(e)),
    };

    // Offline-first: if downloaded locally and file is valid (>32KB), return local path immediately
    if let Ok(Some(track)) = state.db.get_track(&video_id) {
        if let Some(audio_path) = track.audio_path {
            if let Ok(meta) = std::fs::metadata(&audio_path) {
                if meta.len() >= 32_768 {
                    return string_to_c_char(ApiResponse::success(StreamInfo {
                        track_id: video_id,
                        url: audio_path,
                        mime_type: "audio/local".to_string(),
                        bitrate: 0,
                        is_local: true,
                        headers: std::collections::HashMap::new(),
                    }));
                } else {
                    let _ = std::fs::remove_file(&audio_path);
                    let _ = state.db.set_offline_paths(&video_id, None, None);
                }
            }
        }
    }

    let res = RUNTIME.block_on(async { innertube::resolve_audio_stream(&state.http, &video_id).await });
    match res {
        Ok(stream) => string_to_c_char(ApiResponse::success(stream)),
        Err(e) => string_to_c_char(ApiResponse::<StreamInfo>::err(e)),
    }
}

#[no_mangle]
pub extern "C" fn spohrdz_cache_audio(video_id_ptr: *const c_char) -> *mut c_char {
    let video_id = c_str_to_string(video_id_ptr);
    let state = match get_state() {
        Ok(s) => s,
        Err(e) => return string_to_c_char(ApiResponse::<String>::err(e)),
    };

    let res = RUNTIME.block_on(async {
        downloader::cache_stream_to_file(&state.http, &state.data_dir, &video_id).await
    });
    match res {
        Ok(path) => string_to_c_char(ApiResponse::success(path)),
        Err(e) => string_to_c_char(ApiResponse::<String>::err(e)),
    }
}

#[no_mangle]
pub extern "C" fn spohrdz_record_play(track_json_ptr: *const c_char, listen_ratio: f64) -> *mut c_char {
    let track_json = c_str_to_string(track_json_ptr);
    let state = match get_state() {
        Ok(s) => s,
        Err(e) => return string_to_c_char(ApiResponse::<bool>::err(e)),
    };

    let track: Track = match serde_json::from_str(&track_json) {
        Ok(t) => t,
        Err(e) => return string_to_c_char(ApiResponse::<bool>::err(e)),
    };

    match state.db.record_play_event(&track, listen_ratio) {
        Ok(_) => string_to_c_char(ApiResponse::success(true)),
        Err(e) => string_to_c_char(ApiResponse::<bool>::err(e)),
    }
}

#[no_mangle]
pub extern "C" fn spohrdz_toggle_like(track_json_ptr: *const c_char) -> *mut c_char {
    let track_json = c_str_to_string(track_json_ptr);
    let state = match get_state() {
        Ok(s) => s,
        Err(e) => return string_to_c_char(ApiResponse::<bool>::err(e)),
    };

    let track: Track = match serde_json::from_str(&track_json) {
        Ok(t) => t,
        Err(e) => return string_to_c_char(ApiResponse::<bool>::err(e)),
    };

    match state.db.toggle_like(&track) {
        Ok(liked) => string_to_c_char(ApiResponse::success(liked)),
        Err(e) => string_to_c_char(ApiResponse::<bool>::err(e)),
    }
}

#[no_mangle]
pub extern "C" fn spohrdz_get_recommendations(
    current_track_json_ptr: *const c_char,
    limit: i32,
) -> *mut c_char {
    let raw = c_str_to_string(current_track_json_ptr);
    let state = match get_state() {
        Ok(s) => s,
        Err(e) => return string_to_c_char(ApiResponse::<Vec<Track>>::err(e)),
    };

    let current: Option<Track> = if raw.trim().is_empty() {
        None
    } else {
        serde_json::from_str(&raw).ok()
    };
    let lim = if limit <= 0 { 12 } else { limit as usize };

    let res = RUNTIME.block_on(async {
        recommender::get_recommendations(&state.http, &state.db, current.as_ref(), lim).await
    });

    match res {
        Ok(list) => string_to_c_char(ApiResponse::success(list)),
        Err(e) => string_to_c_char(ApiResponse::<Vec<Track>>::err(e)),
    }
}

#[no_mangle]
pub extern "C" fn spohrdz_get_home_feed() -> *mut c_char {
    let state = match get_state() {
        Ok(s) => s,
        Err(e) => return string_to_c_char(ApiResponse::<models::HomeFeed>::err(e)),
    };

    let res = RUNTIME.block_on(async { recommender::build_home_feed(&state.http, &state.db).await });
    match res {
        Ok(feed) => string_to_c_char(ApiResponse::success(feed)),
        Err(e) => string_to_c_char(ApiResponse::<models::HomeFeed>::err(e)),
    }
}

#[no_mangle]
pub extern "C" fn spohrdz_download_track(track_json_ptr: *const c_char) -> *mut c_char {
    let raw = c_str_to_string(track_json_ptr);
    let state = match get_state() {
        Ok(s) => s,
        Err(e) => return string_to_c_char(ApiResponse::<Track>::err(e)),
    };

    let track: Track = match serde_json::from_str(&raw) {
        Ok(t) => t,
        Err(e) => return string_to_c_char(ApiResponse::<Track>::err(e)),
    };

    let res = RUNTIME.block_on(async {
        downloader::download_track_offline(&state.http, &state.db, &state.data_dir, track).await
    });

    match res {
        Ok(updated) => string_to_c_char(ApiResponse::success(updated)),
        Err(e) => string_to_c_char(ApiResponse::<Track>::err(e)),
    }
}

#[no_mangle]
pub extern "C" fn spohrdz_delete_download(track_id_ptr: *const c_char) -> *mut c_char {
    let track_id = c_str_to_string(track_id_ptr);
    let state = match get_state() {
        Ok(s) => s,
        Err(e) => return string_to_c_char(ApiResponse::<bool>::err(e)),
    };

    let res = RUNTIME.block_on(async { downloader::delete_offline_track(&state.db, &track_id).await });
    match res {
        Ok(_) => string_to_c_char(ApiResponse::success(true)),
        Err(e) => string_to_c_char(ApiResponse::<bool>::err(e)),
    }
}

#[no_mangle]
pub extern "C" fn spohrdz_get_downloads() -> *mut c_char {
    let state = match get_state() {
        Ok(s) => s,
        Err(e) => return string_to_c_char(ApiResponse::<models::DownloadStats>::err(e)),
    };

    match downloader::get_download_stats(&state.db) {
        Ok(stats) => string_to_c_char(ApiResponse::success(stats)),
        Err(e) => string_to_c_char(ApiResponse::<models::DownloadStats>::err(e)),
    }
}

#[no_mangle]
pub extern "C" fn spohrdz_get_liked() -> *mut c_char {
    let state = match get_state() {
        Ok(s) => s,
        Err(e) => return string_to_c_char(ApiResponse::<Vec<Track>>::err(e)),
    };

    match state.db.get_liked_tracks() {
        Ok(list) => string_to_c_char(ApiResponse::success(list)),
        Err(e) => string_to_c_char(ApiResponse::<Vec<Track>>::err(e)),
    }
}

#[no_mangle]
pub extern "C" fn spohrdz_get_search_history() -> *mut c_char {
    let state = match get_state() {
        Ok(s) => s,
        Err(e) => return string_to_c_char(ApiResponse::<Vec<String>>::err(e)),
    };

    match state.db.get_search_history(12) {
        Ok(list) => string_to_c_char(ApiResponse::success(list)),
        Err(e) => string_to_c_char(ApiResponse::<Vec<String>>::err(e)),
    }
}

#[no_mangle]
pub extern "C" fn spohrdz_extract_palette(
    cover_url_ptr: *const c_char,
    local_cover_ptr: *const c_char,
) -> *mut c_char {
    let cover_url = c_str_to_string(cover_url_ptr);
    let local_cover = c_str_to_string(local_cover_ptr);
    let state = match get_state() {
        Ok(s) => s,
        Err(e) => return string_to_c_char(ApiResponse::<models::CoverPalette>::err(e)),
    };

    let local_opt = if local_cover.trim().is_empty() {
        None
    } else {
        Some(local_cover.as_str())
    };

    let res = RUNTIME.block_on(async { palette::extract_palette(&state.http, &cover_url, local_opt).await });
    match res {
        Ok(pal) => string_to_c_char(ApiResponse::success(pal)),
        Err(e) => string_to_c_char(ApiResponse::<models::CoverPalette>::err(e)),
    }
}

#[no_mangle]
pub extern "C" fn spohrdz_list_playlists() -> *mut c_char {
    let state = match get_state() {
        Ok(s) => s,
        Err(e) => return string_to_c_char(ApiResponse::<Vec<models::Playlist>>::err(e)),
    };
    match state.db.list_playlists() {
        Ok(list) => string_to_c_char(ApiResponse::success(list)),
        Err(e) => string_to_c_char(ApiResponse::<Vec<models::Playlist>>::err(e)),
    }
}

#[no_mangle]
pub extern "C" fn spohrdz_create_playlist(
    name_ptr: *const c_char,
    desc_ptr: *const c_char,
) -> *mut c_char {
    let name = c_str_to_string(name_ptr);
    let desc = c_str_to_string(desc_ptr);
    let state = match get_state() {
        Ok(s) => s,
        Err(e) => return string_to_c_char(ApiResponse::<models::Playlist>::err(e)),
    };
    match state.db.create_playlist(&name, &desc) {
        Ok(pl) => string_to_c_char(ApiResponse::success(pl)),
        Err(e) => string_to_c_char(ApiResponse::<models::Playlist>::err(e)),
    }
}

#[no_mangle]
pub extern "C" fn spohrdz_delete_playlist(playlist_id: i64) -> *mut c_char {
    let state = match get_state() {
        Ok(s) => s,
        Err(e) => return string_to_c_char(ApiResponse::<bool>::err(e)),
    };
    match state.db.delete_playlist(playlist_id) {
        Ok(_) => string_to_c_char(ApiResponse::success(true)),
        Err(e) => string_to_c_char(ApiResponse::<bool>::err(e)),
    }
}

#[no_mangle]
pub extern "C" fn spohrdz_add_to_playlist(
    playlist_id: i64,
    track_json_ptr: *const c_char,
) -> *mut c_char {
    let raw = c_str_to_string(track_json_ptr);
    let state = match get_state() {
        Ok(s) => s,
        Err(e) => return string_to_c_char(ApiResponse::<bool>::err(e)),
    };
    let track: Track = match serde_json::from_str(&raw) {
        Ok(t) => t,
        Err(e) => return string_to_c_char(ApiResponse::<bool>::err(e)),
    };
    match state.db.add_track_to_playlist(playlist_id, &track) {
        Ok(_) => string_to_c_char(ApiResponse::success(true)),
        Err(e) => string_to_c_char(ApiResponse::<bool>::err(e)),
    }
}

#[no_mangle]
pub extern "C" fn spohrdz_get_playlist_tracks(playlist_id: i64) -> *mut c_char {
    let state = match get_state() {
        Ok(s) => s,
        Err(e) => return string_to_c_char(ApiResponse::<Vec<Track>>::err(e)),
    };
    match state.db.get_playlist_tracks(playlist_id) {
        Ok(list) => string_to_c_char(ApiResponse::success(list)),
        Err(e) => string_to_c_char(ApiResponse::<Vec<Track>>::err(e)),
    }
}

#[no_mangle]
pub extern "C" fn spohrdz_get_seed_artists(limit: i32) -> *mut c_char {
    let state = match get_state() {
        Ok(s) => s,
        Err(e) => return string_to_c_char(ApiResponse::<Vec<models::ArtistCard>>::err(e)),
    };
    let lim = if limit <= 0 { 24 } else { limit as usize };
    let res = RUNTIME.block_on(async { metadata::get_seed_artists(&state.http, lim).await });
    match res {
        Ok(list) => string_to_c_char(ApiResponse::success(list)),
        Err(e) => string_to_c_char(ApiResponse::<Vec<models::ArtistCard>>::err(e)),
    }
}

#[no_mangle]
pub extern "C" fn spohrdz_search_artists(query_ptr: *const c_char, limit: i32) -> *mut c_char {
    let query = c_str_to_string(query_ptr);
    let state = match get_state() {
        Ok(s) => s,
        Err(e) => return string_to_c_char(ApiResponse::<Vec<models::ArtistCard>>::err(e)),
    };
    let lim = if limit <= 0 { 15 } else { limit as usize };
    let res = RUNTIME.block_on(async { metadata::search_artists(&state.http, &query, lim).await });
    match res {
        Ok(list) => string_to_c_char(ApiResponse::success(list)),
        Err(e) => string_to_c_char(ApiResponse::<Vec<models::ArtistCard>>::err(e)),
    }
}

#[no_mangle]
pub extern "C" fn spohrdz_get_related_artists(artist_id: i64, limit: i32) -> *mut c_char {
    let state = match get_state() {
        Ok(s) => s,
        Err(e) => return string_to_c_char(ApiResponse::<Vec<models::ArtistCard>>::err(e)),
    };
    let lim = if limit <= 0 { 9 } else { limit as usize };
    let res = RUNTIME.block_on(async { metadata::get_related_artists(&state.http, artist_id, lim).await });
    match res {
        Ok(list) => string_to_c_char(ApiResponse::success(list)),
        Err(e) => string_to_c_char(ApiResponse::<Vec<models::ArtistCard>>::err(e)),
    }
}

#[no_mangle]
pub extern "C" fn spohrdz_complete_onboarding(artists_json_ptr: *const c_char) -> *mut c_char {
    let raw = c_str_to_string(artists_json_ptr);
    let state = match get_state() {
        Ok(s) => s,
        Err(e) => return string_to_c_char(ApiResponse::<bool>::err(e)),
    };

    let names: Vec<String> = match serde_json::from_str(&raw) {
        Ok(v) => v,
        Err(e) => return string_to_c_char(ApiResponse::<bool>::err(e)),
    };

    // Save strong artist affinity and enrich genre affinity from Deezer/iTunes metadata
    RUNTIME.block_on(async {
        for name in &names {
            let _ = state.db.bump_artist_affinity(name, 6.0);
        }
        // Fetch genres for up to 5 selected artists so onboarding finishes quickly
        for name in names.iter().take(5) {
            if let Ok(Some(meta)) = metadata::fetch_metadata(&state.http, name).await {
                for g in meta.genres {
                    let _ = state.db.bump_genre_affinity(&g, 4.0);
                }
            }
        }
    });

    string_to_c_char(ApiResponse::success(true))
}

#[no_mangle]
pub extern "C" fn spohrdz_import_playlist_url(url_ptr: *const c_char) -> *mut c_char {
    let url = c_str_to_string(url_ptr);
    let state = match get_state() {
        Ok(s) => s,
        Err(e) => return string_to_c_char(ApiResponse::<models::ImportPlaylistResult>::err(e)),
    };

    let res = RUNTIME.block_on(async {
        importer::import_playlist_from_url(&state.http, &state.db, &url).await
    });

    match res {
        Ok(result) => string_to_c_char(ApiResponse::success(result)),
        Err(e) => string_to_c_char(ApiResponse::<models::ImportPlaylistResult>::err(e)),
    }
}

#[no_mangle]
pub extern "C" fn spohrdz_recognize_pcm(pcm_ptr: *const u8, len: usize) -> *mut c_char {
    if pcm_ptr.is_null() || len == 0 {
        return string_to_c_char(ApiResponse::<shazam::ShazamMatch>::err("Empty audio buffer"));
    }
    let state = match get_state() {
        Ok(s) => s,
        Err(e) => return string_to_c_char(ApiResponse::<shazam::ShazamMatch>::err(e)),
    };

    let bytes = unsafe { std::slice::from_raw_parts(pcm_ptr, len) };
    let res = RUNTIME.block_on(async {
        shazam::recognize_pcm_16khz(&state.http, &state.db, bytes).await
    });

    match res {
        Ok(matched) => string_to_c_char(ApiResponse::success(matched)),
        Err(e) => string_to_c_char(ApiResponse::<shazam::ShazamMatch>::err(e)),
    }
}

#[no_mangle]
pub extern "C" fn spohrdz_resolve_music_video(
    title_ptr: *const c_char,
    artist_ptr: *const c_char,
    fallback_id_ptr: *const c_char,
) -> *mut c_char {
    let title = c_str_to_string(title_ptr);
    let artist = c_str_to_string(artist_ptr);
    let fallback_id = c_str_to_string(fallback_id_ptr);
    let state = match get_state() {
        Ok(s) => s,
        Err(e) => return string_to_c_char(ApiResponse::<models::MusicVideoStream>::err(e)),
    };

    let res = RUNTIME.block_on(async {
        innertube::resolve_music_video(&state.http, &title, &artist, &fallback_id).await
    });

    match res {
        Ok(stream) => string_to_c_char(ApiResponse::success(stream)),
        Err(e) => string_to_c_char(ApiResponse::<models::MusicVideoStream>::err(e)),
    }
}
