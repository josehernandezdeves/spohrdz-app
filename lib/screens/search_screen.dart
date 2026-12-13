import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/rust_bridge.dart';
import '../models/models.dart';
import '../player/audio_controller.dart';
import '../theme/theme_controller.dart';
import '../widgets/glass_widgets.dart';
import '../widgets/shazam_sheet.dart';
import 'artist_profile_screen.dart';

class SearchScreen extends StatefulWidget {
  final ThemeController theme;
  final PlayerController player;
  final void Function(Track track) onOpenTrackMenu;

  const SearchScreen({
    super.key,
    required this.theme,
    required this.player,
    required this.onOpenTrackMenu,
  });

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final TextEditingController _controller = TextEditingController();
  List<Track> _results = [];
  List<ArtistCard> _artists = [];
  List<String> _history = [];
  bool _searching = false;
  bool _loadingMore = false;
  int _resultLimit = 18;
  String _activeQuery = '';
  String? _error;

  static const _quickGenres = [
    'Indie Rock',
    'Synthwave',
    'Lo-Fi',
    'Pop',
    'Reggaeton',
    'R&B',
    'Hip-Hop',
    'Rock en Español',
    'Electronic',
    'Jazz',
  ];

  @override
  void initState() {
    super.initState();
    _loadHistory();
  }

  Future<void> _loadHistory() async {
    try {
      final h = await RustEngine.instance.getSearchHistory();
      if (mounted) setState(() => _history = h);
    } catch (_) {}
  }

