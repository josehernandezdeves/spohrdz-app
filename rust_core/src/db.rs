use anyhow::Result;
use chrono::Utc;
use rusqlite::{params, Connection, OptionalExtension};
use std::path::Path;
use std::sync::Mutex;

use crate::models::{Playlist, Track};

pub struct Database {
    conn: Mutex<Connection>,
}

impl Database {
    pub fn open(db_path: &Path) -> Result<Self> {
        if let Some(parent) = db_path.parent() {
            std::fs::create_dir_all(parent)?;
        }
        let conn = Connection::open(db_path)?;
        conn.execute_batch(
            "
            PRAGMA journal_mode = WAL;
            PRAGMA foreign_keys = ON;

            CREATE TABLE IF NOT EXISTS tracks (
                id TEXT PRIMARY KEY,
                title TEXT NOT NULL,
                artist TEXT NOT NULL,
                album TEXT NOT NULL DEFAULT '',
                duration_sec INTEGER NOT NULL DEFAULT 0,
                cover_url TEXT NOT NULL DEFAULT '',
                local_cover_path TEXT,
                genres_json TEXT NOT NULL DEFAULT '[]',
                audio_path TEXT,
                is_liked INTEGER NOT NULL DEFAULT 0,
                play_count INTEGER NOT NULL DEFAULT 0,
                last_played_at INTEGER,
                created_at INTEGER NOT NULL
            );

            CREATE TABLE IF NOT EXISTS play_events (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                track_id TEXT NOT NULL,
                played_at INTEGER NOT NULL,
                listen_ratio REAL NOT NULL,
                skipped_early INTEGER NOT NULL DEFAULT 0,
                completed INTEGER NOT NULL DEFAULT 0,
                FOREIGN KEY(track_id) REFERENCES tracks(id) ON DELETE CASCADE
            );

            CREATE TABLE IF NOT EXISTS genre_affinity (
                genre TEXT PRIMARY KEY,
                score REAL NOT NULL DEFAULT 0.0,
                updated_at INTEGER NOT NULL
            );

            CREATE TABLE IF NOT EXISTS artist_affinity (
                artist TEXT PRIMARY KEY,
                score REAL NOT NULL DEFAULT 0.0,
                updated_at INTEGER NOT NULL
            );

            CREATE TABLE IF NOT EXISTS playlists (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                name TEXT NOT NULL,
                description TEXT NOT NULL DEFAULT '',
                created_at INTEGER NOT NULL
            );

            CREATE TABLE IF NOT EXISTS playlist_tracks (
                playlist_id INTEGER NOT NULL,
                track_id TEXT NOT NULL,
                added_at INTEGER NOT NULL,
                PRIMARY KEY (playlist_id, track_id),
                FOREIGN KEY(playlist_id) REFERENCES playlists(id) ON DELETE CASCADE,
                FOREIGN KEY(track_id) REFERENCES tracks(id) ON DELETE CASCADE
            );

            CREATE TABLE IF NOT EXISTS search_history (
                query TEXT PRIMARY KEY,
                searched_at INTEGER NOT NULL
            );
            ",
        )?;

        Ok(Self {
            conn: Mutex::new(conn),
        })
    }

