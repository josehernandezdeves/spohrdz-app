import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/rust_bridge.dart';
import '../models/models.dart';
import '../player/audio_controller.dart';
import '../services/daily_playlist_service.dart';
import '../theme/theme_controller.dart';
import '../widgets/daily_playlist_sheet.dart';
import '../widgets/glass_widgets.dart';

class HomeScreen extends StatefulWidget {
  final ThemeController theme;
  final PlayerController player;
  final void Function(int tabIndex) onNavigateTab;
  final void Function(Track track) onOpenTrackMenu;
  final VoidCallback onOpenTasteSurvey;

  const HomeScreen({
    super.key,
    required this.theme,
    required this.player,
    required this.onNavigateTab,
    required this.onOpenTrackMenu,
    required this.onOpenTasteSurvey,
  });

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  HomeFeed _feed = const HomeFeed();
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadFeed();
    widget.player.librarySyncVersion.addListener(_loadFeed);
  }

  @override
  void dispose() {
    widget.player.librarySyncVersion.removeListener(_loadFeed);
    super.dispose();
  }

  Future<void> _loadFeed() async {
    setState(() => _loading = true);
    try {
      final feed = await RustEngine.instance.getHomeFeed();
      DailyPlaylistService.instance.ensureDailyPlaylistsLoaded(existingFeed: feed);
      if (mounted) {
        setState(() {
          _feed = feed;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _greeting() {
    final h = DateTime.now().hour;
    if (h < 12) return 'Buenos días';
    if (h < 19) return 'Buenas tardes';
    return 'Buenas noches';
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final text = theme.effectiveText;
    final sub = theme.secondaryText;
    final accent = theme.effectiveAccent;

    return RefreshIndicator(
      onRefresh: _loadFeed,
      color: accent,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 160),
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _greeting(),
                      style: TextStyle(
                        color: text,
                        fontSize: 26,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.5,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _feed.topGenres.isNotEmpty
                          ? 'Afinidad: ${_feed.topGenres.take(3).join(' · ')}'
                          : 'Tu perfil musical local en este dispositivo',
                      style: TextStyle(color: sub, fontSize: 12.5),
                    ),
                  ],
                ),
              ),
              GlassContainer(
                theme: theme,
                radiusOverride: 99,
                padding: EdgeInsets.zero,
                child: IconButton(
                  onPressed: widget.onOpenTasteSurvey,
                  icon: Icon(
                    LucideIcons.sparkles,
                    color: accent,
                    size: 20,
                  ),
                  tooltip: 'Elegir artistas favoritos',
                ),
              ),
              const SizedBox(width: 8),
              GlassContainer(
                theme: theme,
                radiusOverride: 99,
                padding: EdgeInsets.zero,
                child: IconButton(
                  onPressed: () => widget.onNavigateTab(3),
                  icon: Icon(
                    LucideIcons.palette,
                    color: accent,
                    size: 20,
                  ),
                  tooltip: 'Estudio de Tema',
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),

          // Daily Playlists (Morning / Afternoon / Night)
          AnimatedBuilder(
            animation: DailyPlaylistService.instance,
            builder: (context, _) {
              final svc = DailyPlaylistService.instance;
              final activeSlot = svc.currentSlot;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(LucideIcons.sunMoon, color: accent, size: 18),
                      const SizedBox(width: 8),
                      Text(
                        'Tus 3 Playlists Diarias',
                        style: TextStyle(color: text, fontSize: 17, fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    height: 132,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: DailySlot.values.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 12),
                      itemBuilder: (context, i) {
                        final slot = DailySlot.values[i];
                        final pl = svc.getSlot(slot);
                        final isNow = slot == activeSlot;
                        final busy = svc.isGenerating(slot);
                        final icon = slot == DailySlot.morning
                            ? LucideIcons.sunrise
                            : (slot == DailySlot.afternoon ? LucideIcons.sun : LucideIcons.moon);
                        final label = slot == DailySlot.morning
                            ? 'Mañana'
                            : (slot == DailySlot.afternoon ? 'Tarde' : 'Noche');

                        return GestureDetector(
                          onTap: () => DailyPlaylistSheet.show(
                            context,
                            slot: slot,
                            theme: theme,
                            player: widget.player,
                            onOpenTrackMenu: widget.onOpenTrackMenu,
                          ),
                          child: Container(
                            width: 210,
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: isNow
                                  ? accent.withValues(alpha: 0.16)
                                  : theme.effectiveSurface.withValues(alpha: 0.72),
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(
                                color: isNow ? accent.withValues(alpha: 0.6) : text.withValues(alpha: 0.1),
                                width: isNow ? 1.4 : 1,
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Icon(icon, color: accent, size: 18),
                                    const SizedBox(width: 7),
                                    Text(
                                      label,
                                      style: TextStyle(color: text, fontWeight: FontWeight.w800, fontSize: 15),
                                    ),
                                    const Spacer(),
                                    if (isNow)
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: accent,
                                          borderRadius: BorderRadius.circular(8),
                                        ),
                                        child: const Text(
                                          'AHORA',
                                          style: TextStyle(color: Colors.black, fontSize: 9.5, fontWeight: FontWeight.w900),
                                        ),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  busy
                                      ? 'Generando mezcla...'
                                      : (pl?.subtitle ?? 'Toca para ver o regenerar'),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: sub, fontSize: 12, height: 1.25),
                                ),
                                const Spacer(),
                                Row(
                                  children: [
                                    Text(
                                      pl != null ? '${pl.tracks.length} canciones' : 'Listo',
                                      style: TextStyle(color: accent, fontSize: 11.5, fontWeight: FontWeight.w700),
                                    ),
                                    const Spacer(),
                                    if (pl != null && pl.tracks.isNotEmpty)
                                      GestureDetector(
                                        onTap: () => widget.player.playTrack(
                                          pl.tracks.first,
                                          contextQueue: pl.tracks,
                                        ),
                                        child: Container(
                                          padding: const EdgeInsets.all(6),
                                          decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
                                          child: const Icon(LucideIcons.play, size: 13, color: Colors.black),
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 18),

          // Quick access grid
          Row(
            children: [
              Expanded(
                child: _QuickCard(
                  theme: theme,
                  icon: LucideIcons.heart,
                  title: 'Favoritos',
                  subtitle: '${_feed.liked.length} canciones',
                  onTap: () => widget.onNavigateTab(2),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _QuickCard(
                  theme: theme,
                  icon: LucideIcons.cloudCheck,
                  title: 'Offline',
                  subtitle: 'Sin internet',
                  onTap: () => widget.onNavigateTab(2),
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),

          if (_loading)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 48),
              child: Center(
                child: CircularProgressIndicator(color: accent, strokeWidth: 2.5),
              ),
            )
          else ...[
            if (_feed.recent.isNotEmpty) ...[
              _sectionHeader('Escuchado recientemente', theme),
              const SizedBox(height: 10),
              SizedBox(
                height: 184,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: _feed.recent.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 12),
                  itemBuilder: (_, i) {
                    final t = _feed.recent[i];
                    return _SquareTrackCard(
                      track: t,
                      theme: theme,
                      onTap: () => widget.player.startRadio(t),
                    );
                  },
                ),
              ),
              const SizedBox(height: 24),
            ],

            if (_feed.mixes.isNotEmpty) ...[
              _sectionHeader('Tus Mixes por Género', theme),
              const SizedBox(height: 10),
              SizedBox(
                height: 162,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: _feed.mixes.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 12),
                  itemBuilder: (_, i) {
                    final mix = _feed.mixes[i];
                    return GestureDetector(
                      onTap: () {
                        if (mix.tracks.isNotEmpty) {
                          widget.player.playTrack(mix.tracks.first, contextQueue: mix.tracks);
                        }
                      },
                      child: SizedBox(
                        width: 210,
                        child: GlassContainer(
                          theme: theme,
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    LucideIcons.sparkles,
                                    color: accent,
                                    size: 18,
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      mix.genre.toUpperCase(),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: accent,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: 1.0,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Text(
                                mix.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: text,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                mix.subtitle,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: sub, fontSize: 12),
                              ),
                              const Spacer(),
                              Row(
                                children: [
                                  Icon(
                                    LucideIcons.circlePlay,
                                    color: accent,
                                    size: 26,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    '${mix.tracks.length} canciones',
                                    style: TextStyle(color: sub, fontSize: 12),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 24),
            ],

            _sectionHeader('Recomendado para ti', theme),
            const SizedBox(height: 8),
            if (_feed.recommended.isEmpty)
              GlassContainer(
                theme: theme,
                padding: const EdgeInsets.all(20),
                child: Column(
                  children: [
                    Icon(
                      LucideIcons.compass,
                      color: accent,
                      size: 36,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'Empieza buscando tus artistas o canciones favoritas para entrenar tu recomendador local.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: sub, fontSize: 13.5),
                    ),
                    const SizedBox(height: 14),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: accent,
                        foregroundColor: Colors.black,
                      ),
                      onPressed: () => widget.onNavigateTab(1),
                      icon: Icon(LucideIcons.search, size: 18),
                      label: const Text('Explorar música'),
                    ),
                  ],
                ),
              )
            else
              GlassContainer(
                theme: theme,
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Column(
                  children: _feed.recommended.map((t) {
                    return TrackTile(
                      track: t,
                      theme: theme,
                      isCurrent: widget.player.currentTrack?.id == t.id,
                      isDownloading: widget.player.isDownloading(t.id),
                      onTap: () => widget.player.startRadio(t),
                      onLike: () async {
                        await widget.player.toggleLike(t);
                        _loadFeed();
                      },
                      onDownload: () async {
                        if (t.isDownloaded) return;
                        await widget.player.downloadOffline(t);
                        _loadFeed();
                      },
                      onMore: () => widget.onOpenTrackMenu(t),
                    );
                  }).toList(),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _sectionHeader(String title, ThemeController theme) {
    return Text(
      title,
      style: TextStyle(
        color: theme.effectiveText,
        fontSize: 18,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.3,
      ),
    );
  }
}

class _QuickCard extends StatelessWidget {
  final ThemeController theme;
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _QuickCard({
    required this.theme,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: GlassContainer(
        theme: theme,
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: theme.effectiveAccent.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, color: theme.effectiveAccent, size: 20),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: theme.effectiveText,
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                    ),
                  ),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: theme.secondaryText, fontSize: 11.5),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SquareTrackCard extends StatelessWidget {
  final Track track;
  final ThemeController theme;
  final VoidCallback onTap;

  const _SquareTrackCard({
    required this.track,
    required this.theme,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        width: 134,
        child: GlassContainer(
          theme: theme,
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TrackArtwork(
                track: track,
                size: 114,
                radius: (theme.config.cornerRadius * 0.65).clamp(8, 16),
                theme: theme,
              ),
              const SizedBox(height: 8),
              Text(
                track.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: theme.effectiveText,
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                ),
              ),
              Text(
                track.artist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: theme.secondaryText, fontSize: 11.5),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
