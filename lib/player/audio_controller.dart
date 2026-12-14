import 'dart:async';
import 'dart:io';
import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/rust_bridge.dart';
import '../models/models.dart';
import '../services/discord_rpc_service.dart';
import '../services/p2p_sync_service.dart';
import '../services/supabase_service.dart';
import '../theme/theme_controller.dart';

class SpohrdzAudioHandler extends BaseAudioHandler with SeekHandler {
  AndroidEqualizer equalizer = AndroidEqualizer();
  AndroidLoudnessEnhancer loudnessEnhancer = AndroidLoudnessEnhancer();
  AudioPlayer player = AudioPlayer();
  AudioPlayer? _outgoingPlayer;
  bool _fxDisabledDueToError = false;

  int fadeDurationMs = 1200;
  int crossfadeSec = 4;
  double _currentSpeed = 1.0;

  StreamSubscription<PlaybackEvent>? _eventSub;
  StreamSubscription<ProcessingState>? _stateSub;
  StreamSubscription<Duration>? _posSub;
  StreamSubscription<Duration?>? _durSub;
  StreamSubscription<bool>? _playingSub;

  void Function(Duration)? onPositionChanged;
  void Function(Duration)? onDurationChanged;
  void Function(bool)? onPlayingChanged;
  Future<void> Function()? onSkipNextCallback;
  Future<void> Function()? onSkipPreviousCallback;
  Future<void> Function()? onTrackCompletedCallback;

  SpohrdzAudioHandler() {
    player = _createConfiguredPlayer(attachFx: true);
    _attachPlayerListeners(player);
    _initSession();
  }

  AudioPlayer _createConfiguredPlayer({required bool attachFx}) {
    if (attachFx && Platform.isAndroid && !_fxDisabledDueToError) {
      equalizer = AndroidEqualizer();
      loudnessEnhancer = AndroidLoudnessEnhancer();
      return AudioPlayer(
        audioPipeline: AudioPipeline(
          androidAudioEffects: [equalizer, loudnessEnhancer],
        ),
      );
    }
    return AudioPlayer();
  }

  bool _isAudioFxNativeError(Object e) {
    final msg = e.toString().toLowerCase();
    return msg.contains('equalizer') ||
        msg.contains('audiofx') ||
        msg.contains('loudnessenhancer') ||
        msg.contains('getnumberofbands');
  }

  void _recoverPlayerWithoutFx() {
    _fxDisabledDueToError = true;
    final broken = player;
    final fresh = _createConfiguredPlayer(attachFx: false);
    player = fresh;
    _attachPlayerListeners(fresh);
    unawaited(broken.dispose().catchError((_) {}));
    debugPrint('[SpohrdzPlayer] Recovered AudioPlayer without Android AudioFX pipeline');
  }

  void _attachPlayerListeners(AudioPlayer p) {
    _eventSub?.cancel();
    _stateSub?.cancel();
    _posSub?.cancel();
    _durSub?.cancel();
    _playingSub?.cancel();

    _eventSub = p.playbackEventStream.listen(
      (ev) {
        if (!identical(p, player)) return;
        _broadcastState();
      },
      onError: (Object e, StackTrace st) {
        debugPrint('[SpohrdzPlayer] playbackEventStream error: $e');
      },
    );
    _stateSub = p.processingStateStream.listen(
      (state) {
        if (!identical(p, player)) return;
        _broadcastState();
        if (state == ProcessingState.completed) {
          onTrackCompletedCallback?.call();
        }
      },
      onError: (Object e, StackTrace st) {
        debugPrint('[SpohrdzPlayer] processingStateStream error: $e');
      },
    );
    _posSub = p.positionStream.listen(
      (pos) {
        if (!identical(p, player)) return;
        onPositionChanged?.call(pos);
      },
      onError: (Object _, StackTrace __) {},
    );
    _durSub = p.durationStream.listen(
      (d) {
        if (!identical(p, player)) return;
        if (d != null) onDurationChanged?.call(d);
      },
      onError: (Object _, StackTrace __) {},
    );
    _playingSub = p.playingStream.listen(
      (pl) {
        if (!identical(p, player)) return;
        _broadcastState();
        onPlayingChanged?.call(pl);
      },
      onError: (Object _, StackTrace __) {},
    );
  }

  void _broadcastState() {
    playbackState.add(
      PlaybackState(
        controls: [
          MediaControl.skipToPrevious,
          if (player.playing) MediaControl.pause else MediaControl.play,
          MediaControl.skipToNext,
        ],
        systemActions: const {
          MediaAction.seek,
          MediaAction.seekForward,
          MediaAction.seekBackward,
          MediaAction.skipToPrevious,
          MediaAction.skipToNext,
          MediaAction.play,
          MediaAction.pause,
          MediaAction.playPause,
          MediaAction.stop,
        },
        androidCompactActionIndices: const [0, 1, 2],
        processingState: const {
          ProcessingState.idle: AudioProcessingState.idle,
          ProcessingState.loading: AudioProcessingState.loading,
          ProcessingState.buffering: AudioProcessingState.buffering,
          ProcessingState.ready: AudioProcessingState.ready,
          ProcessingState.completed: AudioProcessingState.completed,
        }[player.processingState]!,
        playing: player.playing,
        updatePosition: player.position,
        bufferedPosition: player.bufferedPosition,
        speed: player.speed,
      ),
    );
  }

  Future<void> _rampVolumeFor(AudioPlayer target, double from, double to, int durationMs) async {
    if (durationMs <= 50) {
      try {
        await target.setVolume(to);
      } catch (_) {}
      return;
    }
    const steps = 16;
    final stepDelay = Duration(milliseconds: (durationMs / steps).round().clamp(15, 250));
    for (int i = 0; i <= steps; i++) {
      final t = i / steps;
      final eased = t * t * (3 - 2 * t);
      try {
        await target.setVolume((from + (to - from) * eased).clamp(0.0, 1.0));
      } catch (_) {
        break;
      }
      if (i < steps) await Future.delayed(stepDelay);
    }
  }

  Future<void> _rampVolume(double from, double to, int durationMs) async {
    await _rampVolumeFor(player, from, to, durationMs);
  }

  Future<void> _initSession() async {
    if (!Platform.isAndroid && !Platform.isIOS) return;
    try {
      final session = await AudioSession.instance;
      await session.configure(const AudioSessionConfiguration.music());
    } catch (_) {}
  }

