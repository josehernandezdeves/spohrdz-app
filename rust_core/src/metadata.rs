use anyhow::Result;
use serde::Deserialize;

use crate::models::ArtistCard;

#[derive(Debug, Clone)]
pub struct TrackMeta {
    pub title: String,
    pub artist: String,
    pub album: String,
    pub duration_sec: i64,
    pub cover_url: String,
    pub genres: Vec<String>,
}

#[derive(Deserialize)]
struct DeezerSearchResp {
    data: Option<Vec<DeezerTrack>>,
}

#[derive(Deserialize)]
struct DeezerTrack {
    title: String,
    duration: i64,
    artist: DeezerArtist,
    album: DeezerAlbum,
}

#[derive(Deserialize)]
struct DeezerArtist {
    name: String,
}

#[derive(Deserialize)]
struct DeezerAlbum {
    id: i64,
    title: String,
    cover_xl: Option<String>,
    cover_big: Option<String>,
    cover_medium: Option<String>,
}

#[derive(Deserialize)]
struct DeezerAlbumDetail {
    genres: Option<DeezerGenreList>,
}

#[derive(Deserialize)]
struct DeezerGenreList {
    data: Vec<DeezerGenreItem>,
}

#[derive(Deserialize)]
struct DeezerGenreItem {
    name: String,
}

#[derive(Deserialize)]
struct ItunesSearchResp {
    results: Option<Vec<ItunesTrack>>,
}

#[derive(Deserialize)]
struct ItunesTrack {
    #[serde(rename = "trackName")]
    track_name: Option<String>,
    #[serde(rename = "artistName")]
    artist_name: Option<String>,
    #[serde(rename = "collectionName")]
    collection_name: Option<String>,
    #[serde(rename = "trackTimeMillis")]
    track_time_millis: Option<i64>,
    #[serde(rename = "artworkUrl100")]
    artwork_url_100: Option<String>,
    #[serde(rename = "primaryGenreName")]
    primary_genre_name: Option<String>,
}

/// Fetches clean track metadata (HD cover, official duration, album, and genres)
/// combining Deezer public API + iTunes Search API as fast fallback/enrichment.
pub async fn fetch_metadata(client: &reqwest::Client, query: &str) -> Result<Option<TrackMeta>> {
    let encoded = urlencoding::encode(query);

    // 1. Try Deezer first (cleanest titles, exact official durations, 1000x1000 covers)
    let deezer_url = format!("https://api.deezer.com/search?q={}&limit=3", encoded);
    if let Ok(resp) = client.get(&deezer_url).send().await {
        if let Ok(parsed) = resp.json::<DeezerSearchResp>().await {
            if let Some(list) = parsed.data {
                if let Some(first) = list.into_iter().next() {
                    let cover = first
                        .album
                        .cover_xl
                        .or(first.album.cover_big)
                        .or(first.album.cover_medium)
                        .unwrap_or_default();

                    let mut genres = fetch_deezer_album_genres(client, first.album.id).await;
                    if genres.is_empty() {
                        // Enrich genre from iTunes if Deezer album has no genre tags
                        if let Ok(Some(it)) = fetch_itunes_meta(client, &format!("{} {}", first.title, first.artist.name)).await {
                            genres = it.genres;
                        }
                    }

                    return Ok(Some(TrackMeta {
                        title: first.title,
                        artist: first.artist.name,
                        album: first.album.title,
                        duration_sec: first.duration,
                        cover_url: cover,
                        genres,
                    }));
                }
            }
        }
    }

    // 2. Fallback to iTunes Search API
    fetch_itunes_meta(client, query).await
}

async fn fetch_deezer_album_genres(client: &reqwest::Client, album_id: i64) -> Vec<String> {
    let url = format!("https://api.deezer.com/album/{}", album_id);
    if let Ok(resp) = client.get(&url).send().await {
        if let Ok(detail) = resp.json::<DeezerAlbumDetail>().await {
            if let Some(glist) = detail.genres {
                return glist
                    .data
                    .into_iter()
                    .map(|g| g.name.trim().to_string())
                    .filter(|g| !g.is_empty())
                    .collect();
            }
        }
    }
    Vec::new()
}

