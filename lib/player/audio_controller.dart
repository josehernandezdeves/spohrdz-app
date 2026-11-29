import 'dart:async';
import 'dart:io';
import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/rust_bridge.dart';
import '../models/models.dart';
import '../theme/theme_controller.dart';

class SpohrdzAudioHandler extends BaseAudioHandler with SeekHandler {
  final AndroidEqualizer equalizer = AndroidEqualizer();
  final AndroidLoudnessEnhancer loudnessEnhancer = AndroidLoudnessEnhancer();
  late final AudioPlayer player;

  int fadeDurationMs = 1200;
  bool _fading = false;

  Future<void> Function()? onSkipNextCallback;
  Future<void> Function()? onSkipPreviousCallback;
  Future<void> Function()? onTrackCompletedCallback;

  SpohrdzAudioHandler() {
    player = AudioPlayer(
      audioPipeline: AudioPipeline(
        androidAudioEffects: [equalizer, loudnessEnhancer],
      ),
    );
    _initSession();
    player.playbackEventStream.map(_transformEvent).pipe(playbackState);
    player.processingStateStream.listen((state) {
      if (state == ProcessingState.completed) {
        onTrackCompletedCallback?.call();
      }
    });
  }

  Future<void> _rampVolume(double from, double to, int durationMs) async {
    if (durationMs <= 50) {
      await player.setVolume(to);
      return;
    }
    _fading = true;
    const steps = 12;
    final stepDelay = Duration(milliseconds: (durationMs / steps).round().clamp(12, 120));
    for (int i = 0; i <= steps; i++) {
      if (!_fading) break;
      final t = i / steps;
      // Smooth ease-in-out curve
      final eased = t * t * (3 - 2 * t);
      await player.setVolume((from + (to - from) * eased).clamp(0.0, 1.0));
      if (i < steps) await Future.delayed(stepDelay);
    }
    _fading = false;
  }

  Future<void> _initSession() async {
    final session = await AudioSession.instance;
    await session.configure(const AudioSessionConfiguration.music());
  }

