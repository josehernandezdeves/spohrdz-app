use anyhow::{anyhow, Result};
use base64::Engine as _;
use byteorder::{LittleEndian, WriteBytesExt};
use crc32fast::Hasher;
use rand::seq::SliceRandom;
use realfft::RealFftPlanner;
use rustfft::num_complex::Complex;
use rustfft::num_traits::Zero;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::io::{Cursor, Seek, SeekFrom, Write};
use std::time::SystemTime;
use uuid::Uuid;

use crate::db::Database;
use crate::innertube;
use crate::models::Track;
use crate::shazam_hanning::HANNING_WINDOW_2048_MULTIPLIERS;

const DATA_URI_PREFIX: &str = "data:audio/vnd.shazam.sig;base64,";

const DALVIK_USER_AGENTS: [&str; 12] = [
    "Dalvik/2.1.0 (Linux; U; Android 11; Pixel 5 Build/RD1A.201105.003)",
    "Dalvik/2.1.0 (Linux; U; Android 13; SM-S918B Build/TP1A.220624.014)",
    "Dalvik/2.1.0 (Linux; U; Android 12; M2101K6G Build/SKQ1.210908.001)",
    "Dalvik/2.1.0 (Linux; U; Android 10; SM-A515F Build/QP1A.190711.020)",
    "Dalvik/2.1.0 (Linux; U; Android 11; Redmi Note 8 Pro Build/RP1A.200720.011)",
    "Dalvik/2.1.0 (Linux; U; Android 14; Pixel 8 Build/UD1A.231105.004)",
    "Dalvik/2.1.0 (Linux; U; Android 12; SM-G991B Build/SP1A.210812.016)",
    "Dalvik/2.1.0 (Linux; U; Android 13; 22101316G Build/TP1A.220624.014)",
    "Dalvik/2.1.0 (Linux; U; Android 11; Moto G30 Build/RRCS31.Q1-3-34-1)",
    "Dalvik/2.1.0 (Linux; U; Android 10; HUAWEI VOG-L29 Build/HUAWEIVOG-L29)",
    "Dalvik/2.1.0 (Linux; U; Android 12; CPH2211 Build/SP1A.210812.016)",
    "Dalvik/2.1.0 (Linux; U; Android 13; Infinix X6711 Build/TP1A.220624.014)",
];

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ShazamMatch {
    pub found: bool,
    pub title: String,
    pub artist: String,
    pub album: String,
    pub cover_url: String,
    pub genres: Vec<String>,
    pub track: Option<Track>,
}

struct FrequencyPeak {
    fft_pass_number: u32,
    peak_magnitude: u16,
    corrected_peak_frequency_bin: u16,
}

#[derive(Clone, Copy)]
enum FrequencyBand {
    _250_520 = 0,
    _520_1450 = 1,
    _1450_3500 = 2,
    _3500_5500 = 3,
}

struct DecodedSignature {
    sample_rate_hz: u32,
    number_samples: u32,
    frequency_band_to_sound_peaks: [Vec<FrequencyPeak>; 4],
}

