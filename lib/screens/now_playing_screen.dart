import 'dart:io';
import 'dart:ui';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/rust_bridge.dart';
import '../models/models.dart';
import '../player/audio_controller.dart';
import '../theme/theme_controller.dart';
import '../widgets/audio_fx_sheet.dart';
import '../widgets/glass_widgets.dart';
import 'artist_profile_screen.dart';

class NowPlayingScreen extends StatelessWidget {
  final ThemeController theme;
  final PlayerController player;
  final void Function(Track track) onOpenTrackMenu;

  const NowPlayingScreen({
    super.key,
    required this.theme,
    required this.player,
    required this.onOpenTrackMenu,
  });

  String _fmt(Duration d) {
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([theme, player]),
      builder: (context, _) {
        final track = player.currentTrack;
        if (track == null) {
          return const SizedBox.shrink();
        }

        final text = theme.effectiveText;
        final sub = theme.secondaryText;
        final accent = theme.effectiveAccent;

        return Scaffold(
          backgroundColor: theme.effectiveBackground,
          body: Stack(
            fit: StackFit.expand,
            children: [
              // Lightweight atmospheric backdrop (zero heavy real-time blur in performanceMode)
              if (!theme.config.performanceMode) ...[
                if (track.localCoverPath != null && File(track.localCoverPath!).existsSync())
                  Opacity(
                    opacity: 0.40,
                    child: Image.file(File(track.localCoverPath!), cacheWidth: 256, fit: BoxFit.cover),
                  )
                else if (track.coverUrl.isNotEmpty)
                  Opacity(
                    opacity: 0.40,
                    child: CachedNetworkImage(
                      imageUrl: track.coverUrl,
                      memCacheWidth: 256,
                      fit: BoxFit.cover,
                    ),
                  ),
                BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
                  child: Container(color: Colors.transparent),
                ),
              ],
              Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      theme.effectiveSurface.withValues(alpha: 0.85),
                      theme.effectiveBackground.withValues(alpha: 0.96),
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
                            icon: Icon(LucideIcons.chevronDown,
                                color: text, size: 24),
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
                            onPressed: () => onOpenTrackMenu(track),
                            icon: Icon(LucideIcons.ellipsis,
                                color: text, size: 24),
                          ),
                        ],
                      ),
                      const Spacer(),

                      // Large Cover Art
                      Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(theme.config.cornerRadius + 4),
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
                          size: MediaQuery.of(context).size.width - 64,
                          radius: theme.config.cornerRadius + 4,
                          theme: theme,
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
                                          theme: theme,
                                          player: player,
                                          onOpenTrackMenu: onOpenTrackMenu,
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
                            onPressed: () => player.toggleLike(track),
                            icon: Icon(
                              track.isLiked
                                  ? LucideIcons.heart
                                  : LucideIcons.heart,
                              color: track.isLiked ? accent : text,
                              size: 26,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),

                      // Seek bar isolated in ValueListenableBuilder so slider updates don't rebuild the screen
                      ValueListenableBuilder<Duration>(
                        valueListenable: player.positionNotifier,
                        builder: (context, pos, _) {
                          final dur = player.durationNotifier.value;
                          final totalMs = dur.inMilliseconds > 0
                              ? dur.inMilliseconds
                              : (track.durationSec * 1000).clamp(1, 3600000);
                          final posMs = pos.inMilliseconds.clamp(0, totalMs);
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
                                  onChanged: (v) => player.seekTo(Duration(milliseconds: v.round())),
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
                            onPressed: player.toggleShuffle,
                            icon: Icon(
                              LucideIcons.shuffle,
                              color: player.shuffle ? accent : sub,
                              size: 22,
                            ),
                          ),
                          IconButton(
                            onPressed: player.previous,
                            icon: Icon(
                              LucideIcons.skipBack,
                              color: text,
                              size: 32,
                            ),
                          ),
                          GestureDetector(
                            onTap: player.togglePlayPause,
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
                              child: player.isLoadingTrack
                                  ? const Padding(
                                      padding: EdgeInsets.all(20),
                                      child: CircularProgressIndicator(
                                        color: Colors.black,
                                        strokeWidth: 2.8,
                                      ),
                                    )
                                  : Icon(
                                      player.isPlaying
                                          ? LucideIcons.pause
                                          : LucideIcons.play,
                                      color: Colors.black,
                                      size: 32,
                                    ),
                            ),
                          ),
                          IconButton(
                            onPressed: player.next,
                            icon: Icon(
                              LucideIcons.skipForward,
                              color: text,
                              size: 32,
                            ),
                          ),
                          IconButton(
                            onPressed: player.toggleRepeatOne,
                            icon: Icon(
                              player.repeatOne
                                  ? LucideIcons.repeat1
                                  : LucideIcons.repeat,
                              color: player.repeatOne ? accent : sub,
                              size: 22,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 20),

                      // Bottom quick action bar (Offline, Audio FX / EQ, Radio, Queue)
                      GlassContainer(
                        theme: theme,
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceAround,
                          children: [
                            _ActionChip(
                              icon: track.isDownloaded
                                  ? LucideIcons.cloudCheck
                                  : LucideIcons.download,
                              label: player.isDownloading(track.id)
                                  ? 'Bajando'
                                  : (track.isDownloaded ? 'Offline' : 'Bajar'),
                              color: track.isDownloaded ? accent : text,
                              onTap: () {
                                if (!track.isDownloaded && !player.isDownloading(track.id)) {
                                  player.downloadOffline(track);
                                }
                              },
                            ),
                            _ActionChip(
                              icon: LucideIcons.slidersVertical,
                              label: 'Audio',
                              color: (player.eqEnabled || player.loudnessGain > 0.01) ? accent : text,
                              onTap: () => AudioFxSheet.show(context, theme, player),
                            ),
                            _ActionChip(
                              icon: LucideIcons.radio,
                              label: 'Radio',
                              color: text,
                              onTap: () => player.startRadio(track),
                            ),
                            _ActionChip(
                              icon: LucideIcons.listMusic,
                              label: 'Cola (${player.queue.length})',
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

  void _showQueueSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: theme.effectiveSurface.withValues(alpha: 0.94),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(theme.config.cornerRadius)),
      ),
      builder: (ctx) => ListView.builder(
        padding: const EdgeInsets.all(16),
        itemCount: player.queue.length,
        itemBuilder: (_, i) {
          final t = player.queue[i];
          final isCurr = i == player.currentIndex;
          return ListTile(
            onTap: () {
              Navigator.pop(ctx);
              player.playTrack(t, contextQueue: player.queue);
            },
            leading: TrackArtwork(track: t, size: 44, radius: 8, theme: theme),
            title: Text(
              t.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: isCurr ? theme.effectiveAccent : theme.effectiveText,
                fontWeight: isCurr ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
            subtitle: Text(t.artist, style: TextStyle(color: theme.secondaryText, fontSize: 12)),
          );
        },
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
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: color, size: 17),
            const SizedBox(width: 4),
            Text(label, style: TextStyle(color: color, fontSize: 11.5, fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    );
  }
}
