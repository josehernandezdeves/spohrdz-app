import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';

const String kSupabaseUrl = 'https://nukfkiitbvvkfjttivjr.supabase.co';
const String kSupabaseAnonKey =
    'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6Im51a2ZraWl0YnZ2a2ZqdHRpdmpyIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTU5ODUyODYsImV4cCI6MjExMTU2MTI4Nn0.4PrayCY_yrxSrhi-zEuFaUHNcbBAtyCOkWkqvoSg3Zg';

class UserProfile {
  final String id;
  final String username;
  final String displayName;
  final String avatarUrl;
  final Map<String, dynamic>? currentTrackJson;
  final bool isPlaying;
  final DateTime? lastActiveAt;

  const UserProfile({
    required this.id,
    required this.username,
    required this.displayName,
    this.avatarUrl = '',
    this.currentTrackJson,
    this.isPlaying = false,
    this.lastActiveAt,
  });

  factory UserProfile.fromJson(Map<String, dynamic> j) => UserProfile(
        id: j['id']?.toString() ?? '',
        username: j['username']?.toString() ?? '',
        displayName: j['display_name']?.toString() ?? '',
        avatarUrl: j['avatar_url']?.toString() ?? '',
        currentTrackJson: j['current_track_json'] is Map<String, dynamic>
            ? j['current_track_json'] as Map<String, dynamic>
            : null,
        isPlaying: j['is_playing'] == true,
        lastActiveAt: j['last_active_at'] != null
            ? DateTime.tryParse(j['last_active_at'].toString())
            : null,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'username': username,
        'display_name': displayName,
        'avatar_url': avatarUrl,
        'current_track_json': currentTrackJson,
        'is_playing': isPlaying,
        'last_active_at': lastActiveAt?.toIso8601String(),
      };

  Track? get currentTrack {
    if (currentTrackJson == null) return null;
    try {
      return Track.fromJson(currentTrackJson!);
    } catch (_) {
      return null;
    }
  }

  bool get isRecentlyActive {
    if (lastActiveAt == null) return false;
    return DateTime.now().toUtc().difference(lastActiveAt!.toUtc()).inMinutes < 10;
  }
}

class FriendshipItem {
  final String id;
  final String requesterId;
  final String addresseeId;
  final String status; // pending, accepted, rejected
  final UserProfile peer;
  final DateTime? createdAt;

  const FriendshipItem({
    required this.id,
    required this.requesterId,
    required this.addresseeId,
    required this.status,
    required this.peer,
    this.createdAt,
  });
}

class CloudPlaybackSnapshot {
  final Track track;
  final int positionMs;
  final bool isPlaying;
  final String deviceName;
  final List<Track> queue;
  final DateTime updatedAt;

  const CloudPlaybackSnapshot({
    required this.track,
    required this.positionMs,
    required this.isPlaying,
    required this.deviceName,
    required this.queue,
    required this.updatedAt,
  });
}

class SupabaseService extends ChangeNotifier {
  SupabaseService._();
  static final SupabaseService instance = SupabaseService._();

  static const _kAccessToken = 'spohrdz_sb_access_token';
  static const _kRefreshToken = 'spohrdz_sb_refresh_token';
  static const _kUserId = 'spohrdz_sb_user_id';
  static const _kUserEmail = 'spohrdz_sb_user_email';
  static const _kCachedProfile = 'spohrdz_sb_cached_profile';

  String? _accessToken;
  String? _refreshToken;
  String? _userId;
  String? _userEmail;
  UserProfile? _profile;

  bool _isSyncing = false;
  DateTime? _lastCloudSyncAt;

  List<FriendshipItem> _friends = [];
  List<FriendshipItem> _incomingRequests = [];
  List<FriendshipItem> _outgoingRequests = [];

  bool get isLoggedIn => _userId != null && _accessToken != null;
  String? get userId => _userId;
  String? get userEmail => _userEmail;
  UserProfile? get profile => _profile;
  bool get isSyncing => _isSyncing;
  DateTime? get lastCloudSyncAt => _lastCloudSyncAt;

  List<FriendshipItem> get friends => _friends;
  List<FriendshipItem> get incomingRequests => _incomingRequests;
  List<FriendshipItem> get outgoingRequests => _outgoingRequests;
  int get pendingRequestCount => _incomingRequests.length;

