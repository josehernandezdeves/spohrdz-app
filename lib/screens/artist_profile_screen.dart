import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/rust_bridge.dart';
import '../models/models.dart';
import '../player/audio_controller.dart';
import '../theme/theme_controller.dart';
import '../widgets/glass_widgets.dart';

class ArtistProfileScreen extends StatefulWidget {
  final ArtistCard artist;
  final ThemeController theme;
  final PlayerController player;
  final void Function(Track track) onOpenTrackMenu;

  const ArtistProfileScreen({
    super.key,
    required this.artist,
    required this.theme,
    required this.player,
    required this.onOpenTrackMenu,
  });

  @override
  State<ArtistProfileScreen> createState() => _ArtistProfileScreenState();
}

class _ArtistProfileScreenState extends State<ArtistProfileScreen> {
  List<Track> _tracks = [];
  List<ArtistCard> _related = [];
  bool _loading = true;
  bool _loadingMore = false;
  int _limit = 22;

  @override
  void initState() {
    super.initState();
    _loadProfile();
  }

  Future<void> _loadProfile() async {
    setState(() => _loading = true);
    try {
      final results = await Future.wait([
        RustEngine.instance.search(widget.artist.name, limit: _limit),
        if (widget.artist.id > 0)
          RustEngine.instance.getRelatedArtists(widget.artist.id, limit: 10)
        else
          Future.value(<ArtistCard>[]),
      ]);
      if (mounted) {
        setState(() {
          _tracks = results[0] as List<Track>;
          _related = results[1] as List<ArtistCard>;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore) return;
    setState(() => _loadingMore = true);
    _limit += 20;
    try {
      final more = await RustEngine.instance.search(widget.artist.name, limit: _limit);
      if (mounted) {
        setState(() {
          _tracks = more;
          _loadingMore = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  String _hdArtistPic(String url) {
    if (url.contains('dzcdn.net')) {
      return url.replaceFirst(RegExp(r'/\d+x\d+-'), '/500x500-');
    }
    return url;
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final text = theme.effectiveText;
    final sub = theme.secondaryText;
    final accent = theme.effectiveAccent;
    final pic = _hdArtistPic(widget.artist.pictureUrl);

    return AnimatedBuilder(
      animation: Listenable.merge([theme, widget.player]),
      builder: (context, _) {
        return Scaffold(
          backgroundColor: theme.effectiveBackground,
          body: SafeArea(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 48),
              children: [
                // Top bar
                Row(
                  children: [
                    GlassContainer(
                      theme: theme,
                      radiusOverride: 99,
                      padding: EdgeInsets.zero,
                      child: IconButton(
                        onPressed: () => Navigator.pop(context),
                        icon: Icon(LucideIcons.arrowLeft, color: text, size: 20),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Perfil de artista',
                        style: TextStyle(color: sub, fontSize: 13.5, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),

                // Artist Header
                Column(
                  children: [
                    Container(
                      width: 144,
                      height: 144,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: accent.withValues(alpha: 0.55), width: 2.5),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.4),
                            blurRadius: 24,
                            offset: const Offset(0, 10),
                          ),
                        ],
                      ),
                      child: ClipOval(
                        child: pic.isNotEmpty
                            ? CachedNetworkImage(
                                imageUrl: pic,
                                memCacheWidth: 360,
                                memCacheHeight: 360,
                                fit: BoxFit.cover,
                                placeholder: (_, __) => _placeholder(theme),
                                errorWidget: (_, __, ___) => _placeholder(theme),
                              )
                            : _placeholder(theme),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      widget.artist.name,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: text,
                        fontSize: 26,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.5,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: accent,
                            foregroundColor: Colors.black,
                            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
                          ),
                          onPressed: _tracks.isEmpty
                              ? null
                              : () => widget.player.playTrack(_tracks.first, contextQueue: _tracks),
                          icon: const Icon(LucideIcons.play, size: 18),
                          label: const Text('Reproducir', style: TextStyle(fontWeight: FontWeight.w700)),
                        ),
                        const SizedBox(width: 10),
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: text,
                            side: BorderSide(color: text.withValues(alpha: 0.25)),
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                          ),
                          onPressed: _tracks.isEmpty
                              ? null
                              : () => widget.player.startRadio(_tracks.first),
                          icon: Icon(LucideIcons.radio, color: accent, size: 18),
                          label: const Text('Radio'),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 24),

                // Tracks section
                Text(
                  'Canciones populares (${_tracks.length})',
                  style: TextStyle(color: text, fontSize: 17, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 10),
                if (_loading)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 40),
                    child: Center(child: CircularProgressIndicator(color: accent, strokeWidth: 2.5)),
                  )
                else ...[
                  GlassContainer(
                    theme: theme,
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Column(
                      children: _tracks.map((t) {
                        return TrackTile(
                          track: t,
                          theme: theme,
                          isCurrent: widget.player.currentTrack?.id == t.id,
                          isDownloading: widget.player.isDownloading(t.id),
                          onTap: () => widget.player.playTrack(t, contextQueue: _tracks),
                          onLike: () async {
                            final liked = await widget.player.toggleLike(t);
                            setState(() {
                              final idx = _tracks.indexWhere((x) => x.id == t.id);
                              if (idx >= 0) _tracks[idx] = _tracks[idx].copyWith(isLiked: liked);
                            });
                          },
                          onDownload: () async {
                            if (t.isDownloaded) return;
                            final updated = await widget.player.downloadOffline(t);
                            if (updated != null && mounted) {
                              setState(() {
                                final idx = _tracks.indexWhere((x) => x.id == t.id);
                                if (idx >= 0) _tracks[idx] = updated;
                              });
                            }
                          },
                          onMore: () => widget.onOpenTrackMenu(t),
                        );
                      }).toList(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (_limit < 60)
                    Center(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: text,
                          side: BorderSide(color: text.withValues(alpha: 0.22)),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(99)),
                        ),
                        onPressed: _loadingMore ? null : _loadMore,
                        icon: _loadingMore
                            ? SizedBox(
                                width: 15,
                                height: 15,
                                child: CircularProgressIndicator(strokeWidth: 2, color: accent),
                              )
                            : Icon(LucideIcons.plus, size: 17, color: accent),
                        label: Text(_loadingMore ? 'Cargando...' : 'Ver más canciones'),
                      ),
                    ),
                ],

                // Related Artists
                if (_related.isNotEmpty) ...[
                  const SizedBox(height: 26),
                  Text(
                    'Artistas similares',
                    style: TextStyle(color: text, fontSize: 17, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 132,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: _related.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 14),
                      itemBuilder: (_, i) {
                        final rel = _related[i];
                        return GestureDetector(
                          onTap: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => ArtistProfileScreen(
                                  artist: rel,
                                  theme: theme,
                                  player: widget.player,
                                  onOpenTrackMenu: widget.onOpenTrackMenu,
                                ),
                              ),
                            );
                          },
                          child: SizedBox(
                            width: 96,
                            child: Column(
                              children: [
                                ClipOval(
                                  child: rel.pictureUrl.isNotEmpty
                                      ? CachedNetworkImage(
                                          imageUrl: rel.pictureUrl,
                                          width: 86,
                                          height: 86,
                                          memCacheWidth: 200,
                                          memCacheHeight: 200,
                                          fit: BoxFit.cover,
                                          placeholder: (_, __) => _placeholder(theme),
                                          errorWidget: (_, __, ___) => _placeholder(theme),
                                        )
                                      : SizedBox(
                                          width: 86,
                                          height: 86,
                                          child: _placeholder(theme),
                                        ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  rel.name,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: text,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _placeholder(ThemeController theme) {
    return Container(
      color: theme.effectiveSurface,
      alignment: Alignment.center,
      child: Icon(LucideIcons.user, color: theme.secondaryText, size: 32),
    );
  }
}