  Future<void> _setSourceOnPlayer(AudioPlayer p, Track track, StreamInfo stream) async {
    if (stream.isLocal) {
      await p.setAudioSource(AudioSource.file(stream.url));
    } else {
      bool loaded = false;
      try {
        // Always pass matching client User-Agent headers first so GVS does not 403
        await p.setAudioSource(
          AudioSource.uri(
            Uri.parse(stream.url),
            headers: stream.headers.isNotEmpty ? stream.headers : null,
          ),
        );
        loaded = true;
      } catch (e) {
        if (_isAudioFxNativeError(e)) rethrow;
        debugPrint('[SpohrdzPlayer] ExoPlayer URI failed ($e), falling back to Rust cacheAudio...');
      }

      if (!loaded) {
        final cachedPath = await RustEngine.instance.cacheAudio(track.id);
        debugPrint('[SpohrdzPlayer] cacheAudio succeeded: $cachedPath');
        await p.setAudioSource(AudioSource.file(cachedPath));
      }
    }
    if (_currentSpeed != 1.0) {
      try {
        await p.setSpeed(_currentSpeed);
      } catch (_) {}
    }
  }

  Future<void> playSource({
    required Track track,
    required StreamInfo stream,
    bool crossfade = false,
  }) async {
    Uri? artUri;
    if (track.localCoverPath != null && File(track.localCoverPath!).existsSync()) {
      artUri = Uri.file(track.localCoverPath!);
    } else if (track.coverUrl.isNotEmpty) {
      artUri = Uri.tryParse(track.coverUrl);
    }

    mediaItem.add(
      MediaItem(
        id: track.id,
        title: track.title,
        artist: track.artist,
        album: track.album.isNotEmpty ? track.album : track.primaryGenre,
        duration: track.durationSec > 0 ? Duration(seconds: track.durationSec) : null,
        artUri: artUri,
      ),
    );
    _broadcastState();

    final cfMs = crossfade ? (crossfadeSec * 1000) : 0;

    // True overlapping A/B crossfade when transitioning naturally near track end
    if (cfMs >= 1000 && player.playing) {
      // Immediately detach completion/position listeners from outgoing player so it can NEVER trigger a second next()
      _stateSub?.cancel();
      _posSub?.cancel();

      // Dispose any stale outgoing player
      if (_outgoingPlayer != null) {
        final stale = _outgoingPlayer!;
        _outgoingPlayer = null;
        unawaited(stale.stop().then((_) => stale.dispose()));
      }

      final outgoing = player;
      final incoming = _createConfiguredPlayer(attachFx: false);
      try {
        await _setSourceOnPlayer(incoming, track, stream);
      } catch (e) {
        unawaited(incoming.dispose());
        rethrow;
      }
      await incoming.setVolume(0.0);

      _outgoingPlayer = outgoing;
      player = incoming;
      _attachPlayerListeners(incoming);

      final realDur = incoming.duration;
      if (realDur != null && mediaItem.value != null) {
        mediaItem.add(mediaItem.value!.copyWith(duration: realDur));
      }

      unawaited(incoming.play().catchError((Object e) {
        debugPrint('[SpohrdzPlayer] incoming.play error: $e');
      }));
      // Overlap fade-out of outgoing track and fade-in of incoming track simultaneously
      unawaited(
        _rampVolumeFor(outgoing, outgoing.volume, 0.0, cfMs).then((_) async {
          try {
            await outgoing.stop();
            await outgoing.dispose();
          } catch (_) {}
          if (identical(_outgoingPlayer, outgoing)) {
            _outgoingPlayer = null;
          }
        }),
      );
      await _rampVolumeFor(incoming, 0.0, 1.0, cfMs);
      return;
    }

    // Standard switch (manual tap / skip): clean fade-out then fade-in
    if (_outgoingPlayer != null) {
      final stale = _outgoingPlayer!;
      _outgoingPlayer = null;
      unawaited(stale.stop().then((_) => stale.dispose()));
    }

    if (player.playing && fadeDurationMs > 0) {
      await _rampVolume(player.volume, 0.0, (fadeDurationMs * 0.55).round());
    }

    try {
      await _setSourceOnPlayer(player, track, stream);
    } catch (e) {
      if (_isAudioFxNativeError(e)) {
        _recoverPlayerWithoutFx();
        await _setSourceOnPlayer(player, track, stream);
      } else {
        rethrow;
      }
    }

    final realDur = player.duration;
    if (realDur != null && mediaItem.value != null) {
      mediaItem.add(mediaItem.value!.copyWith(duration: realDur));
    }

    if (fadeDurationMs > 0) {
      await player.setVolume(0.0);
      unawaited(player.play().catchError((Object e) {
        debugPrint('[SpohrdzPlayer] player.play error: $e');
      }));
      await _rampVolume(0.0, 1.0, fadeDurationMs);
    } else {
      await player.setVolume(1.0);
      await player.play();
    }
  }

  @override
  Future<void> play() async {
    _broadcastState();
    if (fadeDurationMs > 0) {
      await player.setVolume(0.0);
      unawaited(player.play());
      await _rampVolume(0.0, 1.0, (fadeDurationMs * 0.6).round());
    } else {
      await player.setVolume(1.0);
      await player.play();
    }
    _broadcastState();
  }

  @override
  Future<void> pause() async {
    _broadcastState();
    if (fadeDurationMs > 0 && player.playing) {
      await _rampVolume(player.volume, 0.0, (fadeDurationMs * 0.45).round());
    }
    await player.pause();
    await player.setVolume(1.0);
    _broadcastState();
  }

  @override
  Future<void> seek(Duration position) => player.seek(position);

  @override
  Future<void> stop() async {
    if (_outgoingPlayer != null) {
      final stale = _outgoingPlayer!;
      _outgoingPlayer = null;
      try {
        await stale.stop();
        await stale.dispose();
      } catch (_) {}
    }
    await player.stop();
    await super.stop();
  }

  @override
  Future<void> onTaskRemoved() async {
    await stop();
    await super.onTaskRemoved();
  }

  @override
  Future<void> skipToNext() async {
    if (onSkipNextCallback != null) {
      await onSkipNextCallback!();
    }
  }

