import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../models/models.dart';

// Native C signatures
typedef _FreeStrNative = Void Function(Pointer<Utf8>);
typedef _FreeStrDart = void Function(Pointer<Utf8>);

typedef _NoArgNative = Pointer<Utf8> Function();
typedef _NoArgDart = Pointer<Utf8> Function();

typedef _Str1Native = Pointer<Utf8> Function(Pointer<Utf8>);
typedef _Str1Dart = Pointer<Utf8> Function(Pointer<Utf8>);

typedef _Str2Native = Pointer<Utf8> Function(Pointer<Utf8>, Pointer<Utf8>);
typedef _Str2Dart = Pointer<Utf8> Function(Pointer<Utf8>, Pointer<Utf8>);

typedef _Str3Native = Pointer<Utf8> Function(Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>);
typedef _Str3Dart = Pointer<Utf8> Function(Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>);

typedef _StrIntNative = Pointer<Utf8> Function(Pointer<Utf8>, Int32);
typedef _StrIntDart = Pointer<Utf8> Function(Pointer<Utf8>, int);

typedef _StrDoubleNative = Pointer<Utf8> Function(Pointer<Utf8>, Double);
typedef _StrDoubleDart = Pointer<Utf8> Function(Pointer<Utf8>, double);

typedef _Int64Native = Pointer<Utf8> Function(Int64);
typedef _Int64Dart = Pointer<Utf8> Function(int);

typedef _Int64StrNative = Pointer<Utf8> Function(Int64, Pointer<Utf8>);
typedef _Int64StrDart = Pointer<Utf8> Function(int, Pointer<Utf8>);

typedef _Int32Native = Pointer<Utf8> Function(Int32);
typedef _Int32Dart = Pointer<Utf8> Function(int);

typedef _Int64Int32Native = Pointer<Utf8> Function(Int64, Int32);
typedef _Int64Int32Dart = Pointer<Utf8> Function(int, int);

typedef _BytesLenNative = Pointer<Utf8> Function(Pointer<Uint8>, IntPtr);
typedef _BytesLenDart = Pointer<Utf8> Function(Pointer<Uint8>, int);

DynamicLibrary _openLibrary() {
  if (Platform.isAndroid) {
    return DynamicLibrary.open('libspohrdz_core.so');
  }
  if (Platform.isWindows) {
    return DynamicLibrary.open('spohrdz_core.dll');
  }
  return DynamicLibrary.process();
}

DynamicLibrary? _cachedLib;
DynamicLibrary get _lib => _cachedLib ??= _openLibrary();

String _consumeCString(DynamicLibrary lib, Pointer<Utf8> ptr) {
  final freeFn = lib.lookupFunction<_FreeStrNative, _FreeStrDart>('spohrdz_free_string');
  try {
    return ptr.toDartString();
  } finally {
    freeFn(ptr);
  }
}

dynamic _unwrapResponse(String rawJson) {
  final map = jsonDecode(rawJson) as Map<String, dynamic>;
  if (map['ok'] == true) {
    return map['data'];
  }
  throw Exception(map['error']?.toString() ?? 'Unknown Rust engine error');
}

class RustEngine {
  RustEngine._();
  static final RustEngine instance = RustEngine._();

  Future<void> init(String dataDir) async {
    final raw = await Isolate.run(() {
      final lib = _openLibrary();
      final fn = lib.lookupFunction<_Str1Native, _Str1Dart>('spohrdz_init');
      final p = dataDir.toNativeUtf8();
      try {
        return _consumeCString(lib, fn(p));
      } finally {
        calloc.free(p);
      }
    });
    _unwrapResponse(raw);
  }