impl DecodedSignature {
    fn encode_to_binary(&self) -> Result<Vec<u8>> {
        let mut cursor = Cursor::new(Vec::<u8>::new());

        cursor.write_u32::<LittleEndian>(0xcafe2580)?; // magic1
        cursor.write_u32::<LittleEndian>(0)?; // crc32 placeholder
        cursor.write_u32::<LittleEndian>(0)?; // size_minus_header placeholder
        cursor.write_u32::<LittleEndian>(0x94119c00)?; // magic2
        cursor.write_u32::<LittleEndian>(0)?; // void1
        cursor.write_u32::<LittleEndian>(0)?;
        cursor.write_u32::<LittleEndian>(0)?;
        let sr_id: u32 = match self.sample_rate_hz {
            8000 => 1,
            11025 => 2,
            16000 => 3,
            32000 => 4,
            44100 => 5,
            48000 => 6,
            _ => anyhow::bail!("Unsupported sample rate: {}", self.sample_rate_hz),
        };
        cursor.write_u32::<LittleEndian>(sr_id << 27)?;
        cursor.write_u32::<LittleEndian>(0)?; // void2
        cursor.write_u32::<LittleEndian>(0)?;
        cursor.write_u32::<LittleEndian>(
            self.number_samples + (self.sample_rate_hz as f32 * 0.24) as u32,
        )?;
        cursor.write_u32::<LittleEndian>((15 << 19) + 0x40000)?;

        cursor.write_u32::<LittleEndian>(0x40000000)?;
        cursor.write_u32::<LittleEndian>(0)?; // size_minus_header placeholder

        for (frequency_band, frequency_peaks) in
            self.frequency_band_to_sound_peaks.iter().enumerate()
        {
            if frequency_peaks.is_empty() {
                continue;
            }
            let mut peaks_cursor = Cursor::new(Vec::<u8>::new());
            let mut fft_pass_number = 0u32;

            for frequency_peak in frequency_peaks {
                if frequency_peak.fft_pass_number < fft_pass_number {
                    continue;
                }
                if frequency_peak.fft_pass_number - fft_pass_number >= 255 {
                    peaks_cursor.write_u8(0xff)?;
                    peaks_cursor.write_u32::<LittleEndian>(frequency_peak.fft_pass_number)?;
                    fft_pass_number = frequency_peak.fft_pass_number;
                }
                peaks_cursor.write_u8((frequency_peak.fft_pass_number - fft_pass_number) as u8)?;
                peaks_cursor.write_u16::<LittleEndian>(frequency_peak.peak_magnitude)?;
                peaks_cursor
                    .write_u16::<LittleEndian>(frequency_peak.corrected_peak_frequency_bin)?;
                fft_pass_number = frequency_peak.fft_pass_number;
            }

            let peaks_buffer = peaks_cursor.into_inner();
            cursor.write_u32::<LittleEndian>(0x60030040 + frequency_band as u32)?;
            cursor.write_u32::<LittleEndian>(peaks_buffer.len() as u32)?;
            cursor.write_all(&peaks_buffer)?;
            let pad = (4 - (peaks_buffer.len() as u32 % 4)) % 4;
            for _ in 0..pad {
                cursor.write_u8(0)?;
            }
        }

        let buffer_size = cursor.position() as u32;
        cursor.seek(SeekFrom::Start(8))?;
        cursor.write_u32::<LittleEndian>(buffer_size - 48)?;
        cursor.seek(SeekFrom::Start(48 + 4))?;
        cursor.write_u32::<LittleEndian>(buffer_size - 48)?;

        cursor.seek(SeekFrom::Start(4))?;
        let mut hasher = Hasher::new();
        hasher.update(&cursor.get_ref()[8..]);
        cursor.write_u32::<LittleEndian>(hasher.finalize())?;

        Ok(cursor.into_inner())
    }

    fn encode_to_uri(&self) -> Result<String> {
        let bin = self.encode_to_binary()?;
        Ok(format!(
            "{}{}",
            DATA_URI_PREFIX,
            base64::engine::general_purpose::STANDARD.encode(bin)
        ))
    }
}

const FFT_BINS: usize = 1025;
const FFT_RING: usize = 256;

struct SignatureGenerator {
    ring_buffer_of_samples: Vec<i16>,
    ring_buffer_of_samples_index: usize,
    reordered_ring_buffer_of_samples: Vec<f32>,
    complex_fft_output: Vec<Complex<f32>>,
    /// Flat heap buffer: FFT_RING * FFT_BINS floats (~1 MB, allocated directly on heap)
    fft_outputs: Vec<f32>,
    fft_outputs_index: u8,
    fft_plan: std::sync::Arc<dyn realfft::RealToComplex<f32>>,
    fft_scratch: Vec<Complex<f32>>,
    /// Flat heap buffer: FFT_RING * FFT_BINS floats (~1 MB, allocated directly on heap)
    spread_fft_outputs: Vec<f32>,
    spread_fft_outputs_index: u8,
    spread_scratch: Vec<f32>,
    num_spread_ffts_done: u32,
    signature: DecodedSignature,
}

impl SignatureGenerator {
    fn make_signature_from_s16_16khz(s16_mono_16khz: &[i16]) -> DecodedSignature {
        let mut planner = RealFftPlanner::<f32>::new();
        let fft_plan = planner.plan_fft_forward(2048);
        let fft_scratch = fft_plan.make_scratch_vec();

        let mut this = SignatureGenerator {
            ring_buffer_of_samples: vec![0i16; 2048],
            ring_buffer_of_samples_index: 0,
            reordered_ring_buffer_of_samples: vec![0.0f32; 2048],
            complex_fft_output: vec![Complex::zero(); FFT_BINS],
            fft_outputs: vec![0.0f32; FFT_RING * FFT_BINS],
            fft_outputs_index: 0u8,
            fft_plan,
            fft_scratch,
            spread_fft_outputs: vec![0.0f32; FFT_RING * FFT_BINS],
            spread_fft_outputs_index: 0u8,
            spread_scratch: vec![0.0f32; FFT_BINS],
            num_spread_ffts_done: 0,
            signature: DecodedSignature {
                sample_rate_hz: 16000,
                number_samples: s16_mono_16khz.len() as u32,
                frequency_band_to_sound_peaks: Default::default(),
            },
        };

        for chunk in s16_mono_16khz.chunks_exact(128) {
            if let Ok(arr) = <&[i16; 128]>::try_from(chunk) {
                this.do_fft(arr);
                this.do_peak_spreading();
                this.num_spread_ffts_done += 1;
                if this.num_spread_ffts_done >= 46 {
                    this.do_peak_recognition();
                }
            }
        }

        this.signature
    }

