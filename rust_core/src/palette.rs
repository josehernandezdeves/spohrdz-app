use anyhow::Result;
use image::imageops::FilterType;
use std::collections::HashMap;
use std::path::Path;

use crate::models::CoverPalette;

fn rgb_to_hex(r: u8, g: u8, b: u8) -> String {
    format!("#{:02X}{:02X}{:02X}", r, g, b)
}

fn saturation(r: u8, g: u8, b: u8) -> f32 {
    let rf = r as f32 / 255.0;
    let gf = g as f32 / 255.0;
    let bf = b as f32 / 255.0;
    let max = rf.max(gf).max(bf);
    let min = rf.min(gf).min(bf);
    if max == 0.0 {
        0.0
    } else {
        (max - min) / max
    }
}

fn luminance(r: u8, g: u8, b: u8) -> f32 {
    (0.2126 * r as f32 + 0.7152 * g as f32 + 0.0722 * b as f32) / 255.0
}

fn darken(r: u8, g: u8, b: u8, factor: f32) -> (u8, u8, u8) {
    (
        (r as f32 * factor).clamp(8.0, 255.0) as u8,
        (g as f32 * factor).clamp(8.0, 255.0) as u8,
        (b as f32 * factor).clamp(12.0, 255.0) as u8,
    )
}

fn boost_accent(r: u8, g: u8, b: u8) -> (u8, u8, u8) {
    let lum = luminance(r, g, b);
    if lum < 0.35 {
        let scale = 0.52 / lum.max(0.12);
        (
            (r as f32 * scale).clamp(40.0, 245.0) as u8,
            (g as f32 * scale).clamp(40.0, 245.0) as u8,
            (b as f32 * scale).clamp(40.0, 245.0) as u8,
        )
    } else {
        (r, g, b)
    }
}

pub fn extract_palette_from_bytes(bytes: &[u8]) -> Result<CoverPalette> {
    let img = image::load_from_memory(bytes)?;
    let small = img.resize_exact(32, 32, FilterType::Triangle).to_rgb8();

    let mut buckets: HashMap<(u8, u8, u8), (u32, u32, u32, u32)> = HashMap::new();
    for pixel in small.pixels() {
        let [r, g, b] = pixel.0;
        let key = (r >> 4, g >> 4, b >> 4);
        let entry = buckets.entry(key).or_insert((0, 0, 0, 0));
        entry.0 += r as u32;
        entry.1 += g as u32;
        entry.2 += b as u32;
        entry.3 += 1;
    }

    let mut dominant = (24u8, 30u8, 44u8);
    let mut best_dom_score = -1.0f32;

    let mut accent = (29u8, 185u8, 84u8);
    let mut best_acc_score = -1.0f32;

    for (_, (sr, sg, sb, count)) in buckets {
        if count == 0 {
            continue;
        }
        let r = (sr / count) as u8;
        let g = (sg / count) as u8;
        let b = (sb / count) as u8;
        let sat = saturation(r, g, b);
        let lum = luminance(r, g, b);

        // Dominant prefers frequent mid-to-rich colors
        let dom_score = (count as f32) * (0.4 + sat * 0.9) * (1.0 - (lum - 0.4).abs());
        if dom_score > best_dom_score {
            best_dom_score = dom_score;
            dominant = (r, g, b);
        }

        // Accent prefers vibrant, readable colors
        if lum > 0.16 && lum < 0.88 {
            let acc_score = sat * sat * 2.5 + (count as f32).sqrt() * 0.08;
            if acc_score > best_acc_score {
                best_acc_score = acc_score;
                accent = (r, g, b);
            }
        }
    }

    let (ar, ag, ab) = boost_accent(accent.0, accent.1, accent.2);
    let (br, bg, bb) = darken(dominant.0, dominant.1, dominant.2, 0.22);
    let (sr, sg, sb) = darken(dominant.0, dominant.1, dominant.2, 0.36);

    Ok(CoverPalette {
        dominant_hex: rgb_to_hex(dominant.0, dominant.1, dominant.2),
        accent_hex: rgb_to_hex(ar, ag, ab),
        background_hex: rgb_to_hex(br, bg, bb),
        surface_hex: rgb_to_hex(sr, sg, sb),
    })
}

pub async fn extract_palette(
    client: &reqwest::Client,
    cover_url: &str,
    local_cover_path: Option<&str>,
) -> Result<CoverPalette> {
    if let Some(local) = local_cover_path {
        if Path::new(local).exists() {
            if let Ok(bytes) = tokio::fs::read(local).await {
                if let Ok(pal) = extract_palette_from_bytes(&bytes) {
                    return Ok(pal);
                }
            }
        }
    }

    if !cover_url.is_empty() {
        let resp = client
            .get(cover_url)
            .header("User-Agent", "Mozilla/5.0 (Linux; Android 13; Mobile)")
            .timeout(std::time::Duration::from_secs(5))
            .send()
            .await;

        if let Ok(r) = resp {
            if r.status().is_success() {
                if let Ok(bytes) = r.bytes().await {
                    if let Ok(pal) = extract_palette_from_bytes(&bytes) {
                        return Ok(pal);
                    }
                }
            }
        }
    }

    Ok(CoverPalette {
        dominant_hex: "#182032".to_string(),
        accent_hex: "#1DB954".to_string(),
        background_hex: "#0A0E17".to_string(),
        surface_hex: "#141B29".to_string(),
    })
}
