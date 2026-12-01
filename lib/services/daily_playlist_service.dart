import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/rust_bridge.dart';
import '../models/models.dart';

enum DailySlot { morning, afternoon, night }

class DailyPlaylist {
  final DailySlot slot;
  final String title;
  final String subtitle;
  final String modeLabel;
  final String dateKey;
  final List<Track> tracks;

  const DailyPlaylist({
    required this.slot,
    required this.title,
    required this.subtitle,
    required this.modeLabel,
    required this.dateKey,
    required this.tracks,
  });

  factory DailyPlaylist.fromJson(Map<String, dynamic> j) {
    final slotName = j['slot']?.toString() ?? 'morning';
    final slot = DailySlot.values.firstWhere(
      (s) => s.name == slotName,
      orElse: () => DailySlot.morning,
    );
    return DailyPlaylist(
      slot: slot,
      title: j['title']?.toString() ?? _defaultTitle(slot),
      subtitle: j['subtitle']?.toString() ?? '',
      modeLabel: j['modeLabel']?.toString() ?? 'Tus gustos del día',
      dateKey: j['dateKey']?.toString() ?? '',
      tracks: (j['tracks'] as List<dynamic>? ?? [])
          .whereType<Map<String, dynamic>>()
          .map(Track.fromJson)
          .toList(),
    );
  }

  Map<String, dynamic> toJson() => {
        'slot': slot.name,
        'title': title,
        'subtitle': subtitle,
        'modeLabel': modeLabel,
        'dateKey': dateKey,
        'tracks': tracks.map((t) => t.toJson()).toList(),
      };

  static String _defaultTitle(DailySlot slot) {
    switch (slot) {
      case DailySlot.morning:
        return 'Mix de la Mañana';
      case DailySlot.afternoon:
        return 'Mix de la Tarde';
      case DailySlot.night:
        return 'Mix de la Noche';
    }
  }
}

class DailyPlaylistService extends ChangeNotifier {
  DailyPlaylistService._();
  static final DailyPlaylistService instance = DailyPlaylistService._();

  static const String _prefsKey = 'spohrdz_daily_playlists_v1';
  final Map<DailySlot, DailyPlaylist> _playlists = {};
  final Set<DailySlot> _generating = {};

  static const List<String> availableGenres = [
    'Pop',
    'Rock',
    'Urbano',
    'Reggaetón',
    'Electrónica',
    'Acústico',
    'Romántica',
    'Salsa / Tropical',
    'Hip-Hop / Rap',
    'Alternativo',
    'Lo-Fi / Chill',
    'Indie',
  ];

  DailyPlaylist? getSlot(DailySlot slot) => _playlists[slot];
  bool isGenerating(DailySlot slot) => _generating.contains(slot);

  DailySlot get currentSlot {
    final h = DateTime.now().hour;
    if (h >= 5 && h < 12) return DailySlot.morning;
    if (h >= 12 && h < 19) return DailySlot.afternoon;
    return DailySlot.night;
  }

  String _todayKey() {
    final now = DateTime.now();
    return '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  }

  Future<void> ensureDailyPlaylistsLoaded({HomeFeed? existingFeed}) async {
    final today = _todayKey();
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefsKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final map = jsonDecode(raw) as Map<String, dynamic>;
        for (final slot in DailySlot.values) {
          final item = map[slot.name];
          if (item is Map<String, dynamic>) {
            final parsed = DailyPlaylist.fromJson(item);
            if (parsed.dateKey == today && parsed.tracks.isNotEmpty) {
              _playlists[slot] = parsed;
            }
          }
        }
      } catch (_) {}
    }

    final missing = DailySlot.values.where((s) => !_playlists.containsKey(s)).toList();
    if (missing.isEmpty) {
      notifyListeners();
      return;
    }

    HomeFeed feed = existingFeed ?? const HomeFeed();
    if (feed.recent.isEmpty && feed.liked.isEmpty && feed.recommended.isEmpty) {
      try {
        feed = await RustEngine.instance.getHomeFeed().timeout(const Duration(seconds: 6));
      } catch (_) {}
    }