    fn do_fft(&mut self, s16_mono_16khz_buffer: &[i16; 128]) {
        self.ring_buffer_of_samples
            [self.ring_buffer_of_samples_index..self.ring_buffer_of_samples_index + 128]
            .copy_from_slice(s16_mono_16khz_buffer);

        self.ring_buffer_of_samples_index += 128;
        self.ring_buffer_of_samples_index &= 2047;

        for (index, multiplier) in HANNING_WINDOW_2048_MULTIPLIERS.iter().enumerate() {
            self.reordered_ring_buffer_of_samples[index] = self.ring_buffer_of_samples
                [(index + self.ring_buffer_of_samples_index) & 2047]
                as f32
                * multiplier;
        }

        let _ = self.fft_plan.process_with_scratch(
            &mut self.reordered_ring_buffer_of_samples,
            &mut self.complex_fft_output,
            &mut self.fft_scratch,
        );

        let base = (self.fft_outputs_index as usize) * FFT_BINS;
        let real_fft_results = &mut self.fft_outputs[base..base + FFT_BINS];
        for (result, complex) in real_fft_results
            .iter_mut()
            .zip(self.complex_fft_output.iter())
        {
            *result =
                ((complex.re.powi(2) + complex.im.powi(2)) / ((1 << 17) as f32)).max(0.0000000001);
        }

        self.fft_outputs_index = self.fft_outputs_index.wrapping_add(1);
    }

    fn do_peak_spreading(&mut self) {
        let src_base = (self.fft_outputs_index.wrapping_sub(1) as usize) * FFT_BINS;
        let dst_base = (self.spread_fft_outputs_index as usize) * FFT_BINS;

        self.spread_scratch
            .copy_from_slice(&self.fft_outputs[src_base..src_base + FFT_BINS]);

        for position in 0..=1022 {
            self.spread_scratch[position] = self.spread_scratch[position]
                .max(self.spread_scratch[position + 1])
                .max(self.spread_scratch[position + 2]);
        }

        self.spread_fft_outputs[dst_base..dst_base + FFT_BINS]
            .copy_from_slice(&self.spread_scratch);

        for former_fft_number in [1u8, 3, 6] {
            let f_base =
                (self.spread_fft_outputs_index.wrapping_sub(former_fft_number) as usize) * FFT_BINS;
            let former = &mut self.spread_fft_outputs[f_base..f_base + FFT_BINS];
            for position in 0..FFT_BINS {
                former[position] = former[position].max(self.spread_scratch[position]);
            }
        }

        self.spread_fft_outputs_index = self.spread_fft_outputs_index.wrapping_add(1);
    }