  String get localDeviceName {
    try {
      final host = Platform.localHostname;
      if (host.isNotEmpty) return host;
    } catch (_) {}
    return Platform.isWindows ? 'PC Windows' : 'Teléfono Android';
  }

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    _accessToken = prefs.getString(_kAccessToken);
    _refreshToken = prefs.getString(_kRefreshToken);
    _userId = prefs.getString(_kUserId);
    _userEmail = prefs.getString(_kUserEmail);
    final rawProfile = prefs.getString(_kCachedProfile);
    if (rawProfile != null && rawProfile.isNotEmpty) {
      try {
        _profile = UserProfile.fromJson(jsonDecode(rawProfile) as Map<String, dynamic>);
      } catch (_) {}
    }

    if (isLoggedIn) {
      // Refresh session silently in background (hybrid offline-first: never block startup)
      unawaited(_silentStartupRefresh());
    }
    notifyListeners();
  }

  Future<void> _silentStartupRefresh() async {
    try {
      await refreshSession();
      await fetchMyProfile();
      await refreshFriendships();
    } catch (e) {
      debugPrint('[Supabase] Offline or startup refresh skipped: $e');
    }
  }

  Future<void> _persistSession() async {
    final prefs = await SharedPreferences.getInstance();
    if (_accessToken != null) {
      await prefs.setString(_kAccessToken, _accessToken!);
    } else {
      await prefs.remove(_kAccessToken);
    }
    if (_refreshToken != null) {
      await prefs.setString(_kRefreshToken, _refreshToken!);
    } else {
      await prefs.remove(_kRefreshToken);
    }
    if (_userId != null) {
      await prefs.setString(_kUserId, _userId!);
    } else {
      await prefs.remove(_kUserId);
    }
    if (_userEmail != null) {
      await prefs.setString(_kUserEmail, _userEmail!);
    } else {
      await prefs.remove(_kUserEmail);
    }
    if (_profile != null) {
      await prefs.setString(_kCachedProfile, jsonEncode(_profile!.toJson()));
    } else {
      await prefs.remove(_kCachedProfile);
    }
  }

  Future<Map<String, dynamic>> _httpRequest(
    String method,
    String path, {
    Object? body,
    Map<String, String>? extraHeaders,
    bool useAuthToken = true,
    bool retryOn401 = true,
  }) async {
    final client = HttpClient();
    client.connectionTimeout = const Duration(seconds: 8);
    try {
      final uri = Uri.parse('$kSupabaseUrl$path');
      final req = await client.openUrl(method, uri);
      req.headers.set('apikey', kSupabaseAnonKey);
      req.headers.set('Content-Type', 'application/json');
      if (useAuthToken && _accessToken != null) {
        req.headers.set('Authorization', 'Bearer $_accessToken');
      } else {
        req.headers.set('Authorization', 'Bearer $kSupabaseAnonKey');
      }
      extraHeaders?.forEach((k, v) => req.headers.set(k, v));

      if (body != null) {
        final encoded = utf8.encode(jsonEncode(body));
        req.headers.set('Content-Length', encoded.length.toString());
        req.add(encoded);
      }

      final resp = await req.close().timeout(const Duration(seconds: 12));
      final raw = await utf8.decoder.bind(resp).join();

      if (resp.statusCode == 401 && retryOn401 && useAuthToken && _refreshToken != null) {
        final refreshed = await refreshSession();
        if (refreshed) {
          return _httpRequest(
            method,
            path,
            body: body,
            extraHeaders: extraHeaders,
            useAuthToken: useAuthToken,
            retryOn401: false,
          );
        }
      }

      dynamic parsed;
      if (raw.trim().isNotEmpty) {
        try {
          parsed = jsonDecode(raw);
        } catch (_) {
          parsed = raw;
        }
      }

      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        return {'status': resp.statusCode, 'data': parsed};
      }

      String errMsg = 'Error ${resp.statusCode}';
      if (parsed is Map<String, dynamic>) {
        errMsg = (parsed['msg'] ??
                parsed['error_description'] ??
                parsed['message'] ??
                parsed['error'] ??
                errMsg)
            .toString();
      }
      throw Exception(errMsg);
    } finally {
      client.close();
    }
  }

  Future<bool> refreshSession() async {
    if (_refreshToken == null) return false;
    try {
      final res = await _httpRequest(
        'POST',
        '/auth/v1/token?grant_type=refresh_token',
        body: {'refresh_token': _refreshToken},
        useAuthToken: false,
        retryOn401: false,
      );
      final data = res['data'] as Map<String, dynamic>;
      _accessToken = data['access_token'] as String?;
      _refreshToken = data['refresh_token'] as String? ?? _refreshToken;
      final user = data['user'] as Map<String, dynamic>?;
      if (user != null) {
        _userId = user['id']?.toString();
        _userEmail = user['email']?.toString();
      }
      await _persistSession();
      notifyListeners();
      return _accessToken != null;
    } catch (e) {
      debugPrint('[Supabase] refreshSession failed: $e');
      return false;
    }
  }

  String _sanitizeUsername(String raw) {
    return raw.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9_.]'), '');
  }

  Future<void> signUp({
    required String email,
    required String password,
    required String username,
    required String displayName,
    String? avatarFilePath,
  }) async {
    final cleanUsername = _sanitizeUsername(username);
    if (cleanUsername.length < 3) {
      throw Exception('El username debe tener al menos 3 caracteres (letras, números, _ o .).');
    }
    if (displayName.trim().isEmpty) {
      throw Exception('Ingresa tu nombre.');
    }
    if (password.length < 6) {
      throw Exception('La contraseña debe tener al menos 6 caracteres.');
    }

    final res = await _httpRequest(
      'POST',
      '/auth/v1/signup',
      body: {
        'email': email.trim(),
        'password': password,
        'data': {
          'username': cleanUsername,
          'display_name': displayName.trim(),
        },
      },
      useAuthToken: false,
    );

    final data = res['data'] as Map<String, dynamic>;
    _accessToken = data['access_token'] as String?;
    _refreshToken = data['refresh_token'] as String?;
    final user = data['user'] as Map<String, dynamic>?;
    _userId = user?['id']?.toString() ?? data['id']?.toString();
    _userEmail = email.trim();

    // If signup didn't directly return tokens, perform login immediately (auto-confirmed via DB trigger)
    if (_accessToken == null) {
      await _signInRaw(email: email.trim(), password: password);
    }

    if (_userId == null || _accessToken == null) {
      throw Exception('No se pudo completar el registro. Intenta iniciar sesión.');
    }

    String avatarUrl = '';
    if (avatarFilePath != null && avatarFilePath.isNotEmpty) {
      try {
        avatarUrl = await uploadAvatar(avatarFilePath);
      } catch (e) {
        debugPrint('[Supabase] Avatar upload on signup failed: $e');
      }
    }

    // Create profile
    await _httpRequest(
      'POST',
      '/rest/v1/profiles',
      body: {
        'id': _userId,
        'username': cleanUsername,
        'display_name': displayName.trim(),
        'avatar_url': avatarUrl,
      },
      extraHeaders: {'Prefer': 'resolution=merge-duplicates,return=representation'},
    );

    _profile = UserProfile(
      id: _userId!,
      username: cleanUsername,
      displayName: displayName.trim(),
      avatarUrl: avatarUrl,
    );
    await _persistSession();
    notifyListeners();
  }

  Future<void> _signInRaw({required String email, required String password}) async {
    final res = await _httpRequest(
      'POST',
      '/auth/v1/token?grant_type=password',
      body: {
        'email': email.trim(),
        'password': password,
      },
      useAuthToken: false,
    );
    final data = res['data'] as Map<String, dynamic>;
    _accessToken = data['access_token'] as String?;
    _refreshToken = data['refresh_token'] as String?;
    final user = data['user'] as Map<String, dynamic>?;
    _userId = user?['id']?.toString();
    _userEmail = user?['email']?.toString() ?? email.trim();
  }

  Future<void> signIn({
    required String email,
    required String password,
  }) async {
    await _signInRaw(email: email, password: password);
    if (!isLoggedIn) {
      throw Exception('Credenciales inválidas.');
    }
    await fetchMyProfile();

    // Ensure profile exists for legacy/edge accounts
    if (_profile == null && _userId != null) {
      final fallbackUser = _sanitizeUsername(email.split('@').first) +
          _userId!.substring(0, 4);
      final display = email.split('@').first;
      await _httpRequest(
        'POST',
        '/rest/v1/profiles',
        body: {
          'id': _userId,
          'username': fallbackUser,
          'display_name': display,
          'avatar_url': '',
        },
        extraHeaders: {'Prefer': 'resolution=merge-duplicates'},
      );
      _profile = UserProfile(
        id: _userId!,
        username: fallbackUser,
        displayName: display,
      );
    }

    await _persistSession();
    unawaited(refreshFriendships());
    notifyListeners();
  }

  Future<void> signOut() async {
    _accessToken = null;
    _refreshToken = null;
    _userId = null;
    _userEmail = null;
    _profile = null;
    _friends = [];
    _incomingRequests = [];
    _outgoingRequests = [];
    await _persistSession();
    notifyListeners();
  }

  Future<UserProfile?> fetchMyProfile() async {
    if (!isLoggedIn) return null;
    final res = await _httpRequest(
      'GET',
      '/rest/v1/profiles?id=eq.$_userId&select=*',
    );
    final list = res['data'] as List<dynamic>? ?? [];
    if (list.isNotEmpty) {
      _profile = UserProfile.fromJson(list.first as Map<String, dynamic>);
      await _persistSession();
      notifyListeners();
    }
    return _profile;
  }

  Future<String> uploadAvatar(String filePath) async {
    if (!isLoggedIn) throw Exception('Inicia sesión primero.');
    final file = File(filePath);
    if (!await file.exists()) throw Exception('Archivo de imagen no encontrado.');

    final bytes = await file.readAsBytes();
    if (bytes.length > 5 * 1024 * 1024) {
      throw Exception('La imagen supera los 5 MB.');
    }

    final lower = filePath.toLowerCase();
    String ext = 'jpg';
    String mime = 'image/jpeg';
    if (lower.endsWith('.png')) {
      ext = 'png';
      mime = 'image/png';
    } else if (lower.endsWith('.webp')) {
      ext = 'webp';
      mime = 'image/webp';
    }

    final objectPath = '$_userId/avatar_${DateTime.now().millisecondsSinceEpoch}.$ext';
    final client = HttpClient();
    client.connectionTimeout = const Duration(seconds: 12);
    try {
      final uri = Uri.parse('$kSupabaseUrl/storage/v1/object/avatars/$objectPath');
      final req = await client.postUrl(uri);
      req.headers.set('apikey', kSupabaseAnonKey);
      req.headers.set('Authorization', 'Bearer $_accessToken');
      req.headers.set('Content-Type', mime);
      req.headers.set('x-upsert', 'true');
      req.headers.set('Content-Length', bytes.length.toString());
      req.add(bytes);

      final resp = await req.close().timeout(const Duration(seconds: 20));
      final body = await utf8.decoder.bind(resp).join();
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw Exception('Error subiendo foto (${resp.statusCode}): $body');
      }
      return '$kSupabaseUrl/storage/v1/object/public/avatars/$objectPath';
    } finally {
      client.close();
    }
  }

  Future<void> updateProfile({
    String? displayName,
    String? username,
    String? avatarFilePath,
  }) async {
    if (!isLoggedIn) throw Exception('No hay sesión activa.');
    final updates = <String, dynamic>{
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    };
    if (displayName != null && displayName.trim().isNotEmpty) {
      updates['display_name'] = displayName.trim();
    }
    if (username != null && username.trim().isNotEmpty) {
      final clean = _sanitizeUsername(username);
      if (clean.length < 3) {
        throw Exception('El username debe tener al menos 3 caracteres.');
      }
      updates['username'] = clean;
    }
    if (avatarFilePath != null && avatarFilePath.isNotEmpty) {
      updates['avatar_url'] = await uploadAvatar(avatarFilePath);
    }

    await _httpRequest(
      'PATCH',
      '/rest/v1/profiles?id=eq.$_userId',
      body: updates,
    );
    await fetchMyProfile();
  }

  // -------------------------------------------------------------
  // HYBRID CLOUD LIBRARY SYNC (Local SQLite <-> Supabase)
  // -------------------------------------------------------------
  Future<void> syncLibraryWithCloud({
    required Future<Map<String, dynamic>> Function() exportLocal,
    required Future<void> Function(Map<String, dynamic> cloudData) importToLocal,
  }) async {
    if (!isLoggedIn || _isSyncing) return;
    _isSyncing = true;
    notifyListeners();
    try {
      // 1. Fetch existing cloud library
      final res = await _httpRequest(
        'GET',
        '/rest/v1/user_library?user_id=eq.$_userId&select=*',
      );
      final list = res['data'] as List<dynamic>? ?? [];
      if (list.isNotEmpty) {
        final row = list.first as Map<String, dynamic>;
        final cloudPayload = <String, dynamic>{
          'likedTracks': row['liked_tracks'] ?? [],
          'recentTracks': row['recent_tracks'] ?? [],
          'playlists': row['playlists'] ?? [],
          'searchHistory': row['search_history'] ?? [],
          'onboardingDone': row['onboarding_done'] ?? true,
        };
        // Merge cloud into local SQLite
        await importToLocal(cloudPayload);
      }

      // 2. Export merged local SQLite and push back to Supabase (also migrates existing local data!)
      final mergedLocal = await exportLocal();
      await _httpRequest(
        'POST',
        '/rest/v1/user_library',
        body: {
          'user_id': _userId,
          'liked_tracks': mergedLocal['likedTracks'] ?? [],
          'recent_tracks': mergedLocal['recentTracks'] ?? [],
          'playlists': mergedLocal['playlists'] ?? [],
          'search_history': mergedLocal['searchHistory'] ?? [],
          'onboarding_done': mergedLocal['onboardingDone'] ?? true,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        },
        extraHeaders: {'Prefer': 'resolution=merge-duplicates'},
      );
      _lastCloudSyncAt = DateTime.now();
    } catch (e) {
      debugPrint('[Supabase] Cloud sync skipped/failed (offline?): $e');
    } finally {
      _isSyncing = false;
      notifyListeners();
    }
  }

  // -------------------------------------------------------------
  // LIVE PRESENCE & CLOUD HANDOFF
  // -------------------------------------------------------------
  DateTime _lastPresencePush = DateTime.fromMillisecondsSinceEpoch(0);

  Future<void> pushPlaybackPresence({
    required Track? track,
    required bool isPlaying,
    required int positionMs,
    required List<Track> queue,
    bool force = false,
  }) async {
    if (!isLoggedIn) return;
    final now = DateTime.now();
    if (!force && now.difference(_lastPresencePush).inSeconds < 8) return;
    _lastPresencePush = now;

    try {
      final nowIso = now.toUtc().toIso8601String();
      await _httpRequest(
        'PATCH',
        '/rest/v1/profiles?id=eq.$_userId',
        body: {
          'current_track_json': track?.toJson(),
          'is_playing': isPlaying,
          'last_active_at': nowIso,
        },
      );

      if (track != null) {
        await _httpRequest(
          'POST',
          '/rest/v1/user_library',
          body: {
            'user_id': _userId,
            'playback_state': {
              'track': track.toJson(),
              'positionMs': positionMs,
              'isPlaying': isPlaying,
              'deviceName': localDeviceName,
              'queue': queue.take(30).map((t) => t.toJson()).toList(),
              'updatedAt': nowIso,
            },
            'updated_at': nowIso,
          },
          extraHeaders: {'Prefer': 'resolution=merge-duplicates'},
        );
      }
    } catch (e) {
      debugPrint('[Supabase] Presence push skipped: $e');
    }
  }

  Future<CloudPlaybackSnapshot?> fetchCloudPlaybackSnapshot() async {
    if (!isLoggedIn) return null;
    try {
      final res = await _httpRequest(
        'GET',
        '/rest/v1/user_library?user_id=eq.$_userId&select=playback_state',
      );
      final list = res['data'] as List<dynamic>? ?? [];
      if (list.isEmpty) return null;
      final state = (list.first as Map<String, dynamic>)['playback_state'] as Map<String, dynamic>?;
      if (state == null || state['track'] == null) return null;

      final track = Track.fromJson(state['track'] as Map<String, dynamic>);
      final queue = (state['queue'] as List<dynamic>? ?? [])
          .map((e) => Track.fromJson(e as Map<String, dynamic>))
          .toList();
      return CloudPlaybackSnapshot(
        track: track,
        positionMs: (state['positionMs'] as num?)?.toInt() ?? 0,
        isPlaying: state['isPlaying'] == true,
        deviceName: state['deviceName']?.toString() ?? 'Otro dispositivo',
        queue: queue,
        updatedAt: DateTime.tryParse(state['updatedAt']?.toString() ?? '') ?? DateTime.now(),
      );
    } catch (e) {
      debugPrint('[Supabase] fetchCloudPlaybackSnapshot error: $e');
      return null;
    }
  }

  // -------------------------------------------------------------
  // FRIENDS SYSTEM (In-app only notifications)
  // -------------------------------------------------------------
  Future<List<UserProfile>> searchUsers(String query) async {
    if (!isLoggedIn) return [];
    final q = query.trim().replaceAll('@', '');
    if (q.isEmpty) return [];
    final encoded = Uri.encodeComponent('*$q*');
    final res = await _httpRequest(
      'GET',
      '/rest/v1/profiles?or=(username.ilike.$encoded,display_name.ilike.$encoded)&id=neq.$_userId&limit=20&select=*',
    );
    final list = res['data'] as List<dynamic>? ?? [];
    return list.map((e) => UserProfile.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<void> refreshFriendships() async {
    if (!isLoggedIn) return;
    try {
      final res = await _httpRequest(
        'GET',
        '/rest/v1/friendships?or=(requester_id.eq.$_userId,addressee_id.eq.$_userId)&status=neq.rejected&select=*',
      );
      final rows = res['data'] as List<dynamic>? ?? [];
      if (rows.isEmpty) {
        _friends = [];
        _incomingRequests = [];
        _outgoingRequests = [];
        notifyListeners();
        return;
      }

      final peerIds = <String>{};
      for (final r in rows) {
        final m = r as Map<String, dynamic>;
        final reqId = m['requester_id'].toString();
        final addId = m['addressee_id'].toString();
        peerIds.add(reqId == _userId ? addId : reqId);
      }

      final idsParam = peerIds.join(',');
      final profRes = await _httpRequest(
        'GET',
        '/rest/v1/profiles?id=in.($idsParam)&select=*',
      );
      final profList = profRes['data'] as List<dynamic>? ?? [];
      final profMap = <String, UserProfile>{};
      for (final p in profList) {
        final up = UserProfile.fromJson(p as Map<String, dynamic>);
        profMap[up.id] = up;
      }

      final accepted = <FriendshipItem>[];
      final incoming = <FriendshipItem>[];
      final outgoing = <FriendshipItem>[];

      for (final r in rows) {
        final m = r as Map<String, dynamic>;
        final reqId = m['requester_id'].toString();
        final addId = m['addressee_id'].toString();
        final status = m['status']?.toString() ?? 'pending';
        final peerId = reqId == _userId ? addId : reqId;
        final peer = profMap[peerId];
        if (peer == null) continue;

        final item = FriendshipItem(
          id: m['id'].toString(),
          requesterId: reqId,
          addresseeId: addId,
          status: status,
          peer: peer,
          createdAt: DateTime.tryParse(m['created_at']?.toString() ?? ''),
        );

        if (status == 'accepted') {
          accepted.add(item);
        } else if (status == 'pending') {
          if (addId == _userId) {
            incoming.add(item);
          } else {
            outgoing.add(item);
          }
        }
      }

      _friends = accepted;
      _incomingRequests = incoming;
      _outgoingRequests = outgoing;
      notifyListeners();
    } catch (e) {
      debugPrint('[Supabase] refreshFriendships failed: $e');
    }
  }

  Future<void> sendFriendRequest(String targetUserId) async {
    if (!isLoggedIn) throw Exception('Inicia sesión primero.');
    await _httpRequest(
      'POST',
      '/rest/v1/friendships',
      body: {
        'requester_id': _userId,
        'addressee_id': targetUserId,
        'status': 'pending',
      },
      extraHeaders: {'Prefer': 'resolution=merge-duplicates'},
    );
    await refreshFriendships();
  }

  Future<void> acceptFriendRequest(String friendshipId) async {
    if (!isLoggedIn) return;
    await _httpRequest(
      'PATCH',
      '/rest/v1/friendships?id=eq.$friendshipId',
      body: {
        'status': 'accepted',
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      },
    );
    await refreshFriendships();
  }

  Future<void> removeFriendship(String friendshipId) async {
    if (!isLoggedIn) return;
    await _httpRequest(
      'DELETE',
      '/rest/v1/friendships?id=eq.$friendshipId',
    );
    await refreshFriendships();
  }
}
