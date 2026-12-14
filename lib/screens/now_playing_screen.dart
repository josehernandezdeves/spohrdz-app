import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:video_player/video_player.dart';

import '../core/rust_bridge.dart';
import '../models/models.dart';
import '../player/audio_controller.dart';
import '../services/lyrics_service.dart';
import '../theme/theme_controller.dart';
import '../widgets/audio_fx_sheet.dart';
import '../widgets/devices_handoff_sheet.dart';
import '../widgets/glass_widgets.dart';
import '../widgets/queue_sheet.dart';
import '../widgets/sleep_timer_sheet.dart';
import 'artist_profile_screen.dart';

class NowPlayingScreen extends StatefulWidget {
  final ThemeController theme;
  final PlayerController player;
  final void Function(Track track) onOpenTrackMenu;

  const NowPlayingScreen({
    super.key,
    required this.theme,
    required this.player,
    required this.onOpenTrackMenu,
  });

  @override
  State<NowPlayingScreen> createState() => _NowPlayingScreenState();
}

class _NowPlayingScreenState extends State<NowPlayingScreen>
    with WidgetsBindingObserver {
  bool _showLyrics = false;
  LyricsData? _lyrics;
  bool _loadingLyrics = false;
  String? _loadedLyricsTrackId;
  final ScrollController _lyricsScrollController = ScrollController();
  final ValueNotifier<int> _activeLyricIndexNotifier = ValueNotifier<int>(-1);

  // Inline Spotify-style synced music video state (muted visual layer synced to PlayerController)
  bool _showVideo = false;
  bool _loadingVideo = false;
  String? _videoError;
  String? _loadedVideoTrackId;
  int _videoLoadSeq = 0;
  VideoPlayerController? _videoController;
  Timer? _videoSyncTimer;
  bool _isInBackground = false;
  DateTime _lastVideoSeekAt = DateTime.fromMillisecondsSinceEpoch(0);
  int _videoOffsetMs = 0;
  bool _showOffsetControls = false;
  double _lastAppliedVideoSpeed = 1.0;

  // Desktop Fullscreen & Cinema Mode state
  int _desktopRightTab = 0; // 0 = Lyrics, 1 = Up Next Queue
  bool _cinemaMode = false;
  bool _controlsDimmed = false;
  Timer? _cinemaIdleTimer;

  void _resetCinemaIdleTimer() {
    _cinemaIdleTimer?.cancel();
    if (_controlsDimmed && mounted) {
      setState(() => _controlsDimmed = false);
    }
    if (_cinemaMode) {
      _cinemaIdleTimer = Timer(const Duration(seconds: 4), () {
        if (mounted && _cinemaMode) {
          setState(() => _controlsDimmed = true);
        }
      });
    }
  }

  void _toggleCinemaMode() {
    setState(() {
      _cinemaMode = !_cinemaMode;
      _controlsDimmed = _cinemaMode;
    });
    _cinemaIdleTimer?.cancel();
  }

  String _fmt(Duration d) {
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.player.addListener(_onPlayerStateChanged);
    _checkFetchLyrics(widget.player.currentTrack);
    _videoSyncTimer = Timer.periodic(
      const Duration(milliseconds: 300),
      (_) => _syncVideoWithPlayer(),
    );
  }

  @override
  void didUpdateWidget(covariant NowPlayingScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.player != widget.player) {
      oldWidget.player.removeListener(_onPlayerStateChanged);
      widget.player.addListener(_onPlayerStateChanged);
    }
    _checkFetchLyrics(widget.player.currentTrack);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden) {
      _isInBackground = true;
      // Pause only the visual decoder; PlayerController keeps audio playing seamlessly
      final vc = _videoController;
      if (vc != null && vc.value.isInitialized && vc.value.isPlaying) {
        vc.pause();
      }
    } else if (state == AppLifecycleState.resumed) {
      _isInBackground = false;
      if (_showVideo) {
        _syncVideoWithPlayer(forceSeek: true);
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.player.removeListener(_onPlayerStateChanged);
    _videoSyncTimer?.cancel();
    _disposeVideoController();
    _cinemaIdleTimer?.cancel();
    _lyricsScrollController.dispose();
    _activeLyricIndexNotifier.dispose();
    super.dispose();
  }

  void _disposeVideoController() {
    final vc = _videoController;
    _videoController = null;
    if (vc != null) {
      vc.dispose();
    }
  }

  Duration _clampedVideoPos(VideoPlayerController vc, Duration audioPos, {int leadMs = 0}) {
    final vDurMs = vc.value.duration.inMilliseconds;
    final rawMs = (audioPos.inMilliseconds + _videoOffsetMs + leadMs).clamp(0, 36000000);
    if (vDurMs <= 0) return Duration(milliseconds: rawMs);
    final targetMs = rawMs % vDurMs;
    return Duration(milliseconds: targetMs.clamp(0, vDurMs));
  }

  void _setVideoSpeedSafe(VideoPlayerController vc, double speed) {
    if ((speed - _lastAppliedVideoSpeed).abs() < 0.02) return;
    _lastAppliedVideoSpeed = speed;
    vc.setPlaybackSpeed(speed).catchError((_) {});
  }

  void _onPlayerStateChanged() {
    if (!mounted) return;
    final track = widget.player.currentTrack;
    if (track != null && _loadedVideoTrackId != null && _loadedVideoTrackId != track.id) {
      // Track changed: release old video; if user is in video mode, auto-load the new song's video
      _disposeVideoController();
      _loadedVideoTrackId = null;
      _videoError = null;
      _videoOffsetMs = 0;
      _showOffsetControls = false;
      _lastAppliedVideoSpeed = 1.0;
      if (_showVideo) {
        _loadVideoForTrack(track);
      }
    }
    _syncVideoWithPlayer();
  }

  void _syncVideoWithPlayer({bool forceSeek = false}) {
    final vc = _videoController;
    if (vc == null || !vc.value.isInitialized) return;

    if (!_showVideo || _isInBackground) {
      if (vc.value.isPlaying) {
        vc.pause();
      }
      return;
    }

    final shouldPlay = widget.player.isPlaying;
    final baseSpeed = widget.player.playbackSpeed;
    final audioPos = widget.player.positionNotifier.value;
    final targetPos = _clampedVideoPos(vc, audioPos);
    // Positive signedDriftMs => video is BEHIND audio; negative => video is AHEAD of audio
    final signedDriftMs = targetPos.inMilliseconds - vc.value.position.inMilliseconds;
    final absDriftMs = signedDriftMs.abs();
    final now = DateTime.now();

    if (forceSeek ||
        (absDriftMs > 2200 && now.difference(_lastVideoSeekAt).inMilliseconds > 1400)) {
      _lastVideoSeekAt = now;
      _setVideoSpeedSafe(vc, baseSpeed);
      final lead = shouldPlay ? 350 : 0;
      vc.seekTo(_clampedVideoPos(vc, audioPos, leadMs: lead));
    } else if (shouldPlay && !vc.value.isBuffering) {
      // Smooth PLL micro-speed adjustment eliminates 120ms..2200ms drift without HLS seek stutter
      if (absDriftMs <= 120) {
        _setVideoSpeedSafe(vc, baseSpeed);
      } else if (signedDriftMs > 0) {
        // Video is behind -> speed up gently to catch up
        final boost = (signedDriftMs / 1800.0).clamp(0.08, 0.35);
        _setVideoSpeedSafe(vc, (baseSpeed + boost).clamp(0.5, 1.75));
      } else {
        // Video is ahead -> slow down gently so audio catches up
        final slow = (absDriftMs / 1800.0).clamp(0.08, 0.28);
        _setVideoSpeedSafe(vc, (baseSpeed - slow).clamp(0.5, 1.5));
      }
    } else {
      _setVideoSpeedSafe(vc, baseSpeed);
    }

    if (shouldPlay && !vc.value.isPlaying) {
      vc.play();
    } else if (!shouldPlay && vc.value.isPlaying) {
      vc.pause();
    }
  }

  Future<void> _toggleVideoMode(Track track) async {
    if (_showVideo) {
      // Switch back to cover seamlessly (keep controller warm for instant toggle back)
      setState(() {
        _showVideo = false;
        _videoError = null;
      });
      _videoController?.pause();
      return;
    }

    setState(() {
      _showVideo = true;
      _showLyrics = false;
      _videoError = null;
    });

    // If video for this track is already loaded, resume instantly synced to audio!
    if (_loadedVideoTrackId == track.id &&
        _videoController != null &&
        _videoController!.value.isInitialized) {
      _syncVideoWithPlayer(forceSeek: true);
      return;
    }

    await _loadVideoForTrack(track);
  }

  Future<void> _loadVideoForTrack(Track track) async {
    final seq = ++_videoLoadSeq;
    setState(() {
      _loadingVideo = true;
      _videoError = null;
      _loadedVideoTrackId = track.id;
    });

    try {
      final stream = await RustEngine.instance.resolveMusicVideo(
        track.title,
        track.artist,
        track.id,
      );
      if (!mounted || seq != _videoLoadSeq) return;

      final ctrl = VideoPlayerController.networkUrl(
        Uri.parse(stream.url),
        httpHeaders: stream.headers,
        formatHint: stream.isHls ? VideoFormat.hls : null,
        videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
      );
      await ctrl.initialize();
      if (!mounted || seq != _videoLoadSeq) {
        await ctrl.dispose();
        return;
      }

      // Mute video so PlayerController remains the single uninterrupted audio source
      await ctrl.setVolume(0.0);
      await ctrl.setLooping(true);
      _lastAppliedVideoSpeed = widget.player.playbackSpeed;
      await ctrl.setPlaybackSpeed(_lastAppliedVideoSpeed).catchError((_) {});
      final startLead = widget.player.isPlaying ? 450 : 0;
      await ctrl.seekTo(_clampedVideoPos(ctrl, widget.player.positionNotifier.value, leadMs: startLead));
      if (_showVideo && !_isInBackground && widget.player.isPlaying) {
        await ctrl.play();
      }

      _disposeVideoController();
      if (!mounted || seq != _videoLoadSeq) {
        await ctrl.dispose();
        return;
      }

      setState(() {
        _videoController = ctrl;
        _loadingVideo = false;
      });
    } catch (e) {
      if (!mounted || seq != _videoLoadSeq) return;
      setState(() {
        _loadingVideo = false;
        _showVideo = false;
        _videoError = 'No se encontró video para esta canción';
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(_videoError!),
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 2),
          ),
        );
      }
    }
  }

  void _checkFetchLyrics(Track? track) {
    if (track == null) return;
    if (_loadedLyricsTrackId == track.id) return;
    _loadedLyricsTrackId = track.id;
    _lyrics = null;
    _activeLyricIndexNotifier.value = -1;
    _loadingLyrics = true;

    LyricsService.instance.fetchLyrics(track).then((data) {
      if (!mounted) return;
      if (widget.player.currentTrack?.id == track.id) {
        setState(() {
          _lyrics = data;
          _loadingLyrics = false;
        });
      }
    }).catchError((_) {
      if (!mounted) return;
      setState(() {
        _loadingLyrics = false;
      });
    });
  }

  void _updateActiveLyric(Duration pos, List<LyricLine> lines) {
    int idx = -1;
    for (int i = 0; i < lines.length; i++) {
      if (lines[i].time <= pos) {
        idx = i;
      } else {
        break;
      }
    }

    if (idx != _activeLyricIndexNotifier.value) {
      _activeLyricIndexNotifier.value = idx;
      if (_lyricsScrollController.hasClients && idx >= 0) {
        final targetOffset = (idx * 50.0 - 110.0).clamp(
          0.0,
          _lyricsScrollController.position.maxScrollExtent,
        );
        _lyricsScrollController.animateTo(
          targetOffset,
          duration: const Duration(milliseconds: 320),
          curve: Curves.easeOutCubic,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([widget.theme, widget.player]),
      builder: (context, _) {
        final track = widget.player.currentTrack;
        if (track == null) {
          return const SizedBox.shrink();
        }

        if (_loadedLyricsTrackId != track.id) {
          _checkFetchLyrics(track);
        }

        final text = widget.theme.effectiveText;
        final sub = widget.theme.secondaryText;
        final accent = widget.theme.effectiveAccent;
        final surface = widget.theme.effectiveSurface;
        final dominant = widget.theme.effectiveDominant;
        final bg = widget.theme.effectiveBackground;

        return Scaffold(
          backgroundColor: bg,
          body: Stack(
            fit: StackFit.expand,
            children: [
              // Smart Palette atmospheric backdrop
              if (!widget.theme.config.performanceMode) ...[
                if (track.localCoverPath != null && File(track.localCoverPath!).existsSync())
                  Opacity(
                    opacity: 0.38,
                    child: Image.file(File(track.localCoverPath!), cacheWidth: 256, fit: BoxFit.cover),
                  )
                else if (track.coverUrl.isNotEmpty)
                  Opacity(
                    opacity: 0.38,
                    child: CachedNetworkImage(
                      imageUrl: track.coverUrl,
                      memCacheWidth: 256,
                      fit: BoxFit.cover,
                    ),
                  ),
                BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                  child: Container(color: Colors.transparent),
                ),
              ],

              // Morphing Smart Palette gradient container
              AnimatedContainer(
                duration: const Duration(milliseconds: 650),
                curve: Curves.easeInOut,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      dominant.withValues(alpha: widget.theme.config.coverBackdropEnabled ? 0.72 : 0.40),
                      surface.withValues(alpha: 0.88),
                      bg.withValues(alpha: 0.98),
                    ],
                  ),
                ),
              ),

              if (MediaQuery.of(context).size.width >= 750)
                _buildDesktopFullscreen(context, track, text, sub, accent, surface)
              else
                SafeArea(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
                  child: Column(
                    children: [
                      // Top bar
                      Row(
                        children: [
                          IconButton(
                            onPressed: () => Navigator.pop(context),
                            icon: Icon(LucideIcons.chevronDown, color: text, size: 24),
                          ),
                          Expanded(
                            child: Column(
                              children: [
                                Text(
                                  track.isDownloaded ? 'REPRODUCIENDO OFFLINE' : 'REPRODUCIENDO AHORA',
                                  style: TextStyle(
                                    color: sub,
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 1.4,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  track.primaryGenre,
                                  style: TextStyle(
                                    color: accent,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            onPressed: () => widget.onOpenTrackMenu(track),
                            icon: Icon(LucideIcons.ellipsis, color: text, size: 24),
                          ),
                        ],
                      ),
                      const Spacer(),

                      // Center: Animated Switcher between Cover Art, Synced Video, and Lyrics
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 350),
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeInCubic,
                        child: _showLyrics
                            ? _buildLyricsView(track, text, sub, accent)
                            : (_showVideo &&
                                    _videoController != null &&
                                    _videoController!.value.isInitialized)
                                ? _buildInlineVideoView(track, text, sub, accent)
                                : _buildCoverView(track, text, sub, accent),
                      ),

                      const SizedBox(height: 14),
                      // Spotify-style seamless "Cambiar a video" / "Cambiar a audio" pill
                      GestureDetector(
                        onTap: _loadingVideo ? null : () => _toggleVideoMode(track),
                        child: GlassContainer(
                          theme: widget.theme,
                          radiusOverride: 99,
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (_loadingVideo)
                                SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: accent,
                                  ),
                                )
                              else
                                Icon(
                                  _showVideo ? LucideIcons.music : LucideIcons.clapperboard,
                                  color: accent,
                                  size: 15,
                                ),
                              const SizedBox(width: 7),
                              Text(
                                _loadingVideo
                                    ? 'Cargando video...'
                                    : (_showVideo ? 'Cambiar a audio' : 'Cambiar a video'),
                                style: TextStyle(
                                  color: text,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),

                      const Spacer(),

                      // Title, Artist & Like
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  track.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: text,
                                    fontSize: 22,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: -0.4,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                GestureDetector(
                                  onTap: () async {
                                    ArtistCard card = ArtistCard(
                                      id: 0,
                                      name: track.artist,
                                      pictureUrl: track.coverUrl,
                                    );
                                    try {
                                      final found = await RustEngine.instance
                                          .searchArtists(track.artist, limit: 1);
                                      if (found.isNotEmpty) card = found.first;
                                    } catch (_) {}
                                    if (!context.mounted) return;
                                    Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                        builder: (_) => ArtistProfileScreen(
                                          artist: card,
                                          theme: widget.theme,
                                          player: widget.player,
                                          onOpenTrackMenu: widget.onOpenTrackMenu,
                                        ),
                                      ),
                                    );
                                  },
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Flexible(
                                        child: Text(
                                          track.artist,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(color: sub, fontSize: 15),
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                      Icon(LucideIcons.chevronRight, color: sub, size: 15),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            onPressed: () => widget.player.toggleLike(track),
                            icon: Icon(
                              track.isLiked ? LucideIcons.heart : LucideIcons.heart,
                              color: track.isLiked ? accent : text,
                              size: 26,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),

                      // Seek bar isolated in ValueListenableBuilder
                      ValueListenableBuilder<Duration>(
                        valueListenable: widget.player.positionNotifier,
                        builder: (context, pos, _) {
                          final dur = widget.player.durationNotifier.value;
                          final totalMs = dur.inMilliseconds > 0
                              ? dur.inMilliseconds
                              : (track.durationSec * 1000).clamp(1, 3600000);
                          final posMs = pos.inMilliseconds.clamp(0, totalMs);

                          // Also drive synced lyrics highlighting smoothly
                          if (_showLyrics && _lyrics != null && _lyrics!.isSynced) {
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              if (mounted) _updateActiveLyric(pos, _lyrics!.lines);
                            });
                          }

                          return Column(
                            children: [
                              SliderTheme(
                                data: SliderThemeData(
                                  activeTrackColor: accent,
                                  inactiveTrackColor: text.withValues(alpha: 0.2),
                                  thumbColor: text,
                                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                                  trackHeight: 3.5,
                                  overlayShape: SliderComponentShape.noOverlay,
                                ),
                                child: Slider(
                                  value: posMs.toDouble(),
                                  min: 0,
                                  max: totalMs.toDouble(),
                                  onChanged: (v) {
                                    final target = Duration(milliseconds: v.round());
                                    widget.player.seekTo(target);
                                    final vc = _videoController;
                                    if (_showVideo && vc != null && vc.value.isInitialized) {
                                      _lastVideoSeekAt = DateTime.now();
                                      vc.seekTo(_clampedVideoPos(vc, target));
                                    }
                                  },
                                ),
                              ),
                              const SizedBox(height: 6),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(_fmt(pos), style: TextStyle(color: sub, fontSize: 12)),
                                  Text(
                                    _fmt(Duration(milliseconds: totalMs)),
                                    style: TextStyle(color: sub, fontSize: 12),
                                  ),
                                ],
                              ),
                            ],
                          );
                        },
                      ),
                      const SizedBox(height: 18),

                      // Main transport controls
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          IconButton(
                            onPressed: widget.player.toggleShuffle,
                            icon: Icon(
                              LucideIcons.shuffle,
                              color: widget.player.shuffle ? accent : sub,
                              size: 22,
                            ),
                          ),
                          IconButton(
                            onPressed: widget.player.previous,
                            icon: Icon(
                              LucideIcons.skipBack,
                              color: text,
                              size: 32,
                            ),
                          ),
                          GestureDetector(
                            onTap: widget.player.togglePlayPause,
                            child: Container(
                              width: 68,
                              height: 68,
                              decoration: BoxDecoration(
                                color: accent,
                                shape: BoxShape.circle,
                                boxShadow: [
                                  BoxShadow(
                                    color: accent.withValues(alpha: 0.35),
                                    blurRadius: 18,
                                    offset: const Offset(0, 6),
                                  ),
                                ],
                              ),
                              child: widget.player.isLoadingTrack
                                  ? const Padding(
                                      padding: EdgeInsets.all(20),
                                      child: CircularProgressIndicator(
                                        color: Colors.black,
                                        strokeWidth: 2.8,
                                      ),
                                    )
                                  : Icon(
                                      widget.player.isPlaying ? LucideIcons.pause : LucideIcons.play,
                                      color: Colors.black,
                                      size: 32,
                                    ),
                            ),
                          ),
                          IconButton(
                            onPressed: widget.player.next,
                            icon: Icon(
                              LucideIcons.skipForward,
                              color: text,
                              size: 32,
                            ),
                          ),
                          IconButton(
                            onPressed: widget.player.toggleRepeatOne,
                            icon: Icon(
                              widget.player.repeatOne ? LucideIcons.repeat1 : LucideIcons.repeat,
                              color: widget.player.repeatOne ? accent : sub,
                              size: 22,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 20),

                      // Bottom quick action bar: Bajar, Audio FX, Letras, Radio, Cola
                      GlassContainer(
                        theme: widget.theme,
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceAround,
                          children: [
                            _ActionChip(
                              icon: track.isDownloaded
                                  ? LucideIcons.cloudCheck
                                  : LucideIcons.download,
                              label: widget.player.isDownloading(track.id)
                                  ? 'Bajando'
                                  : (track.isDownloaded ? 'Offline' : 'Bajar'),
                              color: track.isDownloaded ? accent : text,
                              onTap: () {
                                if (!track.isDownloaded && !widget.player.isDownloading(track.id)) {
                                  widget.player.downloadOffline(track);
                                }
                              },
                            ),
                            _ActionChip(
                              icon: LucideIcons.slidersVertical,
                              label: 'Audio',
                              color: (widget.player.eqEnabled || widget.player.loudnessGain > 0.01) ? accent : text,
                              onTap: () => AudioFxSheet.show(context, widget.theme, widget.player),
                            ),
                            _ActionChip(
                              icon: LucideIcons.mic,
                              label: 'Letras',
                              color: _showLyrics ? accent : text,
                              onTap: () {
                                setState(() {
                                  _showLyrics = !_showLyrics;
                                });
                              },
                            ),
                            _ActionChip(
                              icon: LucideIcons.radio,
                              label: 'Radio',
                              color: widget.player.smartAutoplay ? accent : text,
                              onTap: () => widget.player.startRadio(track),
                            ),
                            _ActionChip(
                              icon: LucideIcons.listMusic,
                              label: 'Cola',
                              color: text,
                              onTap: () => QueueSheet.show(context, widget.theme, widget.player),
                            ),
                            _ActionChip(
                              icon: LucideIcons.monitorSmartphone,
                              label: 'Equipos',
                              color: text,
                              onTap: () => DevicesHandoffSheet.show(context, widget.theme, widget.player),
                            ),
                            _ActionChip(
                              icon: LucideIcons.moon,
                              label: 'Timer',
                              color: (widget.player.sleepTimerRemaining != null ||
                                      widget.player.stopAfterCurrentTrack)
                                  ? accent
                                  : text,
                              onTap: () => SleepTimerSheet.show(context, widget.theme, widget.player),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildDesktopFullscreen(
    BuildContext context,
    Track track,
    Color text,
    Color sub,
    Color accent,
    Color surface,
  ) {
    final mediaSize = MediaQuery.of(context).size;
    final coverSize = math.min(mediaSize.height * 0.40, mediaSize.width * 0.27).clamp(200.0, 360.0);
    final queue = widget.player.queue;
    final currIdx = widget.player.currentIndex;
    final Track? nextTrack =
        (currIdx >= 0 && currIdx + 1 < queue.length) ? queue[currIdx + 1] : null;
    final chromeOpacity = _controlsDimmed ? 0.0 : 1.0;

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.pop(context),
        const SingleActivator(LogicalKeyboardKey.space): () => widget.player.togglePlayPause(),
        const SingleActivator(LogicalKeyboardKey.arrowRight, control: true): () => widget.player.next(),
        const SingleActivator(LogicalKeyboardKey.arrowLeft, control: true): () => widget.player.previous(),
      },
      child: Focus(
        autofocus: true,
        child: MouseRegion(
          onHover: (_) => _resetCinemaIdleTimer(),
          child: SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 36, vertical: 20),
              child: Column(
                children: [
                  // Top Bar
                  AnimatedOpacity(
                    duration: const Duration(milliseconds: 300),
                    opacity: chromeOpacity,
                    child: IgnorePointer(
                      ignoring: _controlsDimmed,
                      child: Row(
                        children: [
                          IconButton(
                            tooltip: 'Salir de pantalla completa (Esc)',
                            onPressed: () => Navigator.pop(context),
                            icon: Icon(LucideIcons.chevronDown, color: text, size: 24),
                          ),
                          const SizedBox(width: 8),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                track.isDownloaded ? 'REPRODUCIENDO OFFLINE' : 'REPRODUCIENDO AHORA',
                                style: TextStyle(
                                  color: sub,
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 1.5,
                                ),
                              ),
                              Text(
                                track.primaryGenre,
                                style: TextStyle(color: accent, fontSize: 12, fontWeight: FontWeight.w600),
                              ),
                            ],
                          ),
                          const Spacer(),
                          OutlinedButton.icon(
                            onPressed: _toggleCinemaMode,
                            icon: Icon(
                              _cinemaMode ? LucideIcons.eye : LucideIcons.tv,
                              size: 15,
                              color: _cinemaMode ? accent : text,
                            ),
                            label: Text(
                              _cinemaMode ? 'Salir Modo Cine' : 'Modo Cine',
                              style: TextStyle(
                                color: _cinemaMode ? accent : text,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            style: OutlinedButton.styleFrom(
                              side: BorderSide(
                                color: _cinemaMode ? accent : text.withValues(alpha: 0.2),
                              ),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                          ),
                          const SizedBox(width: 8),
                          IconButton(
                            tooltip: 'Dispositivos y Handoff',
                            onPressed: () => DevicesHandoffSheet.show(context, widget.theme, widget.player),
                            icon: Icon(LucideIcons.monitorSmartphone, color: text, size: 20),
                          ),
                          IconButton(
                            tooltip: 'Opciones',
                            onPressed: () => widget.onOpenTrackMenu(track),
                            icon: Icon(LucideIcons.ellipsis, color: text, size: 22),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Main Split View
                  Expanded(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        // LEFT COLUMN: Cover + Info + Controls
                        Expanded(
                          flex: 5,
                          child: Center(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 440),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  AnimatedSwitcher(
                                    duration: const Duration(milliseconds: 320),
                                    child: (_showVideo &&
                                            _videoController != null &&
                                            _videoController!.value.isInitialized)
                                        ? Container(
                                            key: ValueKey('desktop-video-${track.id}'),
                                            width: 440,
                                            decoration: BoxDecoration(
                                              borderRadius: BorderRadius.circular(20),
                                              color: Colors.black,
                                              boxShadow: [
                                                BoxShadow(
                                                  color: Colors.black.withValues(alpha: 0.55),
                                                  blurRadius: 36,
                                                  offset: const Offset(0, 18),
                                                ),
                                              ],
                                            ),
                                            child: ClipRRect(
                                              borderRadius: BorderRadius.circular(20),
                                              child: AspectRatio(
                                                aspectRatio: _videoController!.value.aspectRatio > 0
                                                    ? _videoController!.value.aspectRatio
                                                    : 16 / 9,
                                                child: VideoPlayer(_videoController!),
                                              ),
                                            ),
                                          )
                                        : Container(
                                            key: ValueKey('desktop-cover-${track.id}'),
                                            width: coverSize,
                                            height: coverSize,
                                            decoration: BoxDecoration(
                                              borderRadius: BorderRadius.circular(20),
                                              boxShadow: [
                                                BoxShadow(
                                                  color: Colors.black.withValues(alpha: 0.48),
                                                  blurRadius: 36,
                                                  offset: const Offset(0, 18),
                                                ),
                                              ],
                                            ),
                                            child: ClipRRect(
                                              borderRadius: BorderRadius.circular(20),
                                              child: TrackArtwork(
                                                track: track,
                                                size: coverSize,
                                                radius: 20,
                                                theme: widget.theme,
                                              ),
                                            ),
                                          ),
                                  ),
                                  const SizedBox(height: 14),
                                  GestureDetector(
                                    onTap: _loadingVideo ? null : () => _toggleVideoMode(track),
                                    child: GlassContainer(
                                      theme: widget.theme,
                                      radiusOverride: 99,
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 14, vertical: 7),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          if (_loadingVideo)
                                            SizedBox(
                                              width: 14,
                                              height: 14,
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2,
                                                color: accent,
                                              ),
                                            )
                                          else
                                            Icon(
                                              _showVideo
                                                  ? LucideIcons.music
                                                  : LucideIcons.clapperboard,
                                              color: accent,
                                              size: 15,
                                            ),
                                          const SizedBox(width: 7),
                                          Text(
                                            _loadingVideo
                                                ? 'Cargando video...'
                                                : (_showVideo
                                                    ? 'Cambiar a audio'
                                                    : 'Cambiar a video'),
                                            style: TextStyle(
                                              color: text,
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 16),

                                  // Title + Artist + Like
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              track.title,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                color: text,
                                                fontSize: 24,
                                                fontWeight: FontWeight.w800,
                                                letterSpacing: -0.4,
                                              ),
                                            ),
                                            const SizedBox(height: 4),
                                            GestureDetector(
                                              onTap: () async {
                                                ArtistCard card = ArtistCard(
                                                  id: 0,
                                                  name: track.artist,
                                                  pictureUrl: track.coverUrl,
                                                );
                                                try {
                                                  final found = await RustEngine.instance
                                                      .searchArtists(track.artist, limit: 1);
                                                  if (found.isNotEmpty) card = found.first;
                                                } catch (_) {}
                                                if (!context.mounted) return;
                                                Navigator.push(
                                                  context,
                                                  MaterialPageRoute(
                                                    builder: (_) => ArtistProfileScreen(
                                                      artist: card,
                                                      theme: widget.theme,
                                                      player: widget.player,
                                                      onOpenTrackMenu: widget.onOpenTrackMenu,
                                                    ),
                                                  ),
                                                );
                                              },
                                              child: Text(
                                                track.artist,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  color: sub,
                                                  fontSize: 15,
                                                  fontWeight: FontWeight.w500,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      IconButton(
                                        onPressed: () => widget.player.toggleLike(track),
                                        icon: Icon(
                                          LucideIcons.heart,
                                          color: track.isLiked ? accent : text,
                                          size: 24,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 12),

                                  // Seek Bar
                                  ValueListenableBuilder<Duration>(
                                    valueListenable: widget.player.positionNotifier,
                                    builder: (context, pos, _) {
                                      if (_lyrics != null && _lyrics!.isSynced) {
                                        _updateActiveLyric(pos, _lyrics!.lines);
                                      }
                                      return ValueListenableBuilder<Duration>(
                                        valueListenable: widget.player.durationNotifier,
                                        builder: (context, dur, _) {
                                          final maxMs = dur.inMilliseconds > 0
                                              ? dur.inMilliseconds.toDouble()
                                              : math.max(1.0, track.durationSec * 1000.0);
                                          final valMs = pos.inMilliseconds.toDouble().clamp(0.0, maxMs);
                                          return Column(
                                            children: [
                                              SliderTheme(
                                                data: SliderTheme.of(context).copyWith(
                                                  trackHeight: 4,
                                                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                                                  overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
                                                ),
                                                child: Slider(
                                                  value: valMs,
                                                  max: maxMs,
                                                  activeColor: accent,
                                                  inactiveColor: text.withValues(alpha: 0.16),
                                                  onChanged: (v) =>
                                                      widget.player.seekTo(Duration(milliseconds: v.round())),
                                                ),
                                              ),
                                              Padding(
                                                padding: const EdgeInsets.symmetric(horizontal: 6),
                                                child: Row(
                                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                                  children: [
                                                    Text(_fmt(pos), style: TextStyle(color: sub, fontSize: 11.5)),
                                                    Text(
                                                      _fmt(dur.inMilliseconds > 0
                                                          ? dur
                                                          : Duration(seconds: track.durationSec)),
                                                      style: TextStyle(color: sub, fontSize: 11.5),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ],
                                          );
                                        },
                                      );
                                    },
                                  ),
                                  const SizedBox(height: 8),

                                  // Transport Controls
                                  AnimatedOpacity(
                                    duration: const Duration(milliseconds: 300),
                                    opacity: chromeOpacity,
                                    child: IgnorePointer(
                                      ignoring: _controlsDimmed,
                                      child: Column(
                                        children: [
                                          Row(
                                            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                                            children: [
                                              IconButton(
                                                onPressed: widget.player.toggleShuffle,
                                                icon: Icon(
                                                  LucideIcons.shuffle,
                                                  color: widget.player.shuffle ? accent : sub,
                                                  size: 20,
                                                ),
                                              ),
                                              IconButton(
                                                onPressed: widget.player.previous,
                                                icon: Icon(LucideIcons.skipBack, color: text, size: 28),
                                              ),
                                              GestureDetector(
                                                onTap: widget.player.togglePlayPause,
                                                child: Container(
                                                  width: 58,
                                                  height: 58,
                                                  decoration: BoxDecoration(
                                                    color: accent,
                                                    shape: BoxShape.circle,
                                                    boxShadow: [
                                                      BoxShadow(
                                                        color: accent.withValues(alpha: 0.35),
                                                        blurRadius: 18,
                                                      ),
                                                    ],
                                                  ),
                                                  child: widget.player.isLoadingTrack
                                                      ? const Padding(
                                                          padding: EdgeInsets.all(16),
                                                          child: CircularProgressIndicator(
                                                            strokeWidth: 2.5,
                                                            color: Colors.black,
                                                          ),
                                                        )
                                                      : Icon(
                                                          widget.player.isPlaying
                                                              ? LucideIcons.pause
                                                              : LucideIcons.play,
                                                          color: Colors.black,
                                                          size: 26,
                                                        ),
                                                ),
                                              ),
                                              IconButton(
                                                onPressed: () => widget.player.next(),
                                                icon: Icon(LucideIcons.skipForward, color: text, size: 28),
                                              ),
                                              IconButton(
                                                onPressed: widget.player.toggleRepeatOne,
                                                icon: Icon(
                                                  widget.player.repeatOne
                                                      ? LucideIcons.repeat1
                                                      : LucideIcons.repeat,
                                                  color: widget.player.repeatOne ? accent : sub,
                                                  size: 20,
                                                ),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 10),
                                          // Volume + Extra Actions Row
                                          Row(
                                            children: [
                                              IconButton(
                                                tooltip: widget.player.isMuted ? 'Activar sonido' : 'Silenciar',
                                                onPressed: widget.player.toggleMute,
                                                icon: Icon(
                                                  widget.player.isMuted || widget.player.volume == 0
                                                      ? LucideIcons.volumeX
                                                      : LucideIcons.volume2,
                                                  color: sub,
                                                  size: 18,
                                                ),
                                              ),
                                              Expanded(
                                                child: SliderTheme(
                                                  data: SliderTheme.of(context).copyWith(
                                                    trackHeight: 3,
                                                    thumbShape:
                                                        const RoundSliderThumbShape(enabledThumbRadius: 5),
                                                  ),
                                                  child: Slider(
                                                    value: widget.player.volume,
                                                    activeColor: accent,
                                                    inactiveColor: text.withValues(alpha: 0.15),
                                                    onChanged: (v) => widget.player.setVolume(v),
                                                  ),
                                                ),
                                              ),
                                              IconButton(
                                                tooltip: _showVideo ? 'Cambiar a audio' : 'Cambiar a video',
                                                onPressed: _loadingVideo ? null : () => _toggleVideoMode(track),
                                                icon: Icon(
                                                  _showVideo ? LucideIcons.music : LucideIcons.clapperboard,
                                                  color: _showVideo ? accent : sub,
                                                  size: 18,
                                                ),
                                              ),
                                              IconButton(
                                                tooltip: 'Audio FX',
                                                onPressed: () =>
                                                    AudioFxSheet.show(context, widget.theme, widget.player),
                                                icon: Icon(LucideIcons.slidersVertical, color: sub, size: 18),
                                              ),
                                              IconButton(
                                                tooltip: 'Temporizador',
                                                onPressed: () =>
                                                    SleepTimerSheet.show(context, widget.theme, widget.player),
                                                icon: Icon(
                                                  LucideIcons.moon,
                                                  color: (widget.player.sleepTimerRemaining != null ||
                                                          widget.player.stopAfterCurrentTrack)
                                                      ? accent
                                                      : sub,
                                                  size: 18,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),

                        const SizedBox(width: 36),

                        // RIGHT COLUMN: Live Lyrics / Up Next Queue + Next Track Preview
                        Expanded(
                          flex: 6,
                          child: Container(
                            decoration: BoxDecoration(
                              color: surface.withValues(alpha: 0.45),
                              borderRadius: BorderRadius.circular(24),
                              border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
                            ),
                            child: Column(
                              children: [
                                // Tab Header
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                                  child: Row(
                                    children: [
                                      _desktopTabPill(
                                        label: _lyrics?.isSynced == true ? 'Letra en vivo' : 'Letra',
                                        icon: LucideIcons.mic,
                                        active: _desktopRightTab == 0,
                                        accent: accent,
                                        text: text,
                                        sub: sub,
                                        onTap: () => setState(() => _desktopRightTab = 0),
                                      ),
                                      const SizedBox(width: 10),
                                      _desktopTabPill(
                                        label: 'A continuación (${queue.length})',
                                        icon: LucideIcons.listMusic,
                                        active: _desktopRightTab == 1,
                                        accent: accent,
                                        text: text,
                                        sub: sub,
                                        onTap: () => setState(() => _desktopRightTab = 1),
                                      ),
                                      const Spacer(),
                                      if (_desktopRightTab == 1)
                                        TextButton.icon(
                                          onPressed: () =>
                                              QueueSheet.show(context, widget.theme, widget.player),
                                          icon: Icon(LucideIcons.gripVertical, size: 15, color: accent),
                                          label: Text('Editar cola', style: TextStyle(color: accent, fontSize: 12)),
                                        ),
                                    ],
                                  ),
                                ),
                                const Divider(height: 1, color: Colors.white10),

                                // Content
                                Expanded(
                                  child: _desktopRightTab == 0
                                      ? _buildLyricsContent(track, text, sub, accent)
                                      : ListView.builder(
                                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                          itemCount: queue.length,
                                          itemBuilder: (context, i) {
                                            final qt = queue[i];
                                            final isCurr = i == currIdx;
                                            return ListTile(
                                              shape: RoundedRectangleBorder(
                                                borderRadius: BorderRadius.circular(12),
                                              ),
                                              tileColor:
                                                  isCurr ? accent.withValues(alpha: 0.15) : Colors.transparent,
                                              onTap: () => widget.player.playAtIndex(i),
                                              leading: TrackArtwork(
                                                track: qt,
                                                size: 42,
                                                radius: 8,
                                                theme: widget.theme,
                                              ),
                                              title: Text(
                                                qt.title,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  color: isCurr ? accent : text,
                                                  fontWeight: isCurr ? FontWeight.w700 : FontWeight.w500,
                                                  fontSize: 14,
                                                ),
                                              ),
                                              subtitle: Text(
                                                qt.artist,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(color: sub, fontSize: 12),
                                              ),
                                              trailing: isCurr
                                                  ? Icon(LucideIcons.volume2, color: accent, size: 18)
                                                  : null,
                                            );
                                          },
                                        ),
                                ),

                                // Next Track Preview Footer
                                if (nextTrack != null) ...[
                                  const Divider(height: 1, color: Colors.white10),
                                  InkWell(
                                    onTap: () => widget.player.next(),
                                    borderRadius: const BorderRadius.vertical(bottom: Radius.circular(24)),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                                      child: Row(
                                        children: [
                                          TrackArtwork(
                                            track: nextTrack,
                                            size: 40,
                                            radius: 8,
                                            theme: widget.theme,
                                          ),
                                          const SizedBox(width: 12),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  'SIGUIENTE CANCIÓN',
                                                  style: TextStyle(
                                                    color: accent,
                                                    fontSize: 10,
                                                    fontWeight: FontWeight.w800,
                                                    letterSpacing: 1.2,
                                                  ),
                                                ),
                                                Text(
                                                  '${nextTrack.title} · ${nextTrack.artist}',
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    color: text,
                                                    fontSize: 13.5,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          Icon(LucideIcons.skipForward, color: sub, size: 18),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _desktopTabPill({
    required String label,
    required IconData icon,
    required bool active,
    required Color accent,
    required Color text,
    required Color sub,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: active ? accent.withValues(alpha: 0.2) : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: active ? accent.withValues(alpha: 0.5) : Colors.white.withValues(alpha: 0.08),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: active ? accent : sub),
            const SizedBox(width: 7),
            Text(
              label,
              style: TextStyle(
                color: active ? text : sub,
                fontSize: 13,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInlineVideoView(Track track, Color text, Color sub, Color accent) {
    final vc = _videoController!;
    final width = MediaQuery.of(context).size.width - 28;
    final radius = widget.theme.config.cornerRadius + 4;
    final aspect = vc.value.aspectRatio > 0 ? vc.value.aspectRatio : (16 / 9);

    return GestureDetector(
      key: ValueKey('inline-video-${track.id}'),
      onTap: widget.player.togglePlayPause,
      child: Container(
        width: width,
        decoration: BoxDecoration(
          color: Colors.black,
          borderRadius: BorderRadius.circular(radius),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.52),
              blurRadius: 34,
              offset: const Offset(0, 18),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: Stack(
            alignment: Alignment.bottomRight,
            children: [
              AspectRatio(
                aspectRatio: aspect,
                child: VideoPlayer(vc),
              ),
              if (vc.value.isBuffering)
                Positioned.fill(
                  child: Container(
                    color: Colors.black26,
                    child: Center(
                      child: CircularProgressIndicator(color: accent, strokeWidth: 2.5),
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.all(10),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_showOffsetControls) ...[
                      GestureDetector(
                        onTap: () {
                          setState(() => _videoOffsetMs -= 500);
                          _syncVideoWithPlayer(forceSeek: true);
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.72),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
                          ),
                          child: Text(
                            '-0.5s',
                            style: TextStyle(color: text, fontSize: 10.5, fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      GestureDetector(
                        onTap: () {
                          setState(() => _videoOffsetMs = 0);
                          _syncVideoWithPlayer(forceSeek: true);
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.72),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: accent.withValues(alpha: 0.45)),
                          ),
                          child: Text(
                            '${_videoOffsetMs >= 0 ? '+' : ''}${(_videoOffsetMs / 1000).toStringAsFixed(1)}s',
                            style: TextStyle(color: accent, fontSize: 10.5, fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      GestureDetector(
                        onTap: () {
                          setState(() => _videoOffsetMs += 500);
                          _syncVideoWithPlayer(forceSeek: true);
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.72),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
                          ),
                          child: Text(
                            '+0.5s',
                            style: TextStyle(color: text, fontSize: 10.5, fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                    ],
                    GestureDetector(
                      onTap: () => setState(() => _showOffsetControls = !_showOffsetControls),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.65),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(LucideIcons.clapperboard, color: accent, size: 12),
                            const SizedBox(width: 5),
                            Text(
                              'SYNC',
                              style: TextStyle(
                                color: text,
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.8,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCoverView(Track track, Color text, Color sub, Color accent) {
    final size = MediaQuery.of(context).size.width - 64;
    return GestureDetector(
      onTap: () => setState(() => _showLyrics = true),
      child: Stack(
        alignment: Alignment.bottomRight,
        children: [
          Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(widget.theme.config.cornerRadius + 4),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.48),
                  blurRadius: 34,
                  offset: const Offset(0, 18),
                ),
              ],
            ),
            child: TrackArtwork(
              track: track,
              size: size,
              radius: widget.theme.config.cornerRadius + 4,
              theme: widget.theme,
            ),
          ),
          // Subtle quick button overlay on cover
          Padding(
            padding: const EdgeInsets.all(12),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.65),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: Colors.white.withValues(alpha: 0.15)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(LucideIcons.mic, color: accent, size: 14),
                  const SizedBox(width: 5),
                  Text(
                    'Letra',
                    style: TextStyle(color: text, fontSize: 11, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLyricsView(Track track, Color text, Color sub, Color accent) {
    final size = MediaQuery.of(context).size.width - 64;
    final radius = widget.theme.config.cornerRadius + 4;

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: widget.theme.effectiveSurface.withValues(alpha: 0.88),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.40),
            blurRadius: 28,
            offset: const Offset(0, 14),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: Stack(
          children: [
            // Header bar inside lyrics card
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                decoration: BoxDecoration(
                  color: widget.theme.effectiveSurface.withValues(alpha: 0.7),
                  border: Border(bottom: BorderSide(color: Colors.white.withValues(alpha: 0.08))),
                ),
                child: Row(
                  children: [
                    Icon(LucideIcons.mic, color: accent, size: 16),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _lyrics?.isSynced == true ? 'LETRA EN VIVO' : 'LETRA',
                        style: TextStyle(
                          color: accent,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.2,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: Icon(LucideIcons.x, color: sub, size: 18),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      onPressed: () => setState(() => _showLyrics = false),
                    ),
                  ],
                ),
              ),
            ),

            // Content
            Padding(
              padding: const EdgeInsets.only(top: 44),
              child: _buildLyricsContent(track, text, sub, accent),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLyricsContent(Track track, Color text, Color sub, Color accent) {
    if (_loadingLyrics) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(strokeWidth: 2.5, color: accent),
            ),
            const SizedBox(height: 12),
            Text('Sincronizando letra...', style: TextStyle(color: sub, fontSize: 13)),
          ],
        ),
      );
    }

    if (_lyrics == null || (!_lyrics!.hasLyrics && _lyrics!.plainLyrics.isEmpty)) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(LucideIcons.music, color: sub, size: 36),
            const SizedBox(height: 10),
            Text('Sin letras disponibles', style: TextStyle(color: text, fontWeight: FontWeight.w600, fontSize: 14)),
            const SizedBox(height: 4),
            Text('No encontramos letra sincronizada', style: TextStyle(color: sub, fontSize: 12)),
            const SizedBox(height: 14),
            TextButton.icon(
              onPressed: () {
                _loadedLyricsTrackId = null;
                _checkFetchLyrics(track);
              },
              icon: Icon(LucideIcons.rotateCw, color: accent, size: 16),
              label: Text('Reintentar', style: TextStyle(color: accent, fontSize: 12)),
            ),
          ],
        ),
      );
    }

    if (_lyrics!.isInstrumental) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(LucideIcons.music4, color: accent, size: 40),
            const SizedBox(height: 12),
            Text('Canción Instrumental', style: TextStyle(color: text, fontWeight: FontWeight.w700, fontSize: 16)),
            const SizedBox(height: 6),
            Text('Disfruta la melodía', style: TextStyle(color: sub, fontSize: 12)),
          ],
        ),
      );
    }

    if (_lyrics!.isSynced) {
      final lines = _lyrics!.lines;
      return ValueListenableBuilder<int>(
        valueListenable: _activeLyricIndexNotifier,
        builder: (context, activeIdx, _) {
          return ListView.builder(
            controller: _lyricsScrollController,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 22),
            itemCount: lines.length,
            itemBuilder: (context, i) {
              final line = lines[i];
              final isActive = i == activeIdx;

              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  widget.player.seekTo(line.time);
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 250),
                  curve: Curves.easeOut,
                  margin: EdgeInsets.symmetric(vertical: isActive ? 6 : 3),
                  padding: EdgeInsets.symmetric(
                    vertical: isActive ? 8 : 3,
                    horizontal: isActive ? 10 : 4,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    color: isActive ? Colors.white.withValues(alpha: 0.10) : Colors.transparent,
                  ),
                  child: AnimatedDefaultTextStyle(
                    duration: const Duration(milliseconds: 250),
                    curve: Curves.easeOut,
                    style: TextStyle(
                      fontSize: isActive ? 22 : 16.5,
                      fontWeight: isActive ? FontWeight.w800 : FontWeight.w500,
                      color: isActive ? Colors.white : text.withValues(alpha: 0.35),
                      height: 1.35,
                      shadows: isActive
                          ? [
                              BoxShadow(
                                color: accent.withValues(alpha: 0.45),
                                blurRadius: 16,
                                offset: const Offset(0, 2),
                              ),
                            ]
                          : null,
                    ),
                    child: Text(
                      line.text.isEmpty ? '♪' : line.text,
                    ),
                  ),
                ),
              );
            },
          );
        },
      );
    }

    // Fallback: Plain lyrics
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      child: Text(
        _lyrics!.plainLyrics,
        style: TextStyle(
          color: text.withValues(alpha: 0.85),
          fontSize: 15.5,
          height: 1.5,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }

}

class _ActionChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  const _ActionChip({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: color, size: 20),
              const SizedBox(height: 3),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: color,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