    fn do_peak_recognition(&mut self) {
        let m46_base = (self.fft_outputs_index.wrapping_sub(46) as usize) * FFT_BINS;
        let m49_base = (self.spread_fft_outputs_index.wrapping_sub(49) as usize) * FFT_BINS;
        let fft_minus_46 = &self.fft_outputs[m46_base..m46_base + FFT_BINS];
        let fft_minus_49 = &self.spread_fft_outputs[m49_base..m49_base + FFT_BINS];

        for bin_position in 10..=1014 {
            if fft_minus_46[bin_position] >= 1.0 / 64.0
                && fft_minus_46[bin_position] >= fft_minus_49[bin_position - 1]
            {
                let mut max_neighbor_in_fft_minus_49: f32 = 0.0;
                for neighbor_offset in &[-10, -7, -4, -3, 1, 2, 5, 8] {
                    max_neighbor_in_fft_minus_49 = max_neighbor_in_fft_minus_49
                        .max(fft_minus_49[(bin_position as i32 + *neighbor_offset) as usize]);
                }

                if fft_minus_46[bin_position] > max_neighbor_in_fft_minus_49 {
                    let mut max_neighbor_in_other_adjacent_ffts = max_neighbor_in_fft_minus_49;
                    for other_offset in [
                        -53, -45, 165, 172, 179, 186, 193, 200, 214, 221, 228, 235, 242, 249,
                    ] {
                        let o_idx =
                            ((self.spread_fft_outputs_index as i32 + other_offset) & 255) as usize;
                        let o_val = self.spread_fft_outputs[o_idx * FFT_BINS + (bin_position - 1)];
                        max_neighbor_in_other_adjacent_ffts =
                            max_neighbor_in_other_adjacent_ffts.max(o_val);
                    }

                    if fft_minus_46[bin_position] > max_neighbor_in_other_adjacent_ffts {
                        let fft_pass_number = self.num_spread_ffts_done - 46;

                        let peak_magnitude: f32 =
                            fft_minus_46[bin_position].ln().max(1.0 / 64.0) * 1477.3 + 6144.0;
                        let peak_magnitude_before: f32 =
                            fft_minus_46[bin_position - 1].ln().max(1.0 / 64.0) * 1477.3 + 6144.0;
                        let peak_magnitude_after: f32 =
                            fft_minus_46[bin_position + 1].ln().max(1.0 / 64.0) * 1477.3 + 6144.0;

                        let peak_variation_1: f32 =
                            peak_magnitude * 2.0 - peak_magnitude_before - peak_magnitude_after;
                        if peak_variation_1 <= 0.0 {
                            continue;
                        }
                        let peak_variation_2: f32 = (peak_magnitude_after - peak_magnitude_before)
                            * 32.0
                            / peak_variation_1;

                        let corrected_peak_frequency_bin: u16 =
                            ((bin_position as i32 * 64) + (peak_variation_2 as i32)) as u16;

                        let frequency_hz: f32 =
                            corrected_peak_frequency_bin as f32 * (16000.0 / 2.0 / 1024.0 / 64.0);

                        let frequency_band = match frequency_hz as i32 {
                            250..=519 => FrequencyBand::_250_520,
                            520..=1449 => FrequencyBand::_520_1450,
                            1450..=3499 => FrequencyBand::_1450_3500,
                            3500..=5500 => FrequencyBand::_3500_5500,
                            _ => continue,
                        };

                        self.signature.frequency_band_to_sound_peaks[frequency_band as usize].push(
                            FrequencyPeak {
                                fft_pass_number,
                                peak_magnitude: peak_magnitude as u16,
                                corrected_peak_frequency_bin,
                            },
                        );
                    }
                }
            }
        }
    }
}