    pub fn upsert_track(&self, track: &Track) -> Result<()> {
        let conn = self.conn.lock().unwrap();
        let genres_json = serde_json::to_string(&track.genres)?;
        let now = Utc::now().timestamp();
        conn.execute(
            "
            INSERT INTO tracks (
                id, title, artist, album, duration_sec, cover_url, local_cover_path,
                genres_json, audio_path, is_liked, play_count, last_played_at, created_at
            ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13)
            ON CONFLICT(id) DO UPDATE SET
                title = CASE WHEN excluded.title != '' THEN excluded.title ELSE tracks.title END,
                artist = CASE WHEN excluded.artist != '' THEN excluded.artist ELSE tracks.artist END,
                album = CASE WHEN excluded.album != '' THEN excluded.album ELSE tracks.album END,
                duration_sec = CASE WHEN excluded.duration_sec > 0 THEN excluded.duration_sec ELSE tracks.duration_sec END,
                cover_url = CASE WHEN excluded.cover_url != '' THEN excluded.cover_url ELSE tracks.cover_url END,
                local_cover_path = COALESCE(excluded.local_cover_path, tracks.local_cover_path),
                genres_json = CASE WHEN excluded.genres_json != '[]' THEN excluded.genres_json ELSE tracks.genres_json END,
                audio_path = COALESCE(excluded.audio_path, tracks.audio_path)
            ",
            params![
                track.id,
                track.title,
                track.artist,
                track.album,
                track.duration_sec,
                track.cover_url,
                track.local_cover_path,
                genres_json,
                track.audio_path,
                if track.is_liked { 1 } else { 0 },
                track.play_count,
                track.last_played_at,
                now
            ],
        )?;
        Ok(())
    }

    pub fn get_track(&self, id: &str) -> Result<Option<Track>> {
        let conn = self.conn.lock().unwrap();
        let mut stmt = conn.prepare(
            "SELECT id, title, artist, album, duration_sec, cover_url, local_cover_path,
                    genres_json, audio_path, is_liked, play_count, last_played_at
             FROM tracks WHERE id = ?1",
        )?;
        let track = stmt
            .query_row(params![id], Self::row_to_track)
            .optional()?;
        Ok(track)
    }

    pub fn hydrate_tracks(&self, mut tracks: Vec<Track>) -> Vec<Track> {
        for t in &mut tracks {
            if let Ok(Some(saved)) = self.get_track(&t.id) {
                t.is_liked = saved.is_liked;
                t.audio_path = saved.audio_path;
                t.local_cover_path = saved.local_cover_path;
                t.play_count = saved.play_count;
                t.last_played_at = saved.last_played_at;
                if t.genres.is_empty() && !saved.genres.is_empty() {
                    t.genres = saved.genres;
                }
            }
        }
        tracks
    }

    pub fn toggle_like(&self, track: &Track) -> Result<bool> {
        self.upsert_track(track)?;
        let conn = self.conn.lock().unwrap();
        let current: i64 = conn.query_row(
            "SELECT is_liked FROM tracks WHERE id = ?1",
            params![track.id],
            |r| r.get(0),
        )?;
        let new_val = if current == 0 { 1 } else { 0 };
        conn.execute(
            "UPDATE tracks SET is_liked = ?1 WHERE id = ?2",
            params![new_val, track.id],
        )?;
        drop(conn);

        // Update genre & artist affinity strongly when liked
        let delta = if new_val == 1 { 2.5 } else { -1.5 };
        for g in &track.genres {
            let _ = self.bump_genre_affinity(g, delta);
        }
        if !track.artist.is_empty() {
            let _ = self.bump_artist_affinity(&track.artist, delta);
        }

        Ok(new_val == 1)
    }

    pub fn set_offline_paths(
        &self,
        track_id: &str,
        audio_path: Option<&str>,
        local_cover_path: Option<&str>,
    ) -> Result<()> {
        let conn = self.conn.lock().unwrap();
        conn.execute(
            "UPDATE tracks SET audio_path = ?1, local_cover_path = COALESCE(?2, local_cover_path) WHERE id = ?3",
            params![audio_path, local_cover_path, track_id],
        )?;
        Ok(())
    }

