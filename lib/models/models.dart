import 'dart:convert';

class Track {
  final String id;
  final String title;
  final String artist;
  final String album;
  final int durationSec;
  final String coverUrl;
  final String? localCoverPath;
  final List<String> genres;
  final String? audioPath;
  final bool isLiked;
  final int playCount;
  final int? lastPlayedAt;

  const Track({
    required this.id,
    required this.title,
    required this.artist,
    this.album = '',
    this.durationSec = 0,
    this.coverUrl = '',
    this.localCoverPath,
    this.genres = const [],
    this.audioPath,
    this.isLiked = false,
    this.playCount = 0,
    this.lastPlayedAt,
  });

  bool get isDownloaded => audioPath != null && audioPath!.isNotEmpty;

  String get primaryGenre => genres.isNotEmpty ? genres.first : 'Música';

  String get durationFormatted {
    if (durationSec <= 0) return '--:--';
    final m = durationSec ~/ 60;
    final s = durationSec % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  Track copyWith({
    bool? isLiked,
    String? audioPath,
    bool clearAudioPath = false,
    String? localCoverPath,
    List<String>? genres,
  }) {
    return Track(
      id: id,
      title: title,
      artist: artist,
      album: album,
      durationSec: durationSec,
      coverUrl: coverUrl,
      localCoverPath: localCoverPath ?? this.localCoverPath,
      genres: genres ?? this.genres,
      audioPath: clearAudioPath ? null : (audioPath ?? this.audioPath),
      isLiked: isLiked ?? this.isLiked,
      playCount: playCount,
      lastPlayedAt: lastPlayedAt,
    );
  }

  factory Track.fromJson(Map<String, dynamic> j) {
    return Track(
      id: j['id'] as String? ?? '',
      title: j['title'] as String? ?? '',
      artist: j['artist'] as String? ?? '',
      album: j['album'] as String? ?? '',
      durationSec: (j['duration_sec'] as num?)?.toInt() ?? 0,
      coverUrl: j['cover_url'] as String? ?? '',
      localCoverPath: j['local_cover_path'] as String?,
      genres: (j['genres'] as List<dynamic>?)?.map((e) => e.toString()).toList() ?? const [],
      audioPath: j['audio_path'] as String?,
      isLiked: j['is_liked'] as bool? ?? false,
      playCount: (j['play_count'] as num?)?.toInt() ?? 0,
      lastPlayedAt: (j['last_played_at'] as num?)?.toInt(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'artist': artist,
        'album': album,
        'duration_sec': durationSec,
        'cover_url': coverUrl,
        'local_cover_path': localCoverPath,
        'genres': genres,
        'audio_path': audioPath,
        'is_liked': isLiked,
        'play_count': playCount,
        'last_played_at': lastPlayedAt,
      };

  String toJsonString() => jsonEncode(toJson());
}

class StreamInfo {
  final String trackId;
  final String url;
  final String mimeType;
  final int bitrate;
  final bool isLocal;
  final Map<String, String> headers;

  const StreamInfo({
    required this.trackId,
    required this.url,
    required this.mimeType,
    required this.bitrate,
    required this.isLocal,
    required this.headers,
  });

  factory StreamInfo.fromJson(Map<String, dynamic> j) {
    final rawHeaders = (j['headers'] as Map<String, dynamic>?) ?? const {};
    return StreamInfo(
      trackId: j['track_id'] as String? ?? '',
      url: j['url'] as String? ?? '',
      mimeType: j['mime_type'] as String? ?? '',
      bitrate: (j['bitrate'] as num?)?.toInt() ?? 0,
      isLocal: j['is_local'] as bool? ?? false,
      headers: rawHeaders.map((k, v) => MapEntry(k, v.toString())),
    );
  }
}

class Playlist {
  final int id;
  final String name;
  final String description;
  final String? coverUrl;
  final int trackCount;
  final int createdAt;

  const Playlist({
    required this.id,
    required this.name,
    required this.description,
    this.coverUrl,
    required this.trackCount,
    required this.createdAt,
  });

  factory Playlist.fromJson(Map<String, dynamic> j) => Playlist(
        id: (j['id'] as num).toInt(),
        name: j['name'] as String? ?? '',
        description: j['description'] as String? ?? '',
        coverUrl: j['cover_url'] as String?,
        trackCount: (j['track_count'] as num?)?.toInt() ?? 0,
        createdAt: (j['created_at'] as num?)?.toInt() ?? 0,
      );
}

class GenreMix {
  final String title;
  final String subtitle;
  final String genre;
  final List<Track> tracks;

  const GenreMix({
    required this.title,
    required this.subtitle,
    required this.genre,
    required this.tracks,
  });

  factory GenreMix.fromJson(Map<String, dynamic> j) => GenreMix(
        title: j['title'] as String? ?? '',
        subtitle: j['subtitle'] as String? ?? '',
        genre: j['genre'] as String? ?? '',
        tracks: (j['tracks'] as List<dynamic>? ?? [])
            .map((e) => Track.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

class HomeFeed {
  final List<Track> recent;
  final List<Track> liked;
  final List<GenreMix> mixes;
  final List<Track> recommended;
  final List<String> topGenres;

  const HomeFeed({
    this.recent = const [],
    this.liked = const [],
    this.mixes = const [],
    this.recommended = const [],
    this.topGenres = const [],
  });

  factory HomeFeed.fromJson(Map<String, dynamic> j) => HomeFeed(
        recent: (j['recent'] as List<dynamic>? ?? [])
            .map((e) => Track.fromJson(e as Map<String, dynamic>))
            .toList(),
        liked: (j['liked'] as List<dynamic>? ?? [])
            .map((e) => Track.fromJson(e as Map<String, dynamic>))
            .toList(),
        mixes: (j['mixes'] as List<dynamic>? ?? [])
            .map((e) => GenreMix.fromJson(e as Map<String, dynamic>))
            .toList(),
        recommended: (j['recommended'] as List<dynamic>? ?? [])
            .map((e) => Track.fromJson(e as Map<String, dynamic>))
            .toList(),
        topGenres: (j['top_genres'] as List<dynamic>? ?? []).map((e) => e.toString()).toList(),
      );
}

class CoverPalette {
  final String dominantHex;
  final String accentHex;
  final String backgroundHex;
  final String surfaceHex;

  const CoverPalette({
    required this.dominantHex,
    required this.accentHex,
    required this.backgroundHex,
    required this.surfaceHex,
  });

  factory CoverPalette.fromJson(Map<String, dynamic> j) => CoverPalette(
        dominantHex: j['dominant_hex'] as String? ?? '#182032',
        accentHex: j['accent_hex'] as String? ?? '#1DB954',
        backgroundHex: j['background_hex'] as String? ?? '#0A0E17',
        surfaceHex: j['surface_hex'] as String? ?? '#141B29',
      );
}

class DownloadStats {
  final int trackCount;
  final int totalBytes;
  final List<Track> tracks;

  const DownloadStats({
    this.trackCount = 0,
    this.totalBytes = 0,
    this.tracks = const [],
  });

  String get formattedSize {
    if (totalBytes < 1024 * 1024) {
      return '${(totalBytes / 1024).toStringAsFixed(0)} KB';
    }
    return '${(totalBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  factory DownloadStats.fromJson(Map<String, dynamic> j) => DownloadStats(
        trackCount: (j['track_count'] as num?)?.toInt() ?? 0,
        totalBytes: (j['total_bytes'] as num?)?.toInt() ?? 0,
        tracks: (j['tracks'] as List<dynamic>? ?? [])
            .map((e) => Track.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

class ArtistCard {
  final int id;
  final String name;
  final String pictureUrl;

  const ArtistCard({
    required this.id,
    required this.name,
    required this.pictureUrl,
  });

  factory ArtistCard.fromJson(Map<String, dynamic> j) => ArtistCard(
        id: (j['id'] as num?)?.toInt() ?? 0,
        name: j['name'] as String? ?? '',
        pictureUrl: j['picture_url'] as String? ?? '',
      );
}

class ImportPlaylistResult {
  final Playlist playlist;
  final int importedCount;
  final int totalFound;

  const ImportPlaylistResult({
    required this.playlist,
    required this.importedCount,
    required this.totalFound,
  });

  factory ImportPlaylistResult.fromJson(Map<String, dynamic> j) => ImportPlaylistResult(
        playlist: Playlist.fromJson(j['playlist'] as Map<String, dynamic>),
        importedCount: (j['imported_count'] as num?)?.toInt() ?? 0,
        totalFound: (j['total_found'] as num?)?.toInt() ?? 0,
      );
}

class ShazamMatch {
  final bool found;
  final String title;
  final String artist;
  final String album;
  final String coverUrl;
  final List<String> genres;
  final Track? track;

  const ShazamMatch({
    required this.found,
    this.title = '',
    this.artist = '',
    this.album = '',
    this.coverUrl = '',
    this.genres = const [],
    this.track,
  });

  factory ShazamMatch.fromJson(Map<String, dynamic> j) => ShazamMatch(
        found: j['found'] == true,
        title: j['title'] as String? ?? '',
        artist: j['artist'] as String? ?? '',
        album: j['album'] as String? ?? '',
        coverUrl: j['cover_url'] as String? ?? '',
        genres: (j['genres'] as List<dynamic>? ?? []).map((e) => e.toString()).toList(),
        track: j['track'] != null
            ? Track.fromJson(j['track'] as Map<String, dynamic>)
            : null,
      );
}

class MusicVideoStream {
  final String videoId;
  final String title;
  final String channel;
  final String url;
  final bool isHls;
  final Map<String, String> headers;

  const MusicVideoStream({
    required this.videoId,
    required this.title,
    required this.channel,
    required this.url,
    required this.isHls,
    this.headers = const {},
  });

  factory MusicVideoStream.fromJson(Map<String, dynamic> j) {
    final rawHeaders = j['headers'] as Map<String, dynamic>? ?? const {};
    return MusicVideoStream(
      videoId: j['video_id'] as String? ?? '',
      title: j['title'] as String? ?? '',
      channel: j['channel'] as String? ?? '',
      url: j['url'] as String? ?? '',
      isHls: j['is_hls'] == true,
      headers: rawHeaders.map((k, v) => MapEntry(k, v.toString())),
    );
  }
}