  @override
  Future<void> skipToPrevious() async {
    if (onSkipPreviousCallback != null) {
      await onSkipPreviousCallback!();
    }
  }
}

class PlayerController extends ChangeNotifier {
  final SpohrdzAudioHandler audioHandler;
  final ThemeController themeController;

  List<Track> _queue = [];
  int _currentIndex = -1;
  bool _isLoadingTrack = false;
  bool _shuffle = false;
  bool _repeatOne = false;
  String? _errorMessage;
  String? _statusMessage;
  final Set<String> _downloadingIds = {};
  Track? _remoteTrackOverride;

  final ValueNotifier<Duration> positionNotifier = ValueNotifier(Duration.zero);
  final ValueNotifier<Duration> durationNotifier = ValueNotifier(Duration.zero);
  final ValueNotifier<int> librarySyncVersion = ValueNotifier(0);
  bool _isSyncingLibrary = false;
  bool get isSyncingLibrary => _isSyncingLibrary;
  bool _isPlaying = false;

  // Audio FX state
  bool _eqEnabled = false;
  String _eqPreset = 'Plano';
  double _loudnessGain = 0.0; // 0.0 .. 1.0 (0..10 dB)
  double _playbackSpeed = 1.0;
  bool _smartAutoplay = true;
  Timer? _sleepTimer;
  Timer? _sleepTickTimer;
  DateTime? _sleepEndTime;
  bool _stopAfterCurrentTrack = false;
  bool _isMuted = false;
  double _volume = 1.0;
  Timer? _cloudSyncDebounce;

  static const Map<String, List<double>> eqPresetsNormalized = {
    'Plano': [0.5, 0.5, 0.5, 0.5, 0.5],
    'Bass Boost': [0.85, 0.72, 0.50, 0.54, 0.58],
    'Vocal': [0.42, 0.54, 0.74, 0.72, 0.55],
    'Rock': [0.74, 0.58, 0.44, 0.66, 0.76],
    'Pop': [0.46, 0.64, 0.68, 0.60, 0.48],
    'Acústico': [0.60, 0.56, 0.62, 0.66, 0.58],
    'Noche': [0.66, 0.60, 0.48, 0.44, 0.38],
  };

  // Crossfade pre-resolution cache
  String? _preResolvedTrackId;
  StreamInfo? _preResolvedStream;
  bool _crossfadeTriggeredForCurrent = false;
  bool _preResolvingNext = false;

  PlayerController({
    required this.audioHandler,
    required this.themeController,
  }) {
    audioHandler.onSkipNextCallback = next;
    audioHandler.onSkipPreviousCallback = previous;
    audioHandler.onTrackCompletedCallback = _onTrackCompleted;
    _loadAudioFxPrefs();

    audioHandler.onPositionChanged = (p) {
      if ((p.inMilliseconds - positionNotifier.value.inMilliseconds).abs() >= 250 ||
          p == Duration.zero) {
        positionNotifier.value = p;
        _checkPredictivePreload(p);
        _checkCrossfadeTrigger(p);
      }
    };
    audioHandler.onDurationChanged = (d) {
      durationNotifier.value = d;
      _syncDiscordRpc();
    };
    audioHandler.onPlayingChanged = (playing) {
      if (_isPlaying != playing) {
        _isPlaying = playing;
        _syncDiscordRpc();
        _syncP2pState();
        notifyListeners();
      }
    };

    _setupP2pListeners();
    _setupCloudDeviceHeartbeat();
  }

  void _setupCloudDeviceHeartbeat() {
    SupabaseService.instance.startDeviceHeartbeat(
      getState: () => {
        'isPlaying': _isPlaying,
        'currentTrack': currentTrack?.toJson(),
        'positionMs': positionNotifier.value.inMilliseconds,
        'volume': _isMuted ? 0.0 : _volume,
        'queue': _queue.take(25).map((t) => t.toJson()).toList(),
      },
      onCommand: _handleCloudCommand,
    );
  }

  Future<void> _handleCloudCommand(Map<String, dynamic> cmd) async {
    final type = cmd['type']?.toString() ?? '';
    try {
      if (type == 'handoff_play') {
        final rawTrack = cmd['track'] as Map<String, dynamic>?;
        if (rawTrack == null) return;
        final track = Track.fromJson(rawTrack);
        final rawQueue = cmd['queue'] as List<dynamic>? ?? [];
        final q = rawQueue
            .whereType<Map<String, dynamic>>()
            .map(Track.fromJson)
            .toList();
        final posMs = (cmd['positionMs'] as num?)?.toInt() ?? 0;
        await playTrack(track, contextQueue: q.isNotEmpty ? q : [track]);
        if (posMs > 1200) {
          await Future.delayed(const Duration(milliseconds: 500));
          seekTo(Duration(milliseconds: posMs));
        }
        _statusMessage = 'Reproducción recibida desde tu otro dispositivo';
        notifyListeners();
      } else if (type == 'pause') {
        if (_isPlaying) await audioHandler.pause();
      } else if (type == 'play') {
        if (!_isPlaying) await audioHandler.play();
      } else if (type == 'next') {
        await next();
      } else if (type == 'prev') {
        await previous();
      } else if (type == 'seek') {
        final posMs = (cmd['positionMs'] as num?)?.toInt() ?? 0;
        seekTo(Duration(milliseconds: posMs));
      } else if (type == 'volume') {
        final vol = (cmd['volume'] as num?)?.toDouble() ?? 1.0;
        await setVolume(vol);
      }
    } catch (e) {
      debugPrint('[Cloud Handoff] Error handling command $type: $e');
    }
  }

  void _setupP2pListeners() {
    P2pSyncService.instance.onRemoteActionReceived = (action, data) {
      if (action == 'play') {
        if (!_isPlaying) audioHandler.play();
      } else if (action == 'pause') {
        if (_isPlaying) audioHandler.pause();
      } else if (action == 'next') {
        next();
      } else if (action == 'prev') {
        previous();
      } else if (action == 'seek') {
        if (data is num) {
          seekTo(Duration(milliseconds: data.toInt()));
        } else if (data is Map && data['pos'] != null) {
          seekTo(Duration(milliseconds: (data['pos'] as num).toInt()));
        }
      }
    };

    P2pSyncService.instance.onRemoteStateReceived = (state) {
      if (P2pSyncService.instance.isClient) {
        _handleRemoteStateAsClient(state);
      }
    };

    P2pSyncService.instance.onRequestLibraryExport = () async {
      _syncP2pState();
      final payload = await exportLibraryData();
      P2pSyncService.instance.sendLibraryData(payload);
    };

    P2pSyncService.instance.onLibraryDataReceived = (data) async {
      await importLibraryData(data);
    };
  }

