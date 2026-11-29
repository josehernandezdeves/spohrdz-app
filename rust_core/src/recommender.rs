use anyhow::Result;
use std::collections::{HashMap, HashSet};

use crate::db::Database;
use crate::innertube;
use crate::models::{GenreMix, HomeFeed, Track};

/// Hybrid Spotify/YouTube Music recommendation engine:
/// 1. When a current track is provided (Radio / Autoplay / Search tap):
///    Uses YouTube Music's neural RDAMVM Radio so every track stays strictly coherent
///    in vibe, mood, language, and era — then re-ranks those coherent candidates with
///    the user's personal SQLite artist/genre affinities and anti-repetition rules.
/// 2. For Home discovery (no active track):
///    Seeds from the user's recent tracks or favorite onboarding artists via RDAMVM Radio.
pub async fn get_recommendations(
    client: &reqwest::Client,
    db: &Database,
    current_track: Option<&Track>,
    limit: usize,
) -> Result<Vec<Track>> {
    let mut exclude_ids: HashSet<String> = HashSet::new();
    if let Ok(recent) = db.get_recent_tracks(8) {
        for r in recent {
            exclude_ids.insert(r.id);
        }
    }

    let artist_scores: HashMap<String, f64> = db
        .get_top_artists(30)
        .unwrap_or_default()
        .into_iter()
        .collect();

    // Case A: Contextual Radio from a specific track (keeps strict vibe/mood coherence!)
    if let Some(curr) = current_track {
        exclude_ids.insert(curr.id.clone());

        let mut candidates = innertube::fetch_radio_tracks(client, &curr.id, &curr.genres, 32)
            .await
            .unwrap_or_default();

        // Fallback to artist search only if RDAMVM returned nothing
        if candidates.is_empty() && !curr.artist.is_empty() {
            candidates = innertube::search_songs(client, &format!("{} songs", curr.artist), 15)
                .await
                .unwrap_or_default();
        }

        let hydrated = db.hydrate_tracks(candidates);
        return Ok(rerank_and_diversify(
            hydrated,
            &exclude_ids,
            &artist_scores,
            &curr.artist,
            limit,
        ));
    }

    // Case B: Home feed recommendations (blend from recent/liked tracks or onboarding artists)
    let mut pool: Vec<Track> = Vec::new();
    let recent = db.get_recent_tracks(3).unwrap_or_default();
    if let Some(seed) = recent.first() {
        if let Ok(radio) = innertube::fetch_radio_tracks(client, &seed.id, &seed.genres, 18).await {
            pool.extend(radio);
        }
    } else if let Ok(top_artists) = db.get_top_artists(3) {
        for (artist, _) in top_artists.into_iter().take(2) {
            if let Ok(found) = innertube::search_songs(client, &format!("{} songs", artist), 6).await {
                if let Some(first) = found.first() {
                    if let Ok(radio) = innertube::fetch_radio_tracks(client, &first.id, &first.genres, 10).await {
                        pool.extend(radio);
                    }
                }
                pool.extend(found);
            }
        }
    }

    // Cold-start fallback for brand new profile
    if pool.is_empty() {
        if let Ok(found) = innertube::search_songs(client, "indie pop hits", 12).await {
            pool.extend(found);
        }
    }

    let hydrated = db.hydrate_tracks(pool);
    Ok(rerank_and_diversify(
        hydrated,
        &exclude_ids,
        &artist_scores,
        "",
        limit,
    ))
}

fn rerank_and_diversify(
    candidates: Vec<Track>,
    exclude_ids: &HashSet<String>,
    artist_scores: &HashMap<String, f64>,
    seed_artist: &str,
    limit: usize,
) -> Vec<Track> {
    let total = candidates.len().max(1) as f64;
    let mut seen_ids: HashSet<String> = HashSet::new();
    let mut scored: Vec<(f64, Track)> = Vec::new();

    for (idx, track) in candidates.into_iter().enumerate() {
        if exclude_ids.contains(&track.id) || !seen_ids.insert(track.id.clone()) {
            continue;
        }

        // Preserve neural radio coherence rank (1.0 -> 0.25)
        let radio_coherence = 1.0 - (idx as f64 / total) * 0.75;

        // Personal taste boost from user's local SQLite profile
        let artist_boost = artist_scores
            .get(&track.artist.to_lowercase())
            .map(|s| (*s / 25.0).clamp(-0.4, 0.35))
            .unwrap_or(0.0);

        let discovery_bonus = if track.play_count == 0 { 0.12 } else { 0.0 };
        let like_bonus = if track.is_liked { 0.15 } else { 0.0 };

        let final_score = radio_coherence + artist_boost + discovery_bonus + like_bonus;
        scored.push((final_score, track));
    }

    scored.sort_by(|a, b| b.0.partial_cmp(&a.0).unwrap_or(std::cmp::Ordering::Equal));

    // Strict artist diversity: avoid playing the same artist back-to-back
    let mut result: Vec<Track> = Vec::new();
    let mut deferred: Vec<Track> = Vec::new();
    let mut last_artist = seed_artist.to_lowercase();

    for (_, t) in scored {
        if result.len() >= limit {
            break;
        }
        let a_low = t.artist.to_lowercase();
        if !a_low.is_empty() && a_low == last_artist {
            deferred.push(t);
        } else {
            last_artist = a_low;
            result.push(t);
        }
    }

    for t in deferred {
        if result.len() >= limit {
            break;
        }
        result.push(t);
    }

    result
}

/// Builds the Spotify-style Home Feed: Recently Played, Liked, Personal Genre Mixes, and Recommendations.
pub async fn build_home_feed(client: &reqwest::Client, db: &Database) -> Result<HomeFeed> {
    let recent = db.get_recent_tracks(12).unwrap_or_default();
    let liked = db.get_liked_tracks().unwrap_or_default();
    let top_genres_pairs = db.get_top_genres(4).unwrap_or_default();
    let top_genres: Vec<String> = top_genres_pairs
        .iter()
        .map(|(g, _)| capitalize_words(g))
        .collect();

    let all_known = db.get_all_known_tracks(100).unwrap_or_default();
    let mut mixes: Vec<GenreMix> = Vec::new();
    for (g_raw, _) in top_genres_pairs.iter().take(3) {
        let g_low = g_raw.to_lowercase();
        let matching: Vec<Track> = all_known
            .iter()
            .filter(|t| t.genres.iter().any(|tg| tg.to_lowercase() == g_low))
            .take(10)
            .cloned()
            .collect();
        if !matching.is_empty() {
            let pretty = capitalize_words(g_raw);
            mixes.push(GenreMix {
                title: format!("Mix de {}", pretty),
                subtitle: format!("Basado en tu historial de {}", pretty),
                genre: pretty,
                tracks: matching,
            });
        }
    }

    let recommended = get_recommendations(client, db, None, 12)
        .await
        .unwrap_or_default();

    Ok(HomeFeed {
        recent,
        liked,
        mixes,
        recommended,
        top_genres,
    })
}

fn capitalize_words(s: &str) -> String {
    s.split_whitespace()
        .map(|w| {
            let mut chars = w.chars();
            match chars.next() {
                None => String::new(),
                Some(f) => f.to_uppercase().collect::<String>() + chars.as_str(),
            }
        })
        .collect::<Vec<_>>()
        .join(" ")
}
