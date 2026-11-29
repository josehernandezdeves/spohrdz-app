import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/rust_bridge.dart';
import '../models/models.dart';
import '../theme/theme_controller.dart';
import '../widgets/glass_widgets.dart';

class OnboardingScreen extends StatefulWidget {
  final ThemeController theme;
  final VoidCallback onFinished;

  const OnboardingScreen({
    super.key,
    required this.theme,
    required this.onFinished,
  });

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  Timer? _debounce;

  List<ArtistCard> _artists = [];
  final Map<int, ArtistCard> _selected = {};
  final Set<int> _expandedIds = {};
  bool _loading = true;
  bool _saving = false;
  String? _statusHint;

  @override
  void initState() {
    super.initState();
    _loadInitialArtists();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadInitialArtists() async {
    setState(() => _loading = true);
    try {
      final seeds = await RustEngine.instance.getSeedArtists(limit: 24);
      if (mounted) {
        setState(() {
          _artists = seeds;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _onSearchChanged(String value) {
    _debounce?.cancel();
    final q = value.trim();
    if (q.isEmpty) {
      _loadInitialArtists();
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 350), () async {
      if (!mounted) return;
      setState(() => _loading = true);
      try {
        final found = await RustEngine.instance.searchArtists(q, limit: 18);
        if (mounted) {
          setState(() {
            _artists = found;
            _loading = false;
          });
        }
      } catch (_) {
        if (mounted) setState(() => _loading = false);
      }
    });
  }

  Future<void> _toggleArtist(ArtistCard artist, int tappedIndex) async {
    final already = _selected.containsKey(artist.id);
    setState(() {
      if (already) {
        _selected.remove(artist.id);
      } else {
        _selected[artist.id] = artist;
      }
    });

    // Spotify-style dynamic expansion: when selecting an artist, fetch similar artists
    // and insert them right after the current row!
    if (!already && !_expandedIds.contains(artist.id)) {
      _expandedIds.add(artist.id);
      try {
        final related = await RustEngine.instance.getRelatedArtists(artist.id, limit: 6);
        if (!mounted || related.isEmpty) return;

        final existingIds = _artists.map((a) => a.id).toSet();
        final fresh = related.where((a) => !existingIds.contains(a.id)).toList();
        if (fresh.isEmpty) return;

        setState(() {
          // Insert after the end of the tapped row (3 columns) so it expands smoothly below
          final rowEnd = ((tappedIndex ~/ 3) + 1) * 3;
          final insertAt = rowEnd.clamp(0, _artists.length);
          _artists.insertAll(insertAt, fresh);
          _statusHint = 'Agregamos artistas similares a ${artist.name}';
        });
      } catch (_) {}
    }
  }

  Future<void> _finish({bool skip = false}) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      if (!skip && _selected.isNotEmpty) {
        final names = _selected.values.map((a) => a.name).toList();
        await RustEngine.instance.completeOnboarding(names);
      }
    } catch (_) {}
    if (mounted) {
      widget.onFinished();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final text = theme.effectiveText;
    final sub = theme.secondaryText;
    final accent = theme.effectiveAccent;
    final count = _selected.length;
    final canContinue = count >= 3;

    return Scaffold(
      backgroundColor: theme.effectiveBackground,
      body: SafeArea(
        child: Column(
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 14, 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Elige 3 o más artistas',
                          style: TextStyle(
                            color: text,
                            fontSize: 23,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.4,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _statusHint ??
                              'Toca tus favoritos y aparecerán artistas similares para personalizar tu música.',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: sub, fontSize: 12.5),
                        ),
                      ],
                    ),
                  ),
                  TextButton(
                    onPressed: _saving ? null : () => _finish(skip: true),
                    child: Text('Omitir', style: TextStyle(color: sub, fontSize: 13)),
                  ),
                ],
              ),
            ),

            // Search bar
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
              child: GlassContainer(
                theme: theme,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                child: Row(
                  children: [
                    Icon(LucideIcons.search, color: accent, size: 19),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _searchCtrl,
                        onChanged: _onSearchChanged,
                        style: TextStyle(color: text, fontSize: 14.5),
                        cursorColor: accent,
                        decoration: InputDecoration(
                          hintText: 'Buscar artistas...',
                          hintStyle: TextStyle(color: sub),
                          border: InputBorder.none,
                        ),
                      ),
                    ),
                    if (_searchCtrl.text.isNotEmpty)
                      IconButton(
                        onPressed: () {
                          _searchCtrl.clear();
                          _loadInitialArtists();
                        },
                        icon: Icon(LucideIcons.x, color: sub, size: 18),
                      ),
                  ],
                ),
              ),
            ),

            // Selected chips preview (if any)
            if (_selected.isNotEmpty)
              SizedBox(
                height: 36,
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  scrollDirection: Axis.horizontal,
                  itemCount: _selected.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 6),
                  itemBuilder: (_, i) {
                    final a = _selected.values.elementAt(i);
                    return GestureDetector(
                      onTap: () => setState(() => _selected.remove(a.id)),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: 0.18),
                          borderRadius: BorderRadius.circular(99),
                          border: Border.all(color: accent.withValues(alpha: 0.55)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(a.name,
                                style: TextStyle(
                                    color: text, fontSize: 12, fontWeight: FontWeight.w600)),
                            const SizedBox(width: 5),
                            Icon(LucideIcons.x, size: 13, color: accent),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),

            const SizedBox(height: 8),

            // Artist circular grid (3 columns)
            Expanded(
              child: _loading
                  ? Center(child: CircularProgressIndicator(color: accent, strokeWidth: 2.5))
                  : _artists.isEmpty
                      ? Center(
                          child: Text(
                            'No encontramos artistas con ese nombre.',
                            style: TextStyle(color: sub),
                          ),
                        )
                      : GridView.builder(
                          padding: const EdgeInsets.fromLTRB(14, 6, 14, 24),
                          itemCount: _artists.length,
                          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 3,
                            childAspectRatio: 0.80,
                            crossAxisSpacing: 10,
                            mainAxisSpacing: 14,
                          ),
                          itemBuilder: (_, i) {
                            final artist = _artists[i];
                            final isSel = _selected.containsKey(artist.id);
                            return _ArtistBubble(
                              artist: artist,
                              selected: isSel,
                              theme: theme,
                              onTap: () => _toggleArtist(artist, i),
                            );
                          },
                        ),
            ),

            // Bottom action bar
            Container(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
              decoration: BoxDecoration(
                color: theme.effectiveSurface.withValues(alpha: 0.92),
                border: Border(top: BorderSide(color: text.withValues(alpha: 0.08))),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      canContinue
                          ? '$count artistas seleccionados'
                          : 'Elige ${3 - count} más para continuar',
                      style: TextStyle(
                        color: canContinue ? text : sub,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: canContinue ? accent : theme.effectiveSurface,
                      foregroundColor: canContinue ? Colors.black : sub,
                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(99)),
                    ),
                    onPressed: (canContinue && !_saving) ? () => _finish() : null,
                    icon: _saving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black),
                          )
                        : const Icon(LucideIcons.sparkles, size: 17),
                    label: Text(
                      _saving ? 'Preparando...' : 'Listo',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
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

class _ArtistBubble extends StatelessWidget {
  final ArtistCard artist;
  final bool selected;
  final ThemeController theme;
  final VoidCallback onTap;

  const _ArtistBubble({
    required this.artist,
    required this.selected,
    required this.theme,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final accent = theme.effectiveAccent;
    final text = theme.effectiveText;

    return GestureDetector(
      onTap: onTap,
      child: Column(
        children: [
          Expanded(
            child: AspectRatio(
              aspectRatio: 1,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    padding: EdgeInsets.all(selected ? 3 : 0),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: selected ? accent : text.withValues(alpha: 0.14),
                        width: selected ? 2.5 : 1,
                      ),
                    ),
                    child: ClipOval(
                      child: artist.pictureUrl.isNotEmpty
                          ? CachedNetworkImage(
                              imageUrl: artist.pictureUrl,
                              memCacheWidth: 200,
                              memCacheHeight: 200,
                              fit: BoxFit.cover,
                              fadeInDuration: const Duration(milliseconds: 120),
                              placeholder: (_, __) => _placeholder(),
                              errorWidget: (_, __, ___) => _placeholder(),
                            )
                          : _placeholder(),
                    ),
                  ),
                  if (selected)
                    Positioned(
                      right: 2,
                      bottom: 2,
                      child: Container(
                        width: 24,
                        height: 24,
                        decoration: BoxDecoration(
                          color: accent,
                          shape: BoxShape.circle,
                          border: Border.all(color: theme.effectiveBackground, width: 2),
                        ),
                        child: const Icon(LucideIcons.check, color: Colors.black, size: 14),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            artist.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: selected ? accent : text,
              fontSize: 12,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  Widget _placeholder() {
    return Container(
      color: theme.effectiveSurface,
      alignment: Alignment.center,
      child: Icon(LucideIcons.user, color: theme.secondaryText, size: 28),
    );
  }
}