  Future<void> syncLibraryNow() async {
    if (!P2pSyncService.instance.isConnected) return;
    _isSyncingLibrary = true;
    notifyListeners();
    try {
      final payload = await exportLibraryData();
      P2pSyncService.instance.sendLibraryData(payload);
      P2pSyncService.instance.requestLibrarySync();
    } catch (_) {
    } finally {
      _isSyncingLibrary = false;
      notifyListeners();
    }
  }

  Future<Map<String, dynamic>> exportLibraryData() async {
    try {
      final liked = RustEngine.instance.getLikedTracksSync();
      List<Track> recent = liked;
      try {
        final feed = await RustEngine.instance.getHomeFeed().timeout(const Duration(seconds: 5));
        if (feed.recent.isNotEmpty) {
          recent = feed.recent;
        }
      } catch (_) {}
      final pls = RustEngine.instance.listPlaylistsSync();
      final playlistsData = <Map<String, dynamic>>[];
      for (final p in pls) {
        final tracks = RustEngine.instance.getPlaylistTracksSync(p.id);
        playlistsData.add({
          'name': p.name,
          'description': p.description,
          'tracks': tracks.take(60).map((t) => t.toJson()).toList(),
        });
      }
      final searchHistory = await RustEngine.instance.getSearchHistory();
      final prefs = await SharedPreferences.getInstance();
      final onboardingDone = prefs.getBool('spohrdz_onboarding_done_v1') ?? true;

      return {
        'likedTracks': liked.take(150).map((t) => t.toJson()).toList(),
        'recentTracks': recent.take(50).map((t) => t.toJson()).toList(),
        'playlists': playlistsData,
        'searchHistory': searchHistory.take(20).toList(),
        'onboardingDone': onboardingDone,
        'queue': _queue.take(50).map((t) => t.toJson()).toList(),
        'currentTrack': currentTrack?.toJson(),
      };
    } catch (e) {
      debugPrint('[P2P Sync] Error exporting library: $e');
      return {};
    }
  }