    pub fn record_play_event(&self, track: &Track, listen_ratio: f64) -> Result<()> {
        self.upsert_track(track)?;
        let now = Utc::now().timestamp();
        let ratio = listen_ratio.clamp(0.0, 1.0);
        let skipped_early = ratio < 0.20;
        let completed = ratio >= 0.75;

        {
            let conn = self.conn.lock().unwrap();
            conn.execute(
                "INSERT INTO play_events (track_id, played_at, listen_ratio, skipped_early, completed)
                 VALUES (?1, ?2, ?3, ?4, ?5)",
                params![
                    track.id,
                    now,
                    ratio,
                    if skipped_early { 1 } else { 0 },
                    if completed { 1 } else { 0 }
                ],
            )?;
            conn.execute(
                "UPDATE tracks SET play_count = play_count + 1, last_played_at = ?1 WHERE id = ?2",
                params![now, track.id],
            )?;
        }

        let delta = if completed {
            1.4
        } else if skipped_early {
            -0.7
        } else {
            0.4
        };

        for g in &track.genres {
            let _ = self.bump_genre_affinity(g, delta);
        }
        if !track.artist.is_empty() {
            let _ = self.bump_artist_affinity(&track.artist, delta);
        }

        Ok(())
    }

    pub fn bump_genre_affinity(&self, genre: &str, delta: f64) -> Result<()> {
        let g = genre.trim().to_lowercase();
        if g.is_empty() || g == "music" || g == "unknown" {
            return Ok(());
        }
        let now = Utc::now().timestamp();
        let conn = self.conn.lock().unwrap();
        let existing: Option<(f64, i64)> = conn
            .query_row(
                "SELECT score, updated_at FROM genre_affinity WHERE genre = ?1",
                params![g],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )
            .optional()?;

        let new_score = match existing {
            Some((old_score, updated_at)) => {
                // Exponential time decay: half-life ~ 21 days
                let days = ((now - updated_at).max(0) as f64) / 86400.0;
                let decayed = old_score * (-days / 30.0).exp();
                (decayed + delta).clamp(-5.0, 50.0)
            }
            None => delta.clamp(-5.0, 50.0),
        };

        conn.execute(
            "INSERT INTO genre_affinity (genre, score, updated_at) VALUES (?1, ?2, ?3)
             ON CONFLICT(genre) DO UPDATE SET score = excluded.score, updated_at = excluded.updated_at",
            params![g, new_score, now],
        )?;
        Ok(())
    }

    pub fn bump_artist_affinity(&self, artist: &str, delta: f64) -> Result<()> {
        let a = artist.trim().to_lowercase();
        if a.is_empty() {
            return Ok(());
        }
        let now = Utc::now().timestamp();
        let conn = self.conn.lock().unwrap();
        let existing: Option<(f64, i64)> = conn
            .query_row(
                "SELECT score, updated_at FROM artist_affinity WHERE artist = ?1",
                params![a],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )
            .optional()?;

        let new_score = match existing {
            Some((old_score, updated_at)) => {
                let days = ((now - updated_at).max(0) as f64) / 86400.0;
                let decayed = old_score * (-days / 30.0).exp();
                (decayed + delta).clamp(-5.0, 50.0)
            }
            None => delta.clamp(-5.0, 50.0),
        };

        conn.execute(
            "INSERT INTO artist_affinity (artist, score, updated_at) VALUES (?1, ?2, ?3)
             ON CONFLICT(artist) DO UPDATE SET score = excluded.score, updated_at = excluded.updated_at",
            params![a, new_score, now],
        )?;
        Ok(())
    }

    pub fn get_top_genres(&self, limit: usize) -> Result<Vec<(String, f64)>> {
        let conn = self.conn.lock().unwrap();
        let mut stmt = conn.prepare(
            "SELECT genre, score FROM genre_affinity WHERE score > 0.1 ORDER BY score DESC LIMIT ?1",
        )?;
        let rows = stmt
            .query_map(params![limit as i64], |r| Ok((r.get(0)?, r.get(1)?)))?
            .filter_map(|r| r.ok())
            .collect();
        Ok(rows)
    }

    pub fn get_top_artists(&self, limit: usize) -> Result<Vec<(String, f64)>> {
        let conn = self.conn.lock().unwrap();
        let mut stmt = conn.prepare(
            "SELECT artist, score FROM artist_affinity WHERE score > 0.1 ORDER BY score DESC LIMIT ?1",
        )?;
        let rows = stmt
            .query_map(params![limit as i64], |r| Ok((r.get(0)?, r.get(1)?)))?
            .filter_map(|r| r.ok())
            .collect();
        Ok(rows)
    }