    for (final slot in missing) {
      await regenerateRandom(slot, feed: feed);
    }
  }

  Future<void> _saveToPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    final map = <String, dynamic>{};
    _playlists.forEach((slot, pl) {
      map[slot.name] = pl.toJson();
    });
    await prefs.setString(_prefsKey, jsonEncode(map));
  }

  String _slotDescription(DailySlot slot) {
    switch (slot) {
      case DailySlot.morning:
        return 'Energía para empezar el día';
      case DailySlot.afternoon:
        return 'Ritmo para acompañar tu tarde';
      case DailySlot.night:
        return 'Atmósfera ideal para la noche';
    }
  }

  Future<DailyPlaylist> regenerateRandom(DailySlot slot, {HomeFeed? feed}) async {
    _generating.add(slot);
    notifyListeners();
    try {
      final f = feed ?? await RustEngine.instance.getHomeFeed();
      final rng = Random();
      final previousIds = _playlists[slot]?.tracks.map((t) => t.id).toSet() ?? <String>{};

      final pool = <Track>[
        ...f.recent,
        ...f.liked,
        ...f.recommended,
      ];
      for (final mix in f.mixes) {
        pool.addAll(mix.tracks);
      }

      // Add fresh recommendations seeded from a random liked or recent track
      final seeds = [...f.recent, ...f.liked]..shuffle(rng);
      if (seeds.isNotEmpty) {
        try {
          final extra = await RustEngine.instance.getRecommendations(seeds.first, limit: 12);
          pool.addAll(extra);
        } catch (_) {}
      }

      final uniqueById = <String, Track>{};
      for (final t in pool) {
        uniqueById[t.id] = t;
      }

      final all = uniqueById.values.toList()..shuffle(rng);
      // Prefer tracks not in previous version if enough exist
      final fresh = all.where((t) => !previousIds.contains(t.id)).toList();
      final reused = all.where((t) => previousIds.contains(t.id)).toList();
      final selected = [...fresh, ...reused].take(18).toList();

      final pl = DailyPlaylist(
        slot: slot,
        title: DailyPlaylist._defaultTitle(slot),
        subtitle: _slotDescription(slot),
        modeLabel: 'Aleatorio · Tus gustos',
        dateKey: _todayKey(),
        tracks: selected,
      );
      _playlists[slot] = pl;
      await _saveToPrefs();
      return pl;
    } finally {
      _generating.remove(slot);
      notifyListeners();
    }
  }

  Future<DailyPlaylist> regenerateByGenre(DailySlot slot, String genre) async {
    _generating.add(slot);
    notifyListeners();
    try {
      final rng = Random();
      final pool = <Track>[];

      // Check local matches first
      try {
        final f = await RustEngine.instance.getHomeFeed();
        final localMatches = [...f.liked, ...f.recent, ...f.recommended].where(
          (t) =>
              t.primaryGenre.toLowerCase().contains(genre.toLowerCase()) ||
              t.genres.any((g) => g.toLowerCase().contains(genre.toLowerCase())),
        );
        pool.addAll(localMatches);
      } catch (_) {}

      // Search fresh tracks in that genre
      try {
        final searched = await RustEngine.instance.search('$genre musica mix', limit: 16);
        pool.addAll(searched);
      } catch (_) {}

      if (pool.isNotEmpty) {
        try {
          final recs = await RustEngine.instance.getRecommendations(pool.first, limit: 10);
          pool.addAll(recs);
        } catch (_) {}
      }

      final unique = <String, Track>{};
      for (final t in pool) {
        unique[t.id] = t;
      }
      final list = unique.values.toList()..shuffle(rng);

      final pl = DailyPlaylist(
        slot: slot,
        title: DailyPlaylist._defaultTitle(slot),
        subtitle: 'Estilo: $genre',
        modeLabel: 'Género: $genre',
        dateKey: _todayKey(),
        tracks: list.take(18).toList(),
      );
      _playlists[slot] = pl;
      await _saveToPrefs();
      return pl;
    } finally {
      _generating.remove(slot);
      notifyListeners();
    }
  }

  Future<DailyPlaylist> regenerateBySongVibe(DailySlot slot, Track seedTrack) async {
    _generating.add(slot);
    notifyListeners();
    try {
      final rng = Random();
      final pool = <Track>[];

      // 1. Recommendations seeded by the chosen song
      try {
        final recs = await RustEngine.instance.getRecommendations(seedTrack, limit: 16);
        pool.addAll(recs);
      } catch (_) {}

      // 2. Same artist / style search
      try {
        final genreHint = seedTrack.primaryGenre.isNotEmpty && seedTrack.primaryGenre != 'Música'
            ? seedTrack.primaryGenre
            : '';
        final byArtist = await RustEngine.instance.search('${seedTrack.artist} $genreHint', limit: 12);
        pool.addAll(byArtist);
      } catch (_) {}

      final unique = <String, Track>{};
      for (final t in pool) {
        if (t.id != seedTrack.id) {
          unique[t.id] = t;
        }
      }
      final rest = unique.values.toList()..shuffle(rng);
      final finalTracks = [seedTrack, ...rest].take(18).toList();

      final pl = DailyPlaylist(
        slot: slot,
        title: DailyPlaylist._defaultTitle(slot),
        subtitle: 'Vibe: ${seedTrack.title} · ${seedTrack.artist}',
        modeLabel: 'Vibe de ${seedTrack.title}',
        dateKey: _todayKey(),
        tracks: finalTracks,
      );
      _playlists[slot] = pl;
      await _saveToPrefs();
      return pl;
    } finally {
      _generating.remove(slot);
      notifyListeners();
    }
  }
}