  Future<void> _runSearch(String query) async {
    final q = query.trim();
    if (q.isEmpty) return;
    _controller.text = q;
    FocusScope.of(context).unfocus();
    setState(() {
      _searching = true;
      _error = null;
      _activeQuery = q;
      _resultLimit = 18;
    });

    try {
      final both = await Future.wait([
        RustEngine.instance.search(q, limit: _resultLimit),
        RustEngine.instance.searchArtists(q, limit: 6).catchError((_) => <ArtistCard>[]),
      ]);
      if (mounted) {
        setState(() {
          _results = both[0] as List<Track>;
          _artists = both[1] as List<ArtistCard>;
          _searching = false;
        });
      }
      _loadHistory();
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'Error al buscar: $e';
          _searching = false;
        });
      }
    }
  }

  Future<void> _loadMoreResults() async {
    if (_loadingMore || _activeQuery.isEmpty) return;
    setState(() => _loadingMore = true);
    _resultLimit += 20;
    try {
      final more = await RustEngine.instance.search(_activeQuery, limit: _resultLimit);
      if (mounted) {
        setState(() {
          _results = more;
          _loadingMore = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final text = theme.effectiveText;
    final sub = theme.secondaryText;
    final accent = theme.effectiveAccent;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 160),
      children: [
        Text(
          'Buscar',
          style: TextStyle(
            color: text,
            fontSize: 26,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.5,
          ),
        ),
        const SizedBox(height: 12),

        GlassContainer(
          theme: theme,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
          child: Row(
            children: [
              Icon(
                LucideIcons.search,
                color: accent,
                size: 20,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _controller,
                  style: TextStyle(color: text, fontSize: 15),
                  cursorColor: accent,
                  textInputAction: TextInputAction.search,
                  onSubmitted: _runSearch,
                  decoration: InputDecoration(
                    hintText: 'Canciones, artistas o géneros...',
                    hintStyle: TextStyle(color: sub),
                    border: InputBorder.none,
                  ),
                ),
              ),
              if (_controller.text.isNotEmpty)
                IconButton(
                  onPressed: () {
                    _controller.clear();
                    setState(() {
                      _results = [];
                      _artists = [];
                      _activeQuery = '';
                      _error = null;
                    });
                  },
                  icon: Icon(LucideIcons.x, color: sub, size: 18),
                ),
              IconButton(
                tooltip: 'Identificar canción (Shazam)',
                onPressed: () {
                  FocusScope.of(context).unfocus();
                  showModalBottomSheet(
                    context: context,
                    backgroundColor: theme.effectiveSurface,
                    isScrollControlled: true,
                    shape: const RoundedRectangleBorder(
                      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
                    ),
                    builder: (_) => ShazamSheet(
                      theme: theme,
                      player: widget.player,
                      onSearchQuery: (q) => _runSearch(q),
                    ),
                  );
                },
                icon: Icon(LucideIcons.audioLines, color: accent, size: 20),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        if (_searching)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 48),
            child: Center(
              child: CircularProgressIndicator(color: accent, strokeWidth: 2.5),
            ),
          )
        else if (_error != null)
          GlassContainer(
            theme: theme,
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Icon(LucideIcons.circleAlert, color: Colors.redAccent),
                const SizedBox(width: 10),
                Expanded(child: Text(_error!, style: TextStyle(color: text))),
              ],
            ),
          )
        else if (_results.isNotEmpty || _artists.isNotEmpty) ...[
          if (_artists.isNotEmpty) ...[
            Row(
              children: [
                Icon(LucideIcons.users, color: accent, size: 16),
                const SizedBox(width: 6),
                Text(
                  'Artistas',
                  style: TextStyle(color: text, fontSize: 15, fontWeight: FontWeight.w700),
                ),
              ],
            ),
            const SizedBox(height: 10),
            SizedBox(
              height: 120,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _artists.length,
                separatorBuilder: (_, __) => const SizedBox(width: 12),
                itemBuilder: (_, i) {
                  final artist = _artists[i];
                  return GestureDetector(
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => ArtistProfileScreen(
                            artist: artist,
                            theme: theme,
                            player: widget.player,
                            onOpenTrackMenu: widget.onOpenTrackMenu,
                          ),
                        ),
                      );
                    },
                    child: SizedBox(
                      width: 88,
                      child: Column(
                        children: [
                          ClipOval(
                            child: artist.pictureUrl.isNotEmpty
                                ? CachedNetworkImage(
                                    imageUrl: artist.pictureUrl,
                                    width: 78,
                                    height: 78,
                                    memCacheWidth: 180,
                                    memCacheHeight: 180,
                                    fit: BoxFit.cover,
                                    placeholder: (_, __) => Container(
                                      width: 78,
                                      height: 78,
                                      color: theme.effectiveSurface,
                                      child: Icon(LucideIcons.user, color: sub),
                                    ),
                                    errorWidget: (_, __, ___) => Container(
                                      width: 78,
                                      height: 78,
                                      color: theme.effectiveSurface,
                                      child: Icon(LucideIcons.user, color: sub),
                                    ),
                                  )
                                : Container(
                                    width: 78,
                                    height: 78,
                                    color: theme.effectiveSurface,
                                    child: Icon(LucideIcons.user, color: sub),
                                  ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            artist.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: TextStyle(color: text, fontSize: 12, fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 14),
          ],
          Row(
            children: [
              Icon(LucideIcons.music, color: accent, size: 16),
              const SizedBox(width: 6),
              Text(
                'Canciones (${_results.length})',
                style: TextStyle(color: sub, fontSize: 12.5, fontWeight: FontWeight.w600),
              ),
            ],
          ),
          const SizedBox(height: 8),
          GlassContainer(
            theme: theme,
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              children: _results.map((t) {
                return TrackTile(
                  track: t,
                  theme: theme,
                  isCurrent: widget.player.currentTrack?.id == t.id,
                  isDownloading: widget.player.isDownloading(t.id),
                  onTap: () => widget.player.startRadio(t),
                  onLike: () async {
                    final liked = await widget.player.toggleLike(t);
                    setState(() {
                      final idx = _results.indexWhere((x) => x.id == t.id);
                      if (idx >= 0) _results[idx] = _results[idx].copyWith(isLiked: liked);
                    });
                  },
                  onDownload: () async {
                    if (t.isDownloaded) return;
                    final updated = await widget.player.downloadOffline(t);
                    if (updated != null && mounted) {
                      setState(() {
                        final idx = _results.indexWhere((x) => x.id == t.id);
                        if (idx >= 0) _results[idx] = updated;
                      });
                    }
                  },
                  onMore: () => widget.onOpenTrackMenu(t),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 14),
          if (_resultLimit < 60)
            Center(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: text,
                  side: BorderSide(color: text.withValues(alpha: 0.22)),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(99)),
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                ),
                onPressed: _loadingMore ? null : _loadMoreResults,
                icon: _loadingMore
                    ? SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(strokeWidth: 2, color: accent),
                      )
                    : Icon(LucideIcons.plus, size: 17, color: accent),
                label: Text(_loadingMore ? 'Cargando más...' : 'Ver más resultados'),
              ),
            ),
        ] else ...[
          if (_history.isNotEmpty) ...[
            Text(
              'Búsquedas recientes',
              style: TextStyle(color: text, fontSize: 15, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: _history.map((q) {
                return GestureDetector(
                  onTap: () => _runSearch(q),
                  child: GlassContainer(
                    theme: theme,
                    radiusOverride: 99,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(LucideIcons.history,
                            size: 14, color: sub),
                        const SizedBox(width: 6),
                        Text(q, style: TextStyle(color: text, fontSize: 13)),
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 22),
          ],
          Text(
            'Explorar por género',
            style: TextStyle(color: text, fontSize: 15, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 10),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: _quickGenres.length,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              childAspectRatio: 2.6,
              crossAxisSpacing: 10,
              mainAxisSpacing: 10,
            ),
            itemBuilder: (_, i) {
              final g = _quickGenres[i];
              return GestureDetector(
                onTap: () => _runSearch('best $g songs'),
                child: GlassContainer(
                  theme: theme,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  child: Row(
                    children: [
                      Icon(LucideIcons.disc3,
                          color: accent, size: 22),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          g,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: text,
                            fontWeight: FontWeight.w600,
                            fontSize: 13.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      ],
    );
  }
}