    pub fn get_recent_tracks(&self, limit: usize) -> Result<Vec<Track>> {
        let conn = self.conn.lock().unwrap();
        let mut stmt = conn.prepare(
            "SELECT id, title, artist, album, duration_sec, cover_url, local_cover_path,
                    genres_json, audio_path, is_liked, play_count, last_played_at
             FROM tracks WHERE last_played_at IS NOT NULL
             ORDER BY last_played_at DESC LIMIT ?1",
        )?;
        let tracks = stmt
            .query_map(params![limit as i64], Self::row_to_track)?
            .filter_map(|r| r.ok())
            .collect();
        Ok(tracks)
    }

    pub fn get_liked_tracks(&self) -> Result<Vec<Track>> {
        let conn = self.conn.lock().unwrap();
        let mut stmt = conn.prepare(
            "SELECT id, title, artist, album, duration_sec, cover_url, local_cover_path,
                    genres_json, audio_path, is_liked, play_count, last_played_at
             FROM tracks WHERE is_liked = 1
             ORDER BY COALESCE(last_played_at, created_at) DESC",
        )?;
        let tracks = stmt
            .query_map([], Self::row_to_track)?
            .filter_map(|r| r.ok())
            .collect();
        Ok(tracks)
    }

    pub fn get_downloaded_tracks(&self) -> Result<Vec<Track>> {
        let conn = self.conn.lock().unwrap();
        let mut stmt = conn.prepare(
            "SELECT id, title, artist, album, duration_sec, cover_url, local_cover_path,
                    genres_json, audio_path, is_liked, play_count, last_played_at
             FROM tracks WHERE audio_path IS NOT NULL AND audio_path != ''
             ORDER BY created_at DESC",
        )?;
        let tracks = stmt
            .query_map([], Self::row_to_track)?
            .filter_map(|r| r.ok())
            .collect();
        Ok(tracks)
    }

    pub fn get_all_known_tracks(&self, limit: usize) -> Result<Vec<Track>> {
        let conn = self.conn.lock().unwrap();
        let mut stmt = conn.prepare(
            "SELECT id, title, artist, album, duration_sec, cover_url, local_cover_path,
                    genres_json, audio_path, is_liked, play_count, last_played_at
             FROM tracks ORDER BY play_count DESC, created_at DESC LIMIT ?1",
        )?;
        let tracks = stmt
            .query_map(params![limit as i64], Self::row_to_track)?
            .filter_map(|r| r.ok())
            .collect();
        Ok(tracks)
    }

    pub fn save_search_query(&self, query: &str) -> Result<()> {
        let q = query.trim();
        if q.is_empty() {
            return Ok(());
        }
        let now = Utc::now().timestamp();
        let conn = self.conn.lock().unwrap();
        conn.execute(
            "INSERT INTO search_history (query, searched_at) VALUES (?1, ?2)
             ON CONFLICT(query) DO UPDATE SET searched_at = excluded.searched_at",
            params![q, now],
        )?;
        Ok(())
    }

    pub fn get_search_history(&self, limit: usize) -> Result<Vec<String>> {
        let conn = self.conn.lock().unwrap();
        let mut stmt = conn.prepare(
            "SELECT query FROM search_history ORDER BY searched_at DESC LIMIT ?1",
        )?;
        let items = stmt
            .query_map(params![limit as i64], |r| r.get(0))?
            .filter_map(|r| r.ok())
            .collect();
        Ok(items)
    }

    pub fn create_playlist(&self, name: &str, description: &str) -> Result<Playlist> {
        let now = Utc::now().timestamp();
        let conn = self.conn.lock().unwrap();
        conn.execute(
            "INSERT INTO playlists (name, description, created_at) VALUES (?1, ?2, ?3)",
            params![name.trim(), description.trim(), now],
        )?;
        let id = conn.last_insert_rowid();
        Ok(Playlist {
            id,
            name: name.trim().to_string(),
            description: description.trim().to_string(),
            cover_url: None,
            track_count: 0,
            created_at: now,
        })
    }