pub async fn fetch_itunes_meta(client: &reqwest::Client, query: &str) -> Result<Option<TrackMeta>> {
    let encoded = urlencoding::encode(query);
    let url = format!(
        "https://itunes.apple.com/search?term={}&entity=song&limit=3",
        encoded
    );
    if let Ok(resp) = client.get(&url).send().await {
        if let Ok(parsed) = resp.json::<ItunesSearchResp>().await {
            if let Some(results) = parsed.results {
                if let Some(first) = results.into_iter().next() {
                    let cover = first
                        .artwork_url_100
                        .map(|u| u.replace("100x100bb", "600x600bb"))
                        .unwrap_or_default();
                    let genres = first
                        .primary_genre_name
                        .filter(|g| !g.is_empty())
                        .map(|g| vec![g])
                        .unwrap_or_default();
                    return Ok(Some(TrackMeta {
                        title: first.track_name.unwrap_or_default(),
                        artist: first.artist_name.unwrap_or_default(),
                        album: first.collection_name.unwrap_or_default(),
                        duration_sec: first.track_time_millis.unwrap_or(0) / 1000,
                        cover_url: cover,
                        genres,
                    }));
                }
            }
        }
    }
    Ok(None)
}

/// Fetches a batch of clean candidate songs from Deezer for a genre or artist query
/// (used by the recommender to discover new tracks).
pub async fn search_deezer_candidates(
    client: &reqwest::Client,
    query: &str,
    limit: usize,
) -> Vec<TrackMeta> {
    let encoded = urlencoding::encode(query);
    let url = format!(
        "https://api.deezer.com/search?q={}&limit={}",
        encoded, limit
    );
    let mut out = Vec::new();
    if let Ok(resp) = client.get(&url).send().await {
        if let Ok(parsed) = resp.json::<DeezerSearchResp>().await {
            if let Some(list) = parsed.data {
                for item in list {
                    let cover = item
                        .album
                        .cover_xl
                        .or(item.album.cover_big)
                        .or(item.album.cover_medium)
                        .unwrap_or_default();
                    out.push(TrackMeta {
                        title: item.title,
                        artist: item.artist.name,
                        album: item.album.title,
                        duration_sec: item.duration,
                        cover_url: cover,
                        genres: Vec::new(),
                    });
                }
            }
        }
    }
    out
}

#[derive(Deserialize)]
struct DeezerArtistListResp {
    data: Option<Vec<DeezerArtistItem>>,
}

#[derive(Deserialize)]
struct DeezerArtistItem {
    id: i64,
    name: String,
    picture_medium: Option<String>,
    picture_big: Option<String>,
}

fn map_deezer_artists(resp: DeezerArtistListResp) -> Vec<ArtistCard> {
    resp.data
        .unwrap_or_default()
        .into_iter()
        .filter(|a| !a.name.trim().is_empty())
        .map(|a| ArtistCard {
            id: a.id,
            name: a.name,
            picture_url: a.picture_medium.or(a.picture_big).unwrap_or_default(),
        })
        .collect()
}

pub async fn get_seed_artists(client: &reqwest::Client, limit: usize) -> Result<Vec<ArtistCard>> {
    let url = format!("https://api.deezer.com/chart/0/artists?limit={}", limit);
    let resp = client.get(&url).send().await?.json::<DeezerArtistListResp>().await?;
    Ok(map_deezer_artists(resp))
}

pub async fn search_artists(
    client: &reqwest::Client,
    query: &str,
    limit: usize,
) -> Result<Vec<ArtistCard>> {
    let encoded = urlencoding::encode(query.trim());
    let url = format!(
        "https://api.deezer.com/search/artist?q={}&limit={}",
        encoded, limit
    );
    let resp = client.get(&url).send().await?.json::<DeezerArtistListResp>().await?;
    Ok(map_deezer_artists(resp))
}

pub async fn get_related_artists(
    client: &reqwest::Client,
    artist_id: i64,
    limit: usize,
) -> Result<Vec<ArtistCard>> {
    let url = format!(
        "https://api.deezer.com/artist/{}/related?limit={}",
        artist_id, limit
    );
    let resp = client.get(&url).send().await?.json::<DeezerArtistListResp>().await?;
    Ok(map_deezer_artists(resp))
}
