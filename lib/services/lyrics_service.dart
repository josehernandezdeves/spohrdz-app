import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/models.dart';

class LyricLine {
  final Duration time;
  final String text;

  const LyricLine({
    required this.time,
    required this.text,
  });

  @override
  String toString() => '[${time.inSeconds}s]: $text';
}

class LyricsData {
  final bool hasLyrics;
  final bool isSynced;
  final bool isInstrumental;
  final List<LyricLine> lines;
  final String plainLyrics;

  const LyricsData({
    this.hasLyrics = false,
    this.isSynced = false,
    this.isInstrumental = false,
    this.lines = const [],
    this.plainLyrics = '',
  });

  static const empty = LyricsData();
  static const instrumental = LyricsData(
    hasLyrics: true,
    isInstrumental: true,
    plainLyrics: '♫ Canción Instrumental ♫',
  );
}

class LyricsService {
  LyricsService._();
  static final LyricsService instance = LyricsService._();

  final Map<String, LyricsData> _cache = {};
  final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 6);

  static String cleanTitle(String raw) {
    var t = raw;
    // Strip common YouTube / music video garbage
    t = t.replaceAll(RegExp(r'\s*[\(\[](official\s*(music\s*)?(video|audio|visualizer|lyric\s*video)|video\s*oficial|audio\s*oficial|visualizer|remastered|remaster|hd|4k)[\)\]]', caseSensitive: false), '');
    t = t.replaceAll(RegExp(r'\s*[\(\[]ft\.?.*[\)\]]', caseSensitive: false), '');
    t = t.replaceAll(RegExp(r'\s*[\(\[]feat\.?.*[\)\]]', caseSensitive: false), '');
    t = t.replaceAll(RegExp(r'\s*[\(\[](audio|en\s*vivo|live)[\)\]]', caseSensitive: false), '');
    // Clean up trailing hyphens or spaces
    t = t.replaceAll(RegExp(r'\s+-\s+.*$'), '');
    return t.trim();
  }

  static String cleanArtist(String raw) {
    var a = raw;
    a = a.replaceAll(RegExp(r'\s*-\s*Topic$', caseSensitive: false), '');
    a = a.replaceAll(RegExp(r'\s*VEVO$', caseSensitive: false), '');
    return a.trim();
  }

  static List<LyricLine> parseLrc(String lrc) {
    final lines = <LyricLine>[];
    final timeRegex = RegExp(r'\[(\d{1,2}):(\d{2})(?:\.(\d{1,3}))?\]');

    for (final raw in lrc.split('\n')) {
      final line = raw.trim();
      if (line.isEmpty) continue;

      final matches = timeRegex.allMatches(line).toList();
      if (matches.isEmpty) continue;

      final lastMatch = matches.last;
      final text = line.substring(lastMatch.end).trim();

      for (final match in matches) {
        final min = int.tryParse(match.group(1) ?? '0') ?? 0;
        final sec = int.tryParse(match.group(2) ?? '0') ?? 0;
        final msRaw = match.group(3) ?? '0';
        int ms = int.tryParse(msRaw) ?? 0;
        if (msRaw.length == 2) {
          ms *= 10;
        } else if (msRaw.length == 1) {
          ms *= 100;
        }
        lines.add(
          LyricLine(
            time: Duration(minutes: min, seconds: sec, milliseconds: ms),
            text: text,
          ),
        );
      }
    }

    lines.sort((a, b) => a.time.compareTo(b.time));
    return lines;
  }

  Future<LyricsData> fetchLyrics(Track track) async {
    final cacheKey = track.id;
    if (_cache.containsKey(cacheKey)) {
      return _cache[cacheKey]!;
    }

    final title = cleanTitle(track.title);
    final artist = cleanArtist(track.artist);
    final dur = track.durationSec;

    // 1. Try exact match from LRCLIB
    try {
      final exactUri = Uri.https('lrclib.net', '/api/get', {
        'track_name': title,
        'artist_name': artist,
        if (dur > 0) 'duration': dur.toString(),
      });

      final exact = await _fetchJson(exactUri);
      if (exact != null) {
        final parsed = _parseLrclibResponse(exact);
        if (parsed.hasLyrics) {
          _cache[cacheKey] = parsed;
          return parsed;
        }
      }
    } catch (_) {}

    // 2. Try search match if exact match wasn't found
    try {
      final searchUri = Uri.https('lrclib.net', '/api/search', {
        'track_name': title,
        'artist_name': artist,
      });

      final results = await _fetchJsonList(searchUri);
      if (results != null && results.isNotEmpty) {
        // Pick best candidate: preference for synced lyrics and matching duration
        Map<String, dynamic>? best;
        for (final item in results) {
          if (item is Map<String, dynamic>) {
            final hasSynced = (item['syncedLyrics'] as String?)?.isNotEmpty ?? false;
            final itemDur = (item['duration'] as num?)?.toInt() ?? 0;
            if (hasSynced) {
              if (dur > 0 && (itemDur - dur).abs() <= 5) {
                best = item;
                break;
              }
              best ??= item;
            } else {
              best ??= item;
            }
          }
        }

        if (best != null) {
          final parsed = _parseLrclibResponse(best);
          if (parsed.hasLyrics) {
            _cache[cacheKey] = parsed;
            return parsed;
          }
        }
      }
    } catch (_) {}

    // Cache negative lookup so we don't repeat failed requests on every tick
    const fallback = LyricsData.empty;
    _cache[cacheKey] = fallback;
    return fallback;
  }

  LyricsData _parseLrclibResponse(Map<String, dynamic> j) {
    final isInstrumental = j['instrumental'] as bool? ?? false;
    if (isInstrumental) {
      return LyricsData.instrumental;
    }

    final synced = j['syncedLyrics'] as String?;
    if (synced != null && synced.trim().isNotEmpty) {
      final parsedLines = parseLrc(synced);
      if (parsedLines.isNotEmpty) {
        return LyricsData(
          hasLyrics: true,
          isSynced: true,
          lines: parsedLines,
          plainLyrics: (j['plainLyrics'] as String?) ?? '',
        );
      }
    }

    final plain = j['plainLyrics'] as String?;
    if (plain != null && plain.trim().isNotEmpty) {
      return LyricsData(
        hasLyrics: true,
        isSynced: false,
        plainLyrics: plain.trim(),
      );
    }

    return LyricsData.empty;
  }

  Future<Map<String, dynamic>?> _fetchJson(Uri uri) async {
    try {
      final req = await _client.getUrl(uri).timeout(const Duration(seconds: 5));
      req.headers.set(HttpHeaders.userAgentHeader, 'Spohrdz/1.3.0 (Android; open-source audio)');
      final resp = await req.close().timeout(const Duration(seconds: 5));
      if (resp.statusCode != 200) return null;
      final body = await resp.transform(utf8.decoder).join();
      return jsonDecode(body) as Map<String, dynamic>?;
    } catch (_) {
      return null;
    }
  }

  Future<List<dynamic>?> _fetchJsonList(Uri uri) async {
    try {
      final req = await _client.getUrl(uri).timeout(const Duration(seconds: 5));
      req.headers.set(HttpHeaders.userAgentHeader, 'Spohrdz/1.3.0 (Android; open-source audio)');
      final resp = await req.close().timeout(const Duration(seconds: 5));
      if (resp.statusCode != 200) return null;
      final body = await resp.transform(utf8.decoder).join();
      return jsonDecode(body) as List<dynamic>?;
    } catch (_) {
      return null;
    }
  }
}