    pub fn delete_playlist(&self, playlist_id: i64) -> Result<()> {
        let conn = self.conn.lock().unwrap();
        conn.execute("DELETE FROM playlists WHERE id = ?1", params![playlist_id])?;
        Ok(())
    }

    pub fn list_playlists(&self) -> Result<Vec<Playlist>> {
        let conn = self.conn.lock().unwrap();
        let mut stmt = conn.prepare(
            "SELECT p.id, p.name, p.description, p.created_at,
                    COUNT(pt.track_id) as cnt,
                    (SELECT t.cover_url FROM playlist_tracks pt2
                     JOIN tracks t ON t.id = pt2.track_id
                     WHERE pt2.playlist_id = p.id
                     ORDER BY pt2.added_at DESC LIMIT 1) as cover_url
             FROM playlists p
             LEFT JOIN playlist_tracks pt ON pt.playlist_id = p.id
             GROUP BY p.id
             ORDER BY p.created_at DESC",
        )?;
        let items = stmt
            .query_map([], |r| {
                Ok(Playlist {
                    id: r.get(0)?,
                    name: r.get(1)?,
                    description: r.get(2)?,
                    created_at: r.get(3)?,
                    track_count: r.get(4)?,
                    cover_url: r.get(5)?,
                })
            })?
            .filter_map(|r| r.ok())
            .collect();
        Ok(items)
    }

    pub fn add_track_to_playlist(&self, playlist_id: i64, track: &Track) -> Result<()> {
        self.upsert_track(track)?;
        let now = Utc::now().timestamp();
        let conn = self.conn.lock().unwrap();
        conn.execute(
            "INSERT OR IGNORE INTO playlist_tracks (playlist_id, track_id, added_at)
             VALUES (?1, ?2, ?3)",
            params![playlist_id, track.id, now],
        )?;
        Ok(())
    }

    pub fn remove_track_from_playlist(&self, playlist_id: i64, track_id: &str) -> Result<()> {
        let conn = self.conn.lock().unwrap();
        conn.execute(
            "DELETE FROM playlist_tracks WHERE playlist_id = ?1 AND track_id = ?2",
            params![playlist_id, track_id],
        )?;
        Ok(())
    }

    pub fn get_playlist_tracks(&self, playlist_id: i64) -> Result<Vec<Track>> {
        let conn = self.conn.lock().unwrap();
        let mut stmt = conn.prepare(
            "SELECT t.id, t.title, t.artist, t.album, t.duration_sec, t.cover_url, t.local_cover_path,
                    t.genres_json, t.audio_path, t.is_liked, t.play_count, t.last_played_at
             FROM playlist_tracks pt
             JOIN tracks t ON t.id = pt.track_id
             WHERE pt.playlist_id = ?1
             ORDER BY pt.added_at DESC",
        )?;
        let tracks = stmt
            .query_map(params![playlist_id], Self::row_to_track)?
            .filter_map(|r| r.ok())
            .collect();
        Ok(tracks)
    }

    fn row_to_track(row: &rusqlite::Row<'_>) -> rusqlite::Result<Track> {
        let genres_str: String = row.get(7)?;
        let genres: Vec<String> = serde_json::from_str(&genres_str).unwrap_or_default();
        let is_liked_int: i64 = row.get(9)?;
        Ok(Track {
            id: row.get(0)?,
            title: row.get(1)?,
            artist: row.get(2)?,
            album: row.get(3)?,
            duration_sec: row.get(4)?,
            cover_url: row.get(5)?,
            local_cover_path: row.get(6)?,
            genres,
            audio_path: row.get(8)?,
            is_liked: is_liked_int != 0,
            play_count: row.get(10)?,
            last_played_at: row.get(11)?,
        })
    }
}