  Future<List<Track>> search(String query, {int limit = 15}) async {
    final raw = await Isolate.run(() {
      final lib = _openLibrary();
      final fn = lib.lookupFunction<_StrIntNative, _StrIntDart>('spohrdz_search');
      final p = query.toNativeUtf8();
      try {
        return _consumeCString(lib, fn(p, limit));
      } finally {
        calloc.free(p);
      }
    });
    final list = _unwrapResponse(raw) as List<dynamic>;
    return list.map((e) => Track.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<StreamInfo> resolveStream(String videoId) async {
    final raw = await Isolate.run(() {
      final lib = _openLibrary();
      final fn = lib.lookupFunction<_Str1Native, _Str1Dart>('spohrdz_resolve_stream');
      final p = videoId.toNativeUtf8();
      try {
        return _consumeCString(lib, fn(p));
      } finally {
        calloc.free(p);
      }
    });
    return StreamInfo.fromJson(_unwrapResponse(raw) as Map<String, dynamic>);
  }

  Future<String> cacheAudio(String videoId) async {
    final raw = await Isolate.run(() {
      final lib = _openLibrary();
      final fn = lib.lookupFunction<_Str1Native, _Str1Dart>('spohrdz_cache_audio');
      final p = videoId.toNativeUtf8();
      try {
        return _consumeCString(lib, fn(p));
      } finally {
        calloc.free(p);
      }
    });
    return _unwrapResponse(raw) as String;
  }

  void recordPlaySync(Track track, double listenRatio) {
    final jsonStr = track.toJsonString();
    final fn = _lib.lookupFunction<_StrDoubleNative, _StrDoubleDart>('spohrdz_record_play');
    final p = jsonStr.toNativeUtf8();
    try {
      final res = _consumeCString(_lib, fn(p, listenRatio));
      _unwrapResponse(res);
    } finally {
      calloc.free(p);
    }
  }

  bool toggleLikeSync(Track track) {
    final jsonStr = track.toJsonString();
    final fn = _lib.lookupFunction<_Str1Native, _Str1Dart>('spohrdz_toggle_like');
    final p = jsonStr.toNativeUtf8();
    try {
      final res = _consumeCString(_lib, fn(p));
      return _unwrapResponse(res) as bool;
    } finally {
      calloc.free(p);
    }
  }

  List<Track> getLikedTracksSync() {
    final fn = _lib.lookupFunction<_NoArgNative, _NoArgDart>('spohrdz_get_liked');
    final res = _consumeCString(_lib, fn());
    final list = _unwrapResponse(res) as List<dynamic>;
    return list.map((e) => Track.fromJson(e as Map<String, dynamic>)).toList();
  }

  List<Playlist> listPlaylistsSync() {
    final fn = _lib.lookupFunction<_NoArgNative, _NoArgDart>('spohrdz_list_playlists');
    final res = _consumeCString(_lib, fn());
    final list = _unwrapResponse(res) as List<dynamic>;
    return list.map((e) => Playlist.fromJson(e as Map<String, dynamic>)).toList();
  }

  Playlist createPlaylistSync(String name, String description) {
    final fn = _lib.lookupFunction<_Str2Native, _Str2Dart>('spohrdz_create_playlist');
    final p1 = name.toNativeUtf8();
    final p2 = description.toNativeUtf8();
    try {
      final res = _consumeCString(_lib, fn(p1, p2));
      return Playlist.fromJson(_unwrapResponse(res) as Map<String, dynamic>);
    } finally {
      calloc.free(p1);
      calloc.free(p2);
    }
  }

  void addToPlaylistSync(int playlistId, Track track) {
    final jsonStr = track.toJsonString();
    final fn = _lib.lookupFunction<_Int64StrNative, _Int64StrDart>('spohrdz_add_to_playlist');
    final p = jsonStr.toNativeUtf8();
    try {
      final res = _consumeCString(_lib, fn(playlistId, p));
      _unwrapResponse(res);
    } finally {
      calloc.free(p);
    }
  }

  List<Track> getPlaylistTracksSync(int playlistId) {
    final fn = _lib.lookupFunction<_Int64Native, _Int64Dart>('spohrdz_get_playlist_tracks');
    final res = _consumeCString(_lib, fn(playlistId));
    final list = _unwrapResponse(res) as List<dynamic>;
    return list.map((e) => Track.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<void> recordPlay(Track track, double listenRatio) async {
    final jsonStr = track.toJsonString();
    final raw = await Isolate.run(() {
      final lib = _openLibrary();
      final fn = lib.lookupFunction<_StrDoubleNative, _StrDoubleDart>('spohrdz_record_play');
      final p = jsonStr.toNativeUtf8();
      try {
        return _consumeCString(lib, fn(p, listenRatio));
      } finally {
        calloc.free(p);
      }
    });
    _unwrapResponse(raw);
  }

  Future<bool> toggleLike(Track track) async {
    final jsonStr = track.toJsonString();
    final raw = await Isolate.run(() {
      final lib = _openLibrary();
      final fn = lib.lookupFunction<_Str1Native, _Str1Dart>('spohrdz_toggle_like');
      final p = jsonStr.toNativeUtf8();
      try {
        return _consumeCString(lib, fn(p));
      } finally {
        calloc.free(p);
      }
    });
    return _unwrapResponse(raw) as bool;
  }

  Future<List<Track>> getRecommendations(Track? currentTrack, {int limit = 12}) async {
    final jsonStr = currentTrack?.toJsonString() ?? '';
    final raw = await Isolate.run(() {
      final lib = _openLibrary();
      final fn = lib.lookupFunction<_StrIntNative, _StrIntDart>('spohrdz_get_recommendations');
      final p = jsonStr.toNativeUtf8();
      try {
        return _consumeCString(lib, fn(p, limit));
      } finally {
        calloc.free(p);
      }
    });
    final list = _unwrapResponse(raw) as List<dynamic>;
    return list.map((e) => Track.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<HomeFeed> getHomeFeed() async {
    final raw = await Isolate.run(() {
      final lib = _openLibrary();
      final fn = lib.lookupFunction<_NoArgNative, _NoArgDart>('spohrdz_get_home_feed');
      return _consumeCString(lib, fn());
    });
    return HomeFeed.fromJson(_unwrapResponse(raw) as Map<String, dynamic>);
  }

  Future<Track> downloadTrack(Track track) async {
    final jsonStr = track.toJsonString();
    final raw = await Isolate.run(() {
      final lib = _openLibrary();
      final fn = lib.lookupFunction<_Str1Native, _Str1Dart>('spohrdz_download_track');
      final p = jsonStr.toNativeUtf8();
      try {
        return _consumeCString(lib, fn(p));
      } finally {
        calloc.free(p);
      }
    });
    return Track.fromJson(_unwrapResponse(raw) as Map<String, dynamic>);
  }

  Future<void> deleteDownload(String trackId) async {
    final raw = await Isolate.run(() {
      final lib = _openLibrary();
      final fn = lib.lookupFunction<_Str1Native, _Str1Dart>('spohrdz_delete_download');
      final p = trackId.toNativeUtf8();
      try {
        return _consumeCString(lib, fn(p));
      } finally {
        calloc.free(p);
      }
    });
    _unwrapResponse(raw);
  }

  Future<DownloadStats> getDownloads() async {
    final raw = await Isolate.run(() {
      final lib = _openLibrary();
      final fn = lib.lookupFunction<_NoArgNative, _NoArgDart>('spohrdz_get_downloads');
      return _consumeCString(lib, fn());
    });
    return DownloadStats.fromJson(_unwrapResponse(raw) as Map<String, dynamic>);
  }

  Future<List<Track>> getLikedTracks() async {
    final raw = await Isolate.run(() {
      final lib = _openLibrary();
      final fn = lib.lookupFunction<_NoArgNative, _NoArgDart>('spohrdz_get_liked');
      return _consumeCString(lib, fn());
    });
    final list = _unwrapResponse(raw) as List<dynamic>;
    return list.map((e) => Track.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<List<String>> getSearchHistory() async {
    final raw = await Isolate.run(() {
      final lib = _openLibrary();
      final fn = lib.lookupFunction<_NoArgNative, _NoArgDart>('spohrdz_get_search_history');
      return _consumeCString(lib, fn());
    });
    final list = _unwrapResponse(raw) as List<dynamic>;
    return list.map((e) => e.toString()).toList();
  }

  Future<CoverPalette> extractPalette(String coverUrl, String? localCoverPath) async {
    final local = localCoverPath ?? '';
    final raw = await Isolate.run(() {
      final lib = _openLibrary();
      final fn = lib.lookupFunction<_Str2Native, _Str2Dart>('spohrdz_extract_palette');
      final p1 = coverUrl.toNativeUtf8();
      final p2 = local.toNativeUtf8();
      try {
        return _consumeCString(lib, fn(p1, p2));
      } finally {
        calloc.free(p1);
        calloc.free(p2);
      }
    });
    return CoverPalette.fromJson(_unwrapResponse(raw) as Map<String, dynamic>);
  }

  Future<List<Playlist>> listPlaylists() async {
    final raw = await Isolate.run(() {
      final lib = _openLibrary();
      final fn = lib.lookupFunction<_NoArgNative, _NoArgDart>('spohrdz_list_playlists');
      return _consumeCString(lib, fn());
    });
    final list = _unwrapResponse(raw) as List<dynamic>;
    return list.map((e) => Playlist.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<Playlist> createPlaylist(String name, String description) async {
    final raw = await Isolate.run(() {
      final lib = _openLibrary();
      final fn = lib.lookupFunction<_Str2Native, _Str2Dart>('spohrdz_create_playlist');
      final p1 = name.toNativeUtf8();
      final p2 = description.toNativeUtf8();
      try {
        return _consumeCString(lib, fn(p1, p2));
      } finally {
        calloc.free(p1);
        calloc.free(p2);
      }
    });
    return Playlist.fromJson(_unwrapResponse(raw) as Map<String, dynamic>);
  }

  Future<void> deletePlaylist(int playlistId) async {
    final raw = await Isolate.run(() {
      final lib = _openLibrary();
      final fn = lib.lookupFunction<_Int64Native, _Int64Dart>('spohrdz_delete_playlist');
      return _consumeCString(lib, fn(playlistId));
    });
    _unwrapResponse(raw);
  }

  Future<void> addToPlaylist(int playlistId, Track track) async {
    final jsonStr = track.toJsonString();
    final raw = await Isolate.run(() {
      final lib = _openLibrary();
      final fn = lib.lookupFunction<_Int64StrNative, _Int64StrDart>('spohrdz_add_to_playlist');
      final p = jsonStr.toNativeUtf8();
      try {
        return _consumeCString(lib, fn(playlistId, p));
      } finally {
        calloc.free(p);
      }
    });
    _unwrapResponse(raw);
  }

  Future<List<Track>> getPlaylistTracks(int playlistId) async {
    final raw = await Isolate.run(() {
      final lib = _openLibrary();
      final fn = lib.lookupFunction<_Int64Native, _Int64Dart>('spohrdz_get_playlist_tracks');
      return _consumeCString(lib, fn(playlistId));
    });
    final list = _unwrapResponse(raw) as List<dynamic>;
    return list.map((e) => Track.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<List<ArtistCard>> getSeedArtists({int limit = 24}) async {
    final raw = await Isolate.run(() {
      final lib = _openLibrary();
      final fn = lib.lookupFunction<_Int32Native, _Int32Dart>('spohrdz_get_seed_artists');
      return _consumeCString(lib, fn(limit));
    });
    final list = _unwrapResponse(raw) as List<dynamic>;
    return list.map((e) => ArtistCard.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<List<ArtistCard>> searchArtists(String query, {int limit = 15}) async {
    final raw = await Isolate.run(() {
      final lib = _openLibrary();
      final fn = lib.lookupFunction<_StrIntNative, _StrIntDart>('spohrdz_search_artists');
      final p = query.toNativeUtf8();
      try {
        return _consumeCString(lib, fn(p, limit));
      } finally {
        calloc.free(p);
      }
    });
    final list = _unwrapResponse(raw) as List<dynamic>;
    return list.map((e) => ArtistCard.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<List<ArtistCard>> getRelatedArtists(int artistId, {int limit = 9}) async {
    final raw = await Isolate.run(() {
      final lib = _openLibrary();
      final fn = lib.lookupFunction<_Int64Int32Native, _Int64Int32Dart>('spohrdz_get_related_artists');
      return _consumeCString(lib, fn(artistId, limit));
    });
    final list = _unwrapResponse(raw) as List<dynamic>;
    return list.map((e) => ArtistCard.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<void> completeOnboarding(List<String> artistNames) async {
    final jsonStr = jsonEncode(artistNames);
    final raw = await Isolate.run(() {
      final lib = _openLibrary();
      final fn = lib.lookupFunction<_Str1Native, _Str1Dart>('spohrdz_complete_onboarding');
      final p = jsonStr.toNativeUtf8();
      try {
        return _consumeCString(lib, fn(p));
      } finally {
        calloc.free(p);
      }
    });
    _unwrapResponse(raw);
  }

  Future<ImportPlaylistResult> importPlaylistUrl(String url) async {
    final raw = await Isolate.run(() {
      final lib = _openLibrary();
      final fn = lib.lookupFunction<_Str1Native, _Str1Dart>('spohrdz_import_playlist_url');
      final p = url.toNativeUtf8();
      try {
        return _consumeCString(lib, fn(p));
      } finally {
        calloc.free(p);
      }
    });
    return ImportPlaylistResult.fromJson(_unwrapResponse(raw) as Map<String, dynamic>);
  }

  Future<ShazamMatch> recognizePcm(Uint8List pcmBytes) async {
    final raw = await Isolate.run(() {
      final lib = _openLibrary();
      final fn = lib.lookupFunction<_BytesLenNative, _BytesLenDart>('spohrdz_recognize_pcm');
      final ptr = calloc<Uint8>(pcmBytes.length);
      try {
        ptr.asTypedList(pcmBytes.length).setAll(0, pcmBytes);
        return _consumeCString(lib, fn(ptr, pcmBytes.length));
      } finally {
        calloc.free(ptr);
      }
    });
    return ShazamMatch.fromJson(_unwrapResponse(raw) as Map<String, dynamic>);
  }

  Future<MusicVideoStream> resolveMusicVideo(
    String title,
    String artist,
    String fallbackVideoId,
  ) async {
    final raw = await Isolate.run(() {
      final lib = _openLibrary();
      final fn = lib.lookupFunction<_Str3Native, _Str3Dart>('spohrdz_resolve_music_video');
      final p1 = title.toNativeUtf8();
      final p2 = artist.toNativeUtf8();
      final p3 = fallbackVideoId.toNativeUtf8();
      try {
        return _consumeCString(lib, fn(p1, p2, p3));
      } finally {
        calloc.free(p1);
        calloc.free(p2);
        calloc.free(p3);
      }
    });
    return MusicVideoStream.fromJson(_unwrapResponse(raw) as Map<String, dynamic>);
  }
}
