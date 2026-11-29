import 'dart:io';
import 'dart:ui';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/rust_bridge.dart';
import '../models/models.dart';
import '../player/audio_controller.dart';
import '../services/lyrics_service.dart';
import '../theme/theme_controller.dart';
import '../widgets/audio_fx_sheet.dart';
import '../widgets/glass_widgets.dart';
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

class _NowPlayingScreenState extends State<NowPlayingScreen> {
  bool _showLyrics = false;
  LyricsData? _lyrics;
  bool _loadingLyrics = false;
  String? _loadedLyricsTrackId;
  final ScrollController _lyricsScrollController = ScrollController();
  final ValueNotifier<int> _activeLyricIndexNotifier = ValueNotifier<int>(-1);

  String _fmt(Duration d) {
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  @override
  void initState() {
    super.initState();
    _checkFetchLyrics(widget.player.currentTrack);
  }

  @override
  void didUpdateWidget(covariant NowPlayingScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    _checkFetchLyrics(widget.player.currentTrack);
  }

  @override
  void dispose() {
    _lyricsScrollController.dispose();
    _activeLyricIndexNotifier.dispose();
    super.dispose();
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

                      // Center: Animated Switcher between Cover Art and Synced Lyrics
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 350),
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeInCubic,
                        child: _showLyrics
                            ? _buildLyricsView(track, text, sub, accent)
                            : _buildCoverView(track, text, sub, accent),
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
                                  onChanged: (v) => widget.player.seekTo(Duration(milliseconds: v.round())),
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
                              onTap: () => _showQueueSheet(context),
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

  void _showQueueSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: widget.theme.effectiveSurface.withValues(alpha: 0.96),
      isScrollControlled: true,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(widget.theme.config.cornerRadius)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            final theme = widget.theme;
            final player = widget.player;
            final accent = theme.effectiveAccent;
            final text = theme.effectiveText;
            final sub = theme.secondaryText;

            return DraggableScrollableSheet(
              initialChildSize: 0.65,
              minChildSize: 0.40,
              maxChildSize: 0.92,
              expand: false,
              builder: (_, scrollCtrl) {
                return Column(
                  children: [
                    // Handle bar
                    Center(
                      child: Container(
                        margin: const EdgeInsets.only(top: 10, bottom: 6),
                        width: 38,
                        height: 4,
                        decoration: BoxDecoration(
                          color: sub.withValues(alpha: 0.3),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),

                    // Smart Autoplay (Radio Infinita) Banner
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        decoration: BoxDecoration(
                          color: theme.effectiveBackground.withValues(alpha: 0.65),
                          borderRadius: BorderRadius.circular(theme.config.cornerRadius - 4),
                          border: Border.all(
                            color: player.smartAutoplay
                                ? accent.withValues(alpha: 0.4)
                                : Colors.white.withValues(alpha: 0.08),
                          ),
                        ),
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: player.smartAutoplay
                                    ? accent.withValues(alpha: 0.18)
                                    : text.withValues(alpha: 0.08),
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                LucideIcons.sparkles,
                                color: player.smartAutoplay ? accent : sub,
                                size: 18,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Radio Infinita',
                                    style: TextStyle(
                                      color: text,
                                      fontWeight: FontWeight.w700,
                                      fontSize: 13.5,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    player.smartAutoplay
                                        ? 'Añadiendo música similar automáticamente'
                                        : 'Se detendrá al acabar la cola',
                                    style: TextStyle(color: sub, fontSize: 11),
                                  ),
                                ],
                              ),
                            ),
                            Switch.adaptive(
                              value: player.smartAutoplay,
                              activeTrackColor: accent,
                              onChanged: (val) {
                                player.setSmartAutoplay(val);
                                setModalState(() {});
                              },
                            ),
                          ],
                        ),
                      ),
                    ),

                    // Queue tracks list
                    Expanded(
                      child: ListView.builder(
                        controller: scrollCtrl,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        itemCount: player.queue.length,
                        itemBuilder: (_, i) {
                          final t = player.queue[i];
                          final isCurr = i == player.currentIndex;
                          return ListTile(
                            onTap: () {
                              Navigator.pop(ctx);
                              player.playTrack(t, contextQueue: player.queue);
                            },
                            contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            leading: TrackArtwork(track: t, size: 44, radius: 8, theme: theme),
                            title: Text(
                              t.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: isCurr ? accent : text,
                                fontWeight: isCurr ? FontWeight.w700 : FontWeight.w500,
                              ),
                            ),
                            subtitle: Text(t.artist, style: TextStyle(color: sub, fontSize: 12)),
                            trailing: isCurr
                                ? Icon(LucideIcons.volume2, color: accent, size: 20)
                                : null,
                          );
                        },
                      ),
                    ),
                  ],
                );
              },
            );
          },
        );
      },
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