  Future<void> importLibraryData(Map<String, dynamic> data) async {
    if (_isSyncingLibrary) return;
    _isSyncingLibrary = true;
    notifyListeners();
    try {
      debugPrint('[P2P Sync] Importing library data from peer...');

      // 1. Process recent tracks directly (instant, safe, 0 isolates)
      final rawRecent = data['recentTracks'] as List<dynamic>? ?? [];
      for (final r in rawRecent) {
        try {
          final t = Track.fromJson(r as Map<String, dynamic>);
          RustEngine.instance.recordPlaySync(t, 1.0);
        } catch (_) {}
      }

      // 2. Process liked tracks directly
      final rawLiked = data['likedTracks'] as List<dynamic>? ?? [];
      final localLiked = RustEngine.instance.getLikedTracksSync();
      final localLikedIds = localLiked.map((t) => t.id).toSet();
      for (final l in rawLiked) {
        try {
          final t = Track.fromJson(l as Map<String, dynamic>);
          if (!localLikedIds.contains(t.id)) {
            RustEngine.instance.toggleLikeSync(t);
          }
        } catch (_) {}
      }

      // 3. Process playlists directly
      final rawPlaylists = data['playlists'] as List<dynamic>? ?? [];
      final localPlaylists = RustEngine.instance.listPlaylistsSync();
      for (final p in rawPlaylists) {
        try {
          final map = p as Map<String, dynamic>;
          final name = map['name'] as String? ?? 'Playlist';
          final desc = map['description'] as String? ?? '';
          final rawTracks = map['tracks'] as List<dynamic>? ?? [];

          Playlist? targetPl = localPlaylists.firstWhere(
            (lp) => lp.name.toLowerCase() == name.toLowerCase(),
            orElse: () => const Playlist(id: -1, name: '', description: '', trackCount: 0, createdAt: 0),
          );

          int plId = targetPl.id;
          if (plId == -1) {
            final created = RustEngine.instance.createPlaylistSync(name, desc);
            plId = created.id;
          }

          final existingTracks = plId != -1 ? RustEngine.instance.getPlaylistTracksSync(plId) : <Track>[];
          final existingIds = existingTracks.map((t) => t.id).toSet();

          for (final tr in rawTracks) {
            final t = Track.fromJson(tr as Map<String, dynamic>);
            if (!existingIds.contains(t.id)) {
              RustEngine.instance.addToPlaylistSync(plId, t);
            }
          }
        } catch (_) {}
      }

      // 4. Onboarding state
      if (data['onboardingDone'] == true) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool('spohrdz_onboarding_done_v1', true);
      }

      // 5. If local queue is empty and remote has queue
      final rawQueue = data['queue'] as List<dynamic>? ?? [];
      if (_queue.isEmpty && rawQueue.isNotEmpty) {
        _queue = rawQueue.map((q) => Track.fromJson(q as Map<String, dynamic>)).toList();
        final rawCurr = data['currentTrack'] as Map<String, dynamic>?;
        if (rawCurr != null) {
          final ct = Track.fromJson(rawCurr);
          _currentIndex = _queue.indexWhere((t) => t.id == ct.id);
          if (_currentIndex < 0) _currentIndex = 0;
        } else {
          _currentIndex = 0;
        }
      }

      librarySyncVersion.value++;
      debugPrint('[P2P Sync] Library data imported successfully!');
    } catch (e) {
      debugPrint('[P2P Sync] Error importing library: $e');
    } finally {
      _isSyncingLibrary = false;
      notifyListeners();
    }
  }

  void _handleRemoteStateAsClient(Map<String, dynamic> state) async {
    final trackData = state['currentTrack'] as Map<String, dynamic>?;
    final isRemotePlaying = state['isPlaying'] as bool? ?? false;
    final posMs = state['positionMs'] as int? ?? 0;
    final durMs = state['durationMs'] as int? ?? 0;

    if (trackData != null) {
      final remoteTrack = Track(
        id: trackData['id'] ?? '',
        title: trackData['title'] ?? '',
        artist: trackData['artist'] ?? '',
        album: '',
        durationSec: trackData['durationSec'] ?? (durMs ~/ 1000),
        coverUrl: trackData['coverUrl'] ?? '',
      );

      if (P2pSyncService.instance.isListenAlong) {
        if (currentTrack?.id != remoteTrack.id) {
          await playTrack(remoteTrack);
        }
        if (isRemotePlaying && !_isPlaying) {
          audioHandler.play();
        } else if (!isRemotePlaying && _isPlaying) {
          audioHandler.pause();
        }
        final delta = (positionNotifier.value.inMilliseconds - posMs).abs();
        if (delta > 2000) {
          audioHandler.seek(Duration(milliseconds: posMs));
        }
      } else {
        _remoteTrackOverride = remoteTrack;
        _isPlaying = isRemotePlaying;
        positionNotifier.value = Duration(milliseconds: posMs);
        durationNotifier.value = Duration(milliseconds: durMs);
        notifyListeners();
      }
    }
  }

  void _checkPredictivePreload(Duration pos) {
    if (_repeatOne || !_isPlaying || _isLoadingTrack) return;
    final dur = durationNotifier.value;
    final totalSec = dur.inSeconds > 0 ? dur.inSeconds : (currentTrack?.durationSec ?? 0);
    if (totalSec < 15) return;

    final remainingSec = totalSec - pos.inSeconds;
    final progress = totalSec > 0 ? (pos.inSeconds / totalSec) : 0.0;

    // Trigger predictive preload when remaining time is <= 25 seconds OR song is > 65% played
    if ((remainingSec <= 25 || progress >= 0.65) && !_preResolvingNext) {
      _preResolveNextTrack();
    }
  }

  void _checkCrossfadeTrigger(Duration pos) {
    final cfSec = audioHandler.crossfadeSec;
    if (cfSec <= 0 || _repeatOne || !_isPlaying || _isLoadingTrack) return;
    final dur = durationNotifier.value;
    if (dur.inSeconds < cfSec + 6) return;

    final remainingSec = (dur.inMilliseconds - pos.inMilliseconds) / 1000.0;

    // Trigger true overlapping crossfade when reaching the crossfade window
    if (remainingSec <= cfSec && remainingSec > 0.4 && !_crossfadeTriggeredForCurrent) {
      _crossfadeTriggeredForCurrent = true;
      next(fromCompletion: true, useCrossfade: true);
    }
  }

  Future<void> _preResolveNextTrack() async {
    if (_queue.isEmpty) return;
    Track? candidate;
    if (_currentIndex + 1 < _queue.length) {
      candidate = _queue[_currentIndex + 1];
    } else if (_smartAutoplay && currentTrack != null) {
      try {
        final recs = await RustEngine.instance.getRecommendations(currentTrack, limit: 6);
        for (final r in recs) {
          if (!_queue.any((q) => q.id == r.id)) {
            _queue.add(r);
          }
        }
        if (_currentIndex + 1 < _queue.length) {
          candidate = _queue[_currentIndex + 1];
          notifyListeners();
        }
      } catch (_) {}
    }

    if (candidate == null) return;
    if (_preResolvedTrackId == candidate.id && _preResolvedStream != null) return;

    _preResolvingNext = true;
    try {
      final stream = await RustEngine.instance.resolveStream(candidate.id);
      _preResolvedTrackId = candidate.id;
      _preResolvedStream = stream;
      // Pre-warm audio cache silently in background for zero-latency start
      unawaited(RustEngine.instance.cacheAudio(candidate.id));
    } catch (_) {} finally {
      _preResolvingNext = false;
    }
  }

  List<Track> get queue => List.unmodifiable(_queue);
  int get currentIndex => _currentIndex;
  Track? get currentTrack =>
      _remoteTrackOverride ??
      ((_currentIndex >= 0 && _currentIndex < _queue.length) ? _queue[_currentIndex] : null);
  bool get isLoadingTrack => _isLoadingTrack;
  bool get isPlaying => _isPlaying;
  bool get shuffle => _shuffle;
  bool get repeatOne => _repeatOne;
  Duration get position => positionNotifier.value;
  Duration get duration => durationNotifier.value;
  String? get errorMessage => _errorMessage;
  String? get statusMessage => _statusMessage;
  bool isDownloading(String trackId) => _downloadingIds.contains(trackId);

  void clearError() {
    _errorMessage = null;
  }

  void clearStatus() {
    _statusMessage = null;
  }

  // Audio FX getters & setters
  bool get eqEnabled => _eqEnabled;
  String get eqPreset => _eqPreset;
  double get loudnessGain => _loudnessGain;
  int get fadeDurationMs => audioHandler.fadeDurationMs;
  int get crossfadeSec => audioHandler.crossfadeSec;
  double get playbackSpeed => _playbackSpeed;
  bool get smartAutoplay => _smartAutoplay;
  DateTime? get sleepEndTime => _sleepEndTime;
  bool get stopAfterCurrentTrack => _stopAfterCurrentTrack;
  bool get isMuted => _isMuted;
  double get volume => _isMuted ? 0.0 : _volume;
  Duration? get sleepTimerRemaining {
    if (_sleepEndTime == null) return null;
    final diff = _sleepEndTime!.difference(DateTime.now());
    return diff.isNegative ? Duration.zero : diff;
  }
  AndroidEqualizer get equalizer => audioHandler.equalizer;

  Future<void> _loadAudioFxPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    audioHandler.fadeDurationMs = prefs.getInt('fx_fade_ms') ?? 1200;
    audioHandler.crossfadeSec = prefs.getInt('fx_crossfade_sec') ?? 4;
    _eqEnabled = prefs.getBool('fx_eq_enabled') ?? false;
    _eqPreset = prefs.getString('fx_eq_preset') ?? 'Plano';
    _loudnessGain = prefs.getDouble('fx_loudness') ?? 0.0;
    _smartAutoplay = prefs.getBool('player_smart_autoplay') ?? true;

    try {
      await audioHandler.equalizer.setEnabled(_eqEnabled);
      await audioHandler.loudnessEnhancer.setEnabled(_loudnessGain > 0.01);
      await audioHandler.loudnessEnhancer.setTargetGain(_loudnessGain);
    } catch (_) {}
    notifyListeners();
  }

  Future<void> setCrossfadeSec(int sec) async {
    audioHandler.crossfadeSec = sec.clamp(0, 12);
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('fx_crossfade_sec', audioHandler.crossfadeSec);
  }

  Future<void> setFadeDurationMs(int ms) async {
    audioHandler.fadeDurationMs = ms.clamp(0, 5000);
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('fx_fade_ms', audioHandler.fadeDurationMs);
  }

  Future<void> setEqEnabled(bool enabled) async {
    _eqEnabled = enabled;
    try {
      await audioHandler.equalizer.setEnabled(enabled);
    } catch (_) {}
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('fx_eq_enabled', enabled);
  }

  Future<void> applyEqPreset(String presetName) async {
    final curve = eqPresetsNormalized[presetName];
    if (curve == null) return;
    _eqPreset = presetName;
    if (!_eqEnabled && presetName != 'Plano') {
      _eqEnabled = true;
      try {
        await audioHandler.equalizer.setEnabled(true);
      } catch (_) {}
    }
    try {
      final params = await audioHandler.equalizer.parameters;
      final minDb = params.minDecibels;
      final maxDb = params.maxDecibels;
      final bands = params.bands;
      for (int i = 0; i < bands.length; i++) {
        final normIdx = ((i / (bands.length - 1).clamp(1, 99)) * (curve.length - 1))
            .round()
            .clamp(0, curve.length - 1);
        final gain = minDb + (maxDb - minDb) * curve[normIdx];
        await bands[i].setGain(gain);
      }
    } catch (_) {}
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('fx_eq_preset', presetName);
    await prefs.setBool('fx_eq_enabled', _eqEnabled);
  }

  Future<void> setLoudnessGain(double gain) async {
    _loudnessGain = gain.clamp(0.0, 1.0);
    try {
      await audioHandler.loudnessEnhancer.setEnabled(_loudnessGain > 0.01);
      await audioHandler.loudnessEnhancer.setTargetGain(_loudnessGain);
    } catch (_) {}
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('fx_loudness', _loudnessGain);
  }

  Future<void> setPlaybackSpeed(double speed) async {
    _playbackSpeed = speed.clamp(0.75, 1.5);
    audioHandler._currentSpeed = _playbackSpeed;
    try {
      await audioHandler.player.setSpeed(_playbackSpeed);
    } catch (_) {}
    notifyListeners();
  }

  Future<void> setSmartAutoplay(bool enabled) async {
    _smartAutoplay = enabled;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('player_smart_autoplay', enabled);
    if (enabled) {
      _prefetchRadioIfNeeded();
    }
  }

  Future<void> toggleSmartAutoplay() async {
    await setSmartAutoplay(!_smartAutoplay);
  }

  void setSleepTimer(int? minutes) {
    _sleepTimer?.cancel();
    _sleepTickTimer?.cancel();
    _stopAfterCurrentTrack = false;
    if (minutes == null || minutes <= 0) {
      _sleepEndTime = null;
      notifyListeners();
      return;
    }
    _sleepEndTime = DateTime.now().add(Duration(minutes: minutes));
    _sleepTickTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_sleepEndTime != null) notifyListeners();
    });
    _sleepTimer = Timer(Duration(minutes: minutes), () async {
      _sleepEndTime = null;
      _sleepTickTimer?.cancel();
      try {
        await audioHandler.player.setVolume(0.35);
        await Future.delayed(const Duration(milliseconds: 900));
        await audioHandler.pause();
        await audioHandler.player.setVolume(_isMuted ? 0.0 : 1.0);
      } catch (_) {
        await audioHandler.pause();
      }
      notifyListeners();
    });
    notifyListeners();
  }

  void setStopAfterCurrentTrack(bool value) {
    _sleepTimer?.cancel();
    _sleepTickTimer?.cancel();
    _sleepEndTime = null;
    _stopAfterCurrentTrack = value;
    notifyListeners();
  }

  void cancelSleepTimer() {
    _sleepTimer?.cancel();
    _sleepTickTimer?.cancel();
    _sleepEndTime = null;
    _stopAfterCurrentTrack = false;
    notifyListeners();
  }

  Future<void> toggleMute() async {
    _isMuted = !_isMuted;
    try {
      await audioHandler.player.setVolume(_isMuted ? 0.0 : _volume);
    } catch (_) {}
    notifyListeners();
  }

  Future<void> setVolume(double v) async {
    _volume = v.clamp(0.0, 1.0);
    _isMuted = _volume <= 0.001;
    try {
      await audioHandler.player.setVolume(_volume);
    } catch (_) {}
    notifyListeners();
  }

  Future<void> transferPlaybackToDevice(CloudDevice target) async {
    final track = currentTrack;
    if (track == null) return;
    final posMs = positionNotifier.value.inMilliseconds;
    final queueJson = _queue.take(25).map((t) => t.toJson()).toList();
    if (_isPlaying) {
      await audioHandler.pause();
    }
    await SupabaseService.instance.sendDeviceCommand(target.id, {
      'type': 'handoff_play',
      'track': track.toJson(),
      'positionMs': posMs,
      'queue': queueJson,
      'isPlaying': true,
    });
    _statusMessage = 'Reproducción enviada a ${target.deviceName}';
    notifyListeners();
  }

  Future<void> pullPlaybackFromDevice(CloudDevice source) async {
    final track = source.currentTrack;
    if (track == null) return;
    await SupabaseService.instance.sendDeviceCommand(source.id, {'type': 'pause'});
    await playTrack(
      track,
      contextQueue: source.queue.isNotEmpty ? source.queue : [track],
    );
    if (source.positionMs > 1200) {
      await Future.delayed(const Duration(milliseconds: 500));
      seekTo(Duration(milliseconds: source.positionMs));
    }
    _statusMessage = 'Continuando desde ${source.deviceName}';
    notifyListeners();
  }

  void playNext(Track track) {
    if (_queue.isEmpty || _currentIndex < 0) {
      playTrack(track);
      return;
    }
    final insertAt = (_currentIndex + 1).clamp(0, _queue.length);
    _queue.insert(insertAt, track);
    _statusMessage = '"${track.title}" sonará a continuación';
    notifyListeners();
  }

  void reorderQueue(int oldIndex, int newIndex) {
    if (oldIndex < 0 || oldIndex >= _queue.length) return;
    if (newIndex < 0 || newIndex >= _queue.length) return;
    final moved = _queue.removeAt(oldIndex);
    _queue.insert(newIndex, moved);
    if (_currentIndex == oldIndex) {
      _currentIndex = newIndex;
    } else if (oldIndex < _currentIndex && newIndex >= _currentIndex) {
      _currentIndex--;
    } else if (oldIndex > _currentIndex && newIndex <= _currentIndex) {
      _currentIndex++;
    }
    notifyListeners();
  }

  void removeFromQueue(int index) {
    if (index < 0 || index >= _queue.length || index == _currentIndex) return;
    _queue.removeAt(index);
    if (index < _currentIndex) {
      _currentIndex--;
    }
    notifyListeners();
  }

  Future<void> playAtIndex(int index) async {
    if (index < 0 || index >= _queue.length) return;
    await _recordCurrentProgress();
    _currentIndex = index;
    await _loadAndPlayCurrent();
  }

  Future<void> syncWithCloud() async {
    if (!SupabaseService.instance.isLoggedIn) return;
    await SupabaseService.instance.syncLibraryWithCloud(
      exportLocal: exportLibraryData,
      importToLocal: importLibraryData,
    );
  }

  void scheduleCloudSync() {
    if (!SupabaseService.instance.isLoggedIn) return;
    _cloudSyncDebounce?.cancel();
    _cloudSyncDebounce = Timer(const Duration(seconds: 6), () {
      unawaited(syncWithCloud());
    });
  }

  Future<void> resumeFromCloudSnapshot(CloudPlaybackSnapshot snap) async {
    await playTrack(
      snap.track,
      contextQueue: snap.queue.isNotEmpty ? snap.queue : [snap.track],
    );
    if (snap.positionMs > 1500) {
      await Future.delayed(const Duration(milliseconds: 600));
      seekTo(Duration(milliseconds: snap.positionMs));
    }
  }

  Future<void> playTrack(Track track, {List<Track>? contextQueue}) async {
    await _recordCurrentProgress();

    if (contextQueue != null && contextQueue.isNotEmpty) {
      _queue = List<Track>.from(contextQueue);
      final idx = _queue.indexWhere((t) => t.id == track.id);
      if (idx >= 0) {
        _currentIndex = idx;
      } else {
        _queue.insert(0, track);
        _currentIndex = 0;
      }
    } else {
      _queue = [track];
      _currentIndex = 0;
    }

    await _loadAndPlayCurrent();
    _prefetchRadioIfNeeded();
  }

  Future<void> startRadio(Track seed) async {
    await playTrack(seed);
    try {
      final recs = await RustEngine.instance.getRecommendations(seed, limit: 12);
      for (final r in recs) {
        if (!_queue.any((q) => q.id == r.id)) {
          _queue.add(r);
        }
      }
      notifyListeners();
    } catch (_) {}
  }

  void _syncQueueToAudioHandler() {
    final items = _queue.map((t) {
      Uri? artUri;
      if (t.localCoverPath != null && File(t.localCoverPath!).existsSync()) {
        artUri = Uri.file(t.localCoverPath!);
      } else if (t.coverUrl.isNotEmpty) {
        artUri = Uri.tryParse(t.coverUrl);
      }
      return MediaItem(
        id: t.id,
        title: t.title,
        artist: t.artist,
        album: t.album.isNotEmpty ? t.album : t.primaryGenre,
        duration: t.durationSec > 0 ? Duration(seconds: t.durationSec) : null,
        artUri: artUri,
      );
    }).toList();
    audioHandler.queue.add(items);
  }

  Future<void> addToQueue(Track track) async {
    if (_queue.isEmpty) {
      await playTrack(track);
      return;
    }
    _queue.add(track);
    _syncQueueToAudioHandler();
    notifyListeners();
  }

  Future<void> _loadAndPlayCurrent({bool useCrossfade = false}) async {
    final track = currentTrack;
    if (track == null) return;

    _isLoadingTrack = true;
    _errorMessage = null;
    _crossfadeTriggeredForCurrent = false;
    positionNotifier.value = Duration.zero;
    durationNotifier.value = Duration(seconds: track.durationSec);
    _syncQueueToAudioHandler();
    notifyListeners();

    try {
      StreamInfo stream;
      if (_preResolvedTrackId == track.id && _preResolvedStream != null) {
        stream = _preResolvedStream!;
        _preResolvedTrackId = null;
        _preResolvedStream = null;
      } else {
        stream = await RustEngine.instance.resolveStream(track.id);
      }
      await audioHandler.playSource(track: track, stream: stream, crossfade: useCrossfade);
      _syncDiscordRpc();
      _syncP2pState();
      // Extract cover palette AFTER playback starts so audio never waits for image decoding
      Future.delayed(const Duration(milliseconds: 300), () {
        if (currentTrack?.id == track.id) {
          _updatePaletteForTrack(track);
        }
      });
    } catch (e) {
      debugPrint('[SpohrdzPlayer] _loadAndPlayCurrent error for ${track.id}: $e');
      final shortErr = e.toString().replaceAll('Exception: ', '');
      _errorMessage = 'No se pudo reproducir "${track.title}": $shortErr';
    } finally {
      _isLoadingTrack = false;
      notifyListeners();
    }
  }

  Future<void> _updatePaletteForTrack(Track track) async {
    try {
      final pal = await RustEngine.instance.extractPalette(track.coverUrl, track.localCoverPath);
      themeController.applyDynamicPalette(pal);
    } catch (_) {}
  }

  Future<void> _recordCurrentProgress() async {
    final curr = currentTrack;
    if (curr == null) return;
    final dur = durationNotifier.value;
    final pos = positionNotifier.value;
    final totalMs = dur.inMilliseconds > 0
        ? dur.inMilliseconds
        : (curr.durationSec * 1000);
    if (totalMs <= 0) return;
    final ratio = (pos.inMilliseconds / totalMs).clamp(0.0, 1.0);
    if (pos.inSeconds >= 3) {
      try {
        await RustEngine.instance.recordPlay(curr, ratio);
      } catch (_) {}
    }
  }

  Future<void> _onTrackCompleted() async {
    // Ignore completion events if a crossfade or track load is already advancing the queue
    if (_crossfadeTriggeredForCurrent || _isLoadingTrack) return;

    final curr = currentTrack;
    if (curr != null) {
      try {
        await RustEngine.instance.recordPlay(curr, 1.0);
      } catch (_) {}
    }

    if (_stopAfterCurrentTrack) {
      _stopAfterCurrentTrack = false;
      await audioHandler.pause();
      notifyListeners();
      return;
    }

    if (_repeatOne) {
      await audioHandler.seek(Duration.zero);
      await audioHandler.play();
      return;
    }

    await next(fromCompletion: true);
  }

  Future<void> next({bool fromCompletion = false, bool useCrossfade = false}) async {
    if (P2pSyncService.instance.isClient && !P2pSyncService.instance.isListenAlong) {
      P2pSyncService.instance.sendAction('next');
      return;
    }
    if (_isLoadingTrack) return;
    if (!fromCompletion) {
      await _recordCurrentProgress();
    }
    if (_queue.isEmpty) return;

    if (_shuffle && _queue.length > 1) {
      final candidates = List<int>.generate(_queue.length, (i) => i)
        ..remove(_currentIndex);
      candidates.shuffle();
      _currentIndex = candidates.first;
    } else if (_currentIndex + 1 < _queue.length) {
      _currentIndex++;
    } else {
      // Autoplay recommendations when reaching the end of the queue
      if (!_smartAutoplay) {
        audioHandler.pause();
        return;
      }
      final curr = currentTrack;
      try {
        final recs = await RustEngine.instance.getRecommendations(curr, limit: 8);
        if (recs.isNotEmpty) {
          _queue.addAll(recs);
          _currentIndex++;
        } else {
          return;
        }
      } catch (_) {
        return;
      }
    }

    await _loadAndPlayCurrent(useCrossfade: useCrossfade);
    _prefetchRadioIfNeeded();
  }

  Future<void> previous() async {
    if (P2pSyncService.instance.isClient && !P2pSyncService.instance.isListenAlong) {
      P2pSyncService.instance.sendAction('prev');
      return;
    }
    if (positionNotifier.value.inSeconds > 4) {
      await audioHandler.seek(Duration.zero);
      return;
    }
    await _recordCurrentProgress();
    if (_currentIndex > 0) {
      _currentIndex--;
      await _loadAndPlayCurrent();
    } else {
      await audioHandler.seek(Duration.zero);
    }
  }

  void togglePlayPause() {
    if (P2pSyncService.instance.isClient && !P2pSyncService.instance.isListenAlong) {
      P2pSyncService.instance.sendAction(_isPlaying ? 'pause' : 'play');
      return;
    }
    if (_isPlaying) {
      audioHandler.pause();
    } else {
      audioHandler.play();
    }
    _syncP2pState();
  }

  void seekTo(Duration d) {
    if (P2pSyncService.instance.isClient && !P2pSyncService.instance.isListenAlong) {
      P2pSyncService.instance.sendAction('seek', {'pos': d.inMilliseconds});
      return;
    }
    audioHandler.seek(d);
    positionNotifier.value = d;
    _syncDiscordRpc();
    _syncP2pState();
  }

  void _syncP2pState() {
    if (P2pSyncService.instance.isConnected) {
      P2pSyncService.instance.broadcastState(
        currentTrack: currentTrack,
        isPlaying: _isPlaying,
        position: positionNotifier.value,
        duration: durationNotifier.value,
        queue: _queue,
        currentIndex: _currentIndex,
      );
    }
    if (SupabaseService.instance.isLoggedIn) {
      unawaited(SupabaseService.instance.pushPlaybackPresence(
        track: currentTrack,
        isPlaying: _isPlaying,
        positionMs: positionNotifier.value.inMilliseconds,
        queue: _queue,
      ));
    }
  }

  void _syncDiscordRpc() {
    if (Platform.isWindows) {
      final track = currentTrack;
      if (track != null) {
        final effectiveDuration = durationNotifier.value.inSeconds > 0
            ? durationNotifier.value
            : Duration(seconds: track.durationSec);
        DiscordRpcService.instance.updateActivity(
          title: track.title,
          artist: track.artist,
          position: positionNotifier.value,
          duration: effectiveDuration,
          isPlaying: _isPlaying,
          artworkUrl: track.coverUrl,
        );
      } else {
        DiscordRpcService.instance.clearActivity();
      }
    }
  }

  void toggleShuffle() {
    _shuffle = !_shuffle;
    notifyListeners();
  }

  void toggleRepeatOne() {
    _repeatOne = !_repeatOne;
    notifyListeners();
  }

  Future<bool> toggleLike(Track track) async {
    final liked = await RustEngine.instance.toggleLike(track);
    for (int i = 0; i < _queue.length; i++) {
      if (_queue[i].id == track.id) {
        _queue[i] = _queue[i].copyWith(isLiked: liked);
      }
    }
    notifyListeners();
    scheduleCloudSync();
    return liked;
  }

  Future<Track?> downloadOffline(Track track) async {
    if (_downloadingIds.contains(track.id)) return null;
    _downloadingIds.add(track.id);
    _errorMessage = null;
    notifyListeners();
    try {
      final updated = await RustEngine.instance.downloadTrack(track);
      for (int i = 0; i < _queue.length; i++) {
        if (_queue[i].id == track.id) {
          _queue[i] = updated;
        }
      }
      _statusMessage = '"${track.title}" guardada en Biblioteca -> Offline';
      return updated;
    } catch (e) {
      final shortErr = e.toString().replaceAll('Exception: ', '');
      _errorMessage = 'No se pudo descargar "${track.title}": $shortErr';
      return null;
    } finally {
      _downloadingIds.remove(track.id);
      notifyListeners();
    }
  }

  Future<void> deleteOffline(String trackId) async {
    await RustEngine.instance.deleteDownload(trackId);
    for (int i = 0; i < _queue.length; i++) {
      if (_queue[i].id == trackId) {
        _queue[i] = _queue[i].copyWith(clearAudioPath: true);
      }
    }
    notifyListeners();
  }

  Future<void> _prefetchRadioIfNeeded() async {
    if (!_smartAutoplay) return;
    if (_queue.length - _currentIndex <= 2 && currentTrack != null) {
      try {
        final recs = await RustEngine.instance.getRecommendations(currentTrack, limit: 6);
        for (final r in recs) {
          if (!_queue.any((q) => q.id == r.id)) {
            _queue.add(r);
          }
        }
        notifyListeners();
      } catch (_) {}
    }
  }
}