/// Recognizes a song from raw PCM 16-bit signed little-endian mono 16 kHz bytes,
/// using SongRec's Shazam constellation fingerprinting and resolving the playable
/// Track via YouTube Music search.
pub async fn recognize_pcm_16khz(
    client: &reqwest::Client,
    db: &Database,
    pcm_bytes: &[u8],
) -> Result<ShazamMatch> {
    if pcm_bytes.len() < 16000 * 2 {
        anyhow::bail!("Audio demasiado corto para identificar (mínimo 1 segundo)");
    }

    let mut samples: Vec<i16> = Vec::with_capacity(pcm_bytes.len() / 2);
    for pair in pcm_bytes.chunks_exact(2) {
        samples.push(i16::from_le_bytes([pair[0], pair[1]]));
    }

    // Use up to the latest 12 seconds of recorded audio for optimal Shazam recognition
    let max_samples = 12 * 16000;
    let slice = if samples.len() > max_samples {
        &samples[samples.len() - max_samples..]
    } else {
        &samples[..]
    };

    let signature = SignatureGenerator::make_signature_from_s16_16khz(slice);
    let uri = signature.encode_to_uri()?;

    let timestamp_ms = SystemTime::now()
        .duration_since(SystemTime::UNIX_EPOCH)
        .map_err(|e| anyhow!(e))?
        .as_millis() as u64;

    let samplems =
        (signature.number_samples as f32 / signature.sample_rate_hz as f32 * 1000.0) as u32;

    let body = json!({
        "geolocation": {
            "altitude": 300,
            "latitude": 45,
            "longitude": 2
        },
        "signature": {
            "samplems": samplems,
            "timestamp": timestamp_ms,
            "uri": uri
        },
        "timestamp": timestamp_ms,
        "timezone": "America/Caracas"
    });

    let uuid_1 = Uuid::new_v4().hyphenated().to_string().to_uppercase();
    let uuid_2 = Uuid::new_v4().hyphenated().to_string();
    let url = format!(
        "https://amp.shazam.com/discovery/v5/en/US/android/-/tag/{}/{}?sync=true&webv3=true&sampling=true&connected=&shazamapiversion=v3&sharehub=true&video=v3",
        uuid_1, uuid_2
    );

    let ua = DALVIK_USER_AGENTS
        .choose(&mut rand::thread_rng())
        .copied()
        .unwrap_or(DALVIK_USER_AGENTS[0]);

    let resp = client
        .post(&url)
        .header("User-Agent", ua)
        .header("Content-Language", "en_US")
        .header("Content-Type", "application/json")
        .json(&body)
        .send()
        .await?;

    if resp.status().as_u16() == 429 {
        anyhow::bail!("Límite temporal de peticiones alcanzado, intenta en unos segundos");
    }
    if !resp.status().is_success() {
        anyhow::bail!("Error del servicio de reconocimiento: HTTP {}", resp.status());
    }

    let root: Value = resp.json().await?;
    let Some(track_obj) = root.get("track") else {
        return Ok(ShazamMatch {
            found: false,
            title: String::new(),
            artist: String::new(),
            album: String::new(),
            cover_url: String::new(),
            genres: Vec::new(),
            track: None,
        });
    };

    let title = track_obj
        .get("title")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .trim()
        .to_string();
    let artist = track_obj
        .get("subtitle")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .trim()
        .to_string();

    if title.is_empty() {
        return Ok(ShazamMatch {
            found: false,
            title: String::new(),
            artist: String::new(),
            album: String::new(),
            cover_url: String::new(),
            genres: Vec::new(),
            track: None,
        });
    }

    let mut cover_url = track_obj
        .pointer("/images/coverarthq")
        .and_then(|v| v.as_str())
        .or_else(|| track_obj.pointer("/images/coverart").and_then(|v| v.as_str()))
        .unwrap_or("")
        .to_string();

    let mut genres = Vec::new();
    if let Some(g) = track_obj
        .pointer("/genres/primary")
        .and_then(|v| v.as_str())
    {
        if !g.trim().is_empty() {
            genres.push(g.trim().to_string());
        }
    }

    let mut album = String::new();
    if let Some(sections) = track_obj.get("sections").and_then(|v| v.as_array()) {
        for sec in sections {
            if let Some(meta) = sec.get("metadata").and_then(|v| v.as_array()) {
                for item in meta {
                    let key = item.get("title").and_then(|v| v.as_str()).unwrap_or("");
                    if key.eq_ignore_ascii_case("Album") || key.eq_ignore_ascii_case("Álbum") {
                        album = item
                            .get("text")
                            .and_then(|v| v.as_str())
                            .unwrap_or("")
                            .trim()
                            .to_string();
                    }
                }
            }
        }
    }

    // Match the recognized song on YouTube Music so Spohrdz can play/download it immediately
    let query = if artist.is_empty() {
        title.clone()
    } else {
        format!("{} {}", title, artist)
    };
    let mut matched_track = innertube::search_songs(client, &query, 3)
        .await
        .ok()
        .and_then(|list| list.into_iter().next())
        .map(|mut t| {
            if t.cover_url.is_empty() && !cover_url.is_empty() {
                t.cover_url = cover_url.clone();
            }
            if t.genres.is_empty() && !genres.is_empty() {
                t.genres = genres.clone();
            }
            if t.album.is_empty() && !album.is_empty() {
                t.album = album.clone();
            }
            t
        });

    if let Some(t) = matched_track.take() {
        if cover_url.is_empty() {
            cover_url = t.cover_url.clone();
        }
        let mut hydrated = db.hydrate_tracks(vec![t]);
        matched_track = hydrated.pop();
    }

    Ok(ShazamMatch {
        found: true,
        title,
        artist,
        album,
        cover_url,
        genres,
        track: matched_track,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn signature_runs_safely_on_256kb_stack() {
        let handle = std::thread::Builder::new()
            .name("low-stack-shazam-test".into())
            .stack_size(256 * 1024)
            .spawn(|| {
                // 5 seconds of 16 kHz multi-tone signal
                let mut pcm = Vec::with_capacity(16000 * 5);
                for i in 0..(16000 * 5) {
                    let t = i as f32 / 16000.0;
                    let s = (2.0 * std::f32::consts::PI * 440.0 * t).sin() * 0.5
                        + (2.0 * std::f32::consts::PI * 1200.0 * t).sin() * 0.3
                        + (2.0 * std::f32::consts::PI * 2800.0 * t).sin() * 0.2;
                    pcm.push((s * 16000.0) as i16);
                }
                let sig = SignatureGenerator::make_signature_from_s16_16khz(&pcm);
                let uri = sig.encode_to_uri().unwrap();
                assert!(uri.starts_with(DATA_URI_PREFIX));
                assert!(uri.len() > 80);
            })
            .unwrap();
        handle.join().unwrap();
    }
}
