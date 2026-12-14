use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Track {
    pub id: String, // YouTube video_id
    pub title: String,
    pub artist: String,
    pub album: String,
    pub duration_sec: i64,
    pub cover_url: String,
    pub local_cover_path: Option<String>,
    pub genres: Vec<String>,
    pub audio_path: Option<String>, // Some(...) when downloaded offline
    pub is_liked: bool,
    pub play_count: i64,
    pub last_played_at: Option<i64>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct StreamInfo {
    pub track_id: String,
    pub url: String,
    pub mime_type: String,
    pub bitrate: i64,
    pub is_local: bool,
    pub headers: std::collections::HashMap<String, String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Playlist {
    pub id: i64,
    pub name: String,
    pub description: String,
    pub cover_url: Option<String>,
    pub track_count: i64,
    pub created_at: i64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct GenreMix {
    pub title: String,
    pub subtitle: String,
    pub genre: String,
    pub tracks: Vec<Track>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct HomeFeed {
    pub recent: Vec<Track>,
    pub liked: Vec<Track>,
    pub mixes: Vec<GenreMix>,
    pub recommended: Vec<Track>,
    pub top_genres: Vec<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct CoverPalette {
    pub dominant_hex: String,
    pub accent_hex: String,
    pub background_hex: String,
    pub surface_hex: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct DownloadStats {
    pub track_count: i64,
    pub total_bytes: u64,
    pub tracks: Vec<Track>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ArtistCard {
    pub id: i64,
    pub name: String,
    pub picture_url: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ImportPlaylistResult {
    pub playlist: Playlist,
    pub imported_count: usize,
    pub total_found: usize,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ApiResponse<T: Serialize> {
    pub ok: bool,
    pub data: Option<T>,
    pub error: Option<String>,
}

impl<T: Serialize> ApiResponse<T> {
    pub fn success(data: T) -> String {
        serde_json::to_string(&Self {
            ok: true,
            data: Some(data),
            error: None,
        })
        .unwrap_or_else(|_| r#"{"ok":false,"error":"serialization_error"}"#.to_string())
    }

    pub fn err(msg: impl ToString) -> String {
        serde_json::to_string(&Self {
            ok: false,
            data: None,
            error: Some(msg.to_string()),
        })
        .unwrap_or_else(|_| r#"{"ok":false,"error":"serialization_error"}"#.to_string())
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct MusicVideoStream {
    pub video_id: String,
    pub title: String,
    pub channel: String,
    pub url: String,
    pub is_hls: bool,
    pub headers: std::collections::HashMap<String, String>,
}