  PlaybackState _transformEvent(PlaybackEvent event) {
    return PlaybackState(
      controls: [
        MediaControl.skipToPrevious,
        if (player.playing) MediaControl.pause else MediaControl.play,
        MediaControl.skipToNext,
      ],
      systemActions: const {
        MediaAction.seek,
        MediaAction.seekForward,
        MediaAction.seekBackward,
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
      queueIndex: event.currentIndex,
    );
  }

  Future<void> playSource({
    required Track track,
    required StreamInfo stream,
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

    // Fade out current track smoothly before switching
    if (player.playing && fadeDurationMs > 0) {
      await _rampVolume(player.volume, 0.0, (fadeDurationMs * 0.55).round());
    }

    if (stream.isLocal) {
      await player.setAudioSource(AudioSource.file(stream.url));
    } else {
      bool loaded = false;
      try {
        await player.setAudioSource(AudioSource.uri(Uri.parse(stream.url)));
        loaded = true;
      } catch (_) {
        try {
          await player.setAudioSource(
            AudioSource.uri(Uri.parse(stream.url), headers: stream.headers),
          );
          loaded = true;
        } catch (_) {}
      }

      if (!loaded) {
        final cachedPath = await RustEngine.instance.cacheAudio(track.id);
        await player.setAudioSource(AudioSource.file(cachedPath));
      }
    }

    final realDur = player.duration;
    if (realDur != null && mediaItem.value != null) {
      mediaItem.add(mediaItem.value!.copyWith(duration: realDur));
    }

    if (fadeDurationMs > 0) {
      await player.setVolume(0.0);
      unawaited(player.play());
      await _rampVolume(0.0, 1.0, fadeDurationMs);
    } else {
      await player.setVolume(1.0);
      await player.play();
    }
  }

  @override
  Future<void> play() async {
    if (fadeDurationMs > 0) {
      await player.setVolume(0.0);
      unawaited(player.play());
      await _rampVolume(0.0, 1.0, (fadeDurationMs * 0.6).round());
    } else {
      await player.setVolume(1.0);
      await player.play();
    }
  }

  @override
  Future<void> pause() async {
    if (fadeDurationMs > 0 && player.playing) {
      await _rampVolume(player.volume, 0.0, (fadeDurationMs * 0.45).round());
    }
    await player.pause();
    await player.setVolume(1.0);
  }

  @override
  Future<void> seek(Duration position) => player.seek(position);

  @override
  Future<void> stop() async {
    await player.stop();
    await super.stop();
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
  final Set<String> _downloadingIds = {};

  final ValueNotifier<Duration> positionNotifier = ValueNotifier(Duration.zero);
  final ValueNotifier<Duration> durationNotifier = ValueNotifier(Duration.zero);
  bool _isPlaying = false;

  // Audio FX state
  bool _eqEnabled = false;
  String _eqPreset = 'Plano';
  double _loudnessGain = 0.0; // 0.0 .. 1.0 (0..10 dB)
  double _playbackSpeed = 1.0;
  Timer? _sleepTimer;
  DateTime? _sleepEndTime;

  static const Map<String, List<double>> eqPresetsNormalized = {
    'Plano': [0.5, 0.5, 0.5, 0.5, 0.5],
    'Bass Boost': [0.85, 0.72, 0.50, 0.54, 0.58],
    'Vocal': [0.42, 0.54, 0.74, 0.72, 0.55],
    'Rock': [0.74, 0.58, 0.44, 0.66, 0.76],
    'Pop': [0.46, 0.64, 0.68, 0.60, 0.48],
    'Acústico': [0.60, 0.56, 0.62, 0.66, 0.58],
    'Noche': [0.66, 0.60, 0.48, 0.44, 0.38],
  };

  PlayerController({
    required this.audioHandler,
    required this.themeController,
  }) {
    audioHandler.onSkipNextCallback = next;
    audioHandler.onSkipPreviousCallback = previous;
    audioHandler.onTrackCompletedCallback = _onTrackCompleted;
    _loadAudioFxPrefs();

    audioHandler.player.positionStream.listen((p) {
      // Only update lightweight ValueNotifier so the whole UI never rebuilds every 200ms
      if ((p.inMilliseconds - positionNotifier.value.inMilliseconds).abs() >= 250 ||
          p == Duration.zero) {
        positionNotifier.value = p;
      }
    });
    audioHandler.player.durationStream.listen((d) {
      if (d != null) {
        durationNotifier.value = d;
      }
    });
    audioHandler.player.playingStream.listen((playing) {
      if (_isPlaying != playing) {
        _isPlaying = playing;
        notifyListeners();
      }
    });
  }

  List<Track> get queue => List.unmodifiable(_queue);
  int get currentIndex => _currentIndex;
  Track? get currentTrack =>
      (_currentIndex >= 0 && _currentIndex < _queue.length) ? _queue[_currentIndex] : null;
  bool get isLoadingTrack => _isLoadingTrack;
  bool get isPlaying => _isPlaying;
  bool get shuffle => _shuffle;
  bool get repeatOne => _repeatOne;
  Duration get position => positionNotifier.value;
  Duration get duration => durationNotifier.value;
  String? get errorMessage => _errorMessage;
  bool isDownloading(String trackId) => _downloadingIds.contains(trackId);

  void clearError() {
    _errorMessage = null;
  }

  // Audio FX getters & setters
  bool get eqEnabled => _eqEnabled;
  String get eqPreset => _eqPreset;
  double get loudnessGain => _loudnessGain;
  int get fadeDurationMs => audioHandler.fadeDurationMs;
  double get playbackSpeed => _playbackSpeed;
  DateTime? get sleepEndTime => _sleepEndTime;
  AndroidEqualizer get equalizer => audioHandler.equalizer;

  Future<void> _loadAudioFxPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    audioHandler.fadeDurationMs = prefs.getInt('fx_fade_ms') ?? 1200;
    _eqEnabled = prefs.getBool('fx_eq_enabled') ?? false;
    _eqPreset = prefs.getString('fx_eq_preset') ?? 'Plano';
    _loudnessGain = prefs.getDouble('fx_loudness') ?? 0.0;

    try {
      await audioHandler.equalizer.setEnabled(_eqEnabled);
      await audioHandler.loudnessEnhancer.setEnabled(_loudnessGain > 0.01);
      await audioHandler.loudnessEnhancer.setTargetGain(_loudnessGain);
    } catch (_) {}
    notifyListeners();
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
    try {
      await audioHandler.player.setSpeed(_playbackSpeed);
    } catch (_) {}
    notifyListeners();
  }

  void setSleepTimer(int? minutes) {
    _sleepTimer?.cancel();
    if (minutes == null || minutes <= 0) {
      _sleepEndTime = null;
      notifyListeners();
      return;
    }
    _sleepEndTime = DateTime.now().add(Duration(minutes: minutes));
    _sleepTimer = Timer(Duration(minutes: minutes), () {
      _sleepEndTime = null;
      audioHandler.pause();
      notifyListeners();
    });
    notifyListeners();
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

  Future<void> addToQueue(Track track) async {
    if (_queue.isEmpty) {
      await playTrack(track);
      return;
    }
    _queue.add(track);
    notifyListeners();
  }

  Future<void> _loadAndPlayCurrent() async {
    final track = currentTrack;
    if (track == null) return;

    _isLoadingTrack = true;
    _errorMessage = null;
    positionNotifier.value = Duration.zero;
    durationNotifier.value = Duration(seconds: track.durationSec);
    notifyListeners();

    try {
      final stream = await RustEngine.instance.resolveStream(track.id);
      await audioHandler.playSource(track: track, stream: stream);
      // Extract cover palette AFTER playback starts so audio never waits for image decoding
      Future.delayed(const Duration(milliseconds: 300), () {
        if (currentTrack?.id == track.id) {
          _updatePaletteForTrack(track);
        }
      });
    } catch (e) {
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
    final curr = currentTrack;
    if (curr != null) {
      try {
        await RustEngine.instance.recordPlay(curr, 1.0);
      } catch (_) {}
    }

    if (_repeatOne) {
      await audioHandler.seek(Duration.zero);
      await audioHandler.play();
      return;
    }

    await next(fromCompletion: true);
  }

  Future<void> next({bool fromCompletion = false}) async {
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

    await _loadAndPlayCurrent();
    _prefetchRadioIfNeeded();
  }

  Future<void> previous() async {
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
    if (_isPlaying) {
      audioHandler.pause();
    } else {
      audioHandler.play();
    }
  }

  void seekTo(Duration d) {
    audioHandler.seek(d);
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
    return liked;
  }

  Future<Track?> downloadOffline(Track track) async {
    if (_downloadingIds.contains(track.id)) return null;
    _downloadingIds.add(track.id);
    notifyListeners();
    try {
      final updated = await RustEngine.instance.downloadTrack(track);
      for (int i = 0; i < _queue.length; i++) {
        if (_queue[i].id == track.id) {
          _queue[i] = updated;
        }
      }
      return updated;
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
