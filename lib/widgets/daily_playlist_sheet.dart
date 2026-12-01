import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/rust_bridge.dart';
import '../models/models.dart';
import '../player/audio_controller.dart';
import '../services/daily_playlist_service.dart';
import '../theme/theme_controller.dart';
import '../widgets/glass_widgets.dart';

class DailyPlaylistSheet extends StatefulWidget {
  final DailySlot slot;
  final ThemeController theme;
  final PlayerController player;
  final void Function(Track track) onOpenTrackMenu;

  const DailyPlaylistSheet({
    super.key,
    required this.slot,
    required this.theme,
    required this.player,
    required this.onOpenTrackMenu,
  });

  static Future<void> show(
    BuildContext context, {
    required DailySlot slot,
    required ThemeController theme,
    required PlayerController player,
    required void Function(Track track) onOpenTrackMenu,
  }) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => DailyPlaylistSheet(
        slot: slot,
        theme: theme,
        player: player,
        onOpenTrackMenu: onOpenTrackMenu,
      ),
    );
  }

  @override
  State<DailyPlaylistSheet> createState() => _DailyPlaylistSheetState();
}

class _DailyPlaylistSheetState extends State<DailyPlaylistSheet> {
  Future<void> _openRegenerateMenu() async {
    final theme = widget.theme;
    final accent = theme.effectiveAccent;
    final text = theme.effectiveText;
    final sub = theme.secondaryText;

    await showModalBottomSheet(
      context: context,
      backgroundColor: theme.effectiveSurface.withValues(alpha: 0.97),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Regenerar playlist',
                style: TextStyle(color: text, fontSize: 17, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 6),
              Text(
                'Elige cómo quieres rearmar este mix del día:',
                style: TextStyle(color: sub, fontSize: 12.5),
              ),
              const SizedBox(height: 12),
              ListTile(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                leading: Icon(LucideIcons.shuffle, color: accent),
                title: Text('Aleatorio (Mis gustos)', style: TextStyle(color: text, fontWeight: FontWeight.w600)),
                subtitle: Text('Nueva mezcla con tus escuchados y favoritas', style: TextStyle(color: sub, fontSize: 12)),
                onTap: () async {
                  Navigator.pop(ctx);
                  await DailyPlaylistService.instance.regenerateRandom(widget.slot);
                },
              ),
              ListTile(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                leading: Icon(LucideIcons.sparkles, color: accent),
                title: Text('Elegir estilo / género', style: TextStyle(color: text, fontWeight: FontWeight.w600)),
                subtitle: Text('Adapta el mix al género que te apetezca', style: TextStyle(color: sub, fontSize: 12)),
                onTap: () {
                  Navigator.pop(ctx);
                  _openGenrePicker();
                },
              ),
              ListTile(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                leading: Icon(LucideIcons.disc3, color: accent),
                title: Text('Basada en una canción (Vibe)', style: TextStyle(color: text, fontWeight: FontWeight.w600)),
                subtitle: Text('Genera el mix según el estilo y artista de un tema', style: TextStyle(color: sub, fontSize: 12)),
                onTap: () {
                  Navigator.pop(ctx);
                  _openSongVibePicker();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openGenrePicker() async {
    final theme = widget.theme;
    final accent = theme.effectiveAccent;
    final text = theme.effectiveText;
    final sub = theme.secondaryText;

    await showModalBottomSheet(
      context: context,
      backgroundColor: theme.effectiveSurface.withValues(alpha: 0.97),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Elige un estilo o género', style: TextStyle(color: text, fontSize: 17, fontWeight: FontWeight.w800)),
              const SizedBox(height: 6),
              Text('Se regenerará tu playlist con ese sonido.', style: TextStyle(color: sub, fontSize: 12.5)),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: DailyPlaylistService.availableGenres.map((genre) {
                  return ActionChip(
                    backgroundColor: accent.withValues(alpha: 0.16),
                    side: BorderSide(color: accent.withValues(alpha: 0.4)),
                    label: Text(genre, style: TextStyle(color: text, fontWeight: FontWeight.w600)),
                    onPressed: () async {
                      Navigator.pop(ctx);
                      await DailyPlaylistService.instance.regenerateByGenre(widget.slot, genre);
                    },
                  );
                }).toList(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openSongVibePicker() async {
    final theme = widget.theme;
    final accent = theme.effectiveAccent;
    final text = theme.effectiveText;
    final sub = theme.secondaryText;

    final searchCtrl = TextEditingController();
    List<Track> initialSongs = [];
    try {
      final f = await RustEngine.instance.getHomeFeed();
      final byId = <String, Track>{};
      for (final t in [...f.recent, ...f.liked]) {
        byId[t.id] = t;
      }
      initialSongs = byId.values.take(25).toList();
    } catch (_) {}

    if (!mounted) return;
    List<Track> shownSongs = List.from(initialSongs);
    bool searching = false;

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => Container(
          height: MediaQuery.of(ctx).size.height * 0.78,
          decoration: BoxDecoration(
            color: theme.effectiveSurface.withValues(alpha: 0.97),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
          ),
          child: Column(
            children: [
              const SizedBox(height: 12),
              Container(
                width: 44,
                height: 4,
                decoration: BoxDecoration(
                  color: text.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 14, 18, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Elegir canción para la vibe',
                      style: TextStyle(color: text, fontSize: 17, fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'El mix se generará según el género, estilo y artista de la canción que escojas.',
                      style: TextStyle(color: sub, fontSize: 12),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: searchCtrl,
                      style: TextStyle(color: text, fontSize: 14),
                      onSubmitted: (q) async {
                        if (q.trim().isEmpty) {
                          setModalState(() => shownSongs = List.from(initialSongs));
                          return;
                        }
                        setModalState(() => searching = true);
                        try {
                          final res = await RustEngine.instance.search(q.trim(), limit: 15);
                          setModalState(() {
                            shownSongs = res;
                            searching = false;
                          });
                        } catch (_) {
                          setModalState(() => searching = false);
                        }
                      },
                      decoration: InputDecoration(
                        hintText: 'Buscar canción o artista y presionar Enter...',
                        hintStyle: TextStyle(color: sub.withValues(alpha: 0.55), fontSize: 13),
                        prefixIcon: Icon(LucideIcons.search, color: sub, size: 18),
                        suffixIcon: searching
                            ? const Padding(
                                padding: EdgeInsets.all(12),
                                child: SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                              )
                            : null,
                        filled: true,
                        fillColor: text.withValues(alpha: 0.06),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: Colors.white10),
              Expanded(
                child: ListView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  itemCount: shownSongs.length,
                  itemBuilder: (_, i) {
                    final t = shownSongs[i];
                    return ListTile(
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      leading: TrackArtwork(track: t, size: 44, radius: 8, theme: theme),
                      title: Text(
                        t.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: text, fontWeight: FontWeight.w600, fontSize: 14),
                      ),
                      subtitle: Text(
                        '${t.artist} · ${t.primaryGenre}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: sub, fontSize: 12),
                      ),
                      trailing: Icon(LucideIcons.sparkles, color: accent, size: 18),
                      onTap: () async {
                        Navigator.pop(ctx);
                        await DailyPlaylistService.instance.regenerateBySongVibe(widget.slot, t);
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _saveAsLocalPlaylist(DailyPlaylist pl) async {
    final created = RustEngine.instance.createPlaylistSync(
      '${pl.title} (${pl.dateKey})',
      pl.subtitle,
    );
    for (final t in pl.tracks) {
      RustEngine.instance.addToPlaylistSync(created.id, t);
    }
    widget.player.librarySyncVersion.value++;
    widget.player.scheduleCloudSync();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Guardada en Biblioteca: ${created.name}'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final accent = theme.effectiveAccent;
    final text = theme.effectiveText;
    final sub = theme.secondaryText;

    return AnimatedBuilder(
      animation: DailyPlaylistService.instance,
      builder: (context, _) {
        final svc = DailyPlaylistService.instance;
        final pl = svc.getSlot(widget.slot);
        final loading = svc.isGenerating(widget.slot);

        return Container(
          height: MediaQuery.of(context).size.height * 0.84,
          decoration: BoxDecoration(
            color: theme.effectiveSurface.withValues(alpha: 0.97),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
          ),
          child: Column(
            children: [
              const SizedBox(height: 12),
              Container(
                width: 44,
                height: 4,
                decoration: BoxDecoration(
                  color: text.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 12, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            pl?.title ?? 'Playlist Diaria',
                            style: TextStyle(color: text, fontSize: 19, fontWeight: FontWeight.w800),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            pl?.subtitle ?? '',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: accent, fontSize: 12.5, fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Guardar en Biblioteca',
                      onPressed: (pl == null || pl.tracks.isEmpty) ? null : () => _saveAsLocalPlaylist(pl),
                      icon: Icon(LucideIcons.listPlus, color: text, size: 20),
                    ),
                    IconButton(
                      icon: Icon(LucideIcons.x, color: sub),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: (pl == null || pl.tracks.isEmpty || loading)
                            ? null
                            : () {
                                widget.player.playTrack(pl.tracks.first, contextQueue: pl.tracks);
                              },
                        icon: const Icon(LucideIcons.play, size: 16),
                        label: const Text('Reproducir mix', style: TextStyle(fontWeight: FontWeight.w700)),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: accent,
                          foregroundColor: Colors.black,
                          padding: const EdgeInsets.symmetric(vertical: 11),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: loading ? null : _openRegenerateMenu,
                        icon: loading
                            ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                            : Icon(LucideIcons.refreshCw, size: 15, color: accent),
                        label: Text(
                          loading ? 'Generando...' : 'Regenerar',
                          style: TextStyle(color: text, fontWeight: FontWeight.w600),
                        ),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 11),
                          side: BorderSide(color: accent.withValues(alpha: 0.45)),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: Colors.white10),
              Expanded(
                child: loading
                    ? Center(child: CircularProgressIndicator(color: accent))
                    : (pl == null || pl.tracks.isEmpty)
                        ? Center(
                            child: Text(
                              'Escucha o dale Me gusta a algunas canciones para armar tu mix diario.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: sub),
                            ),
                          )
                        : ListView.builder(
                            padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                            itemCount: pl.tracks.length,
                            itemBuilder: (_, i) {
                              final t = pl.tracks[i];
                              return ListTile(
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                onTap: () => widget.player.playTrack(t, contextQueue: pl.tracks),
                                leading: TrackArtwork(track: t, size: 46, radius: 8, theme: theme),
                                title: Text(
                                  t.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: text, fontWeight: FontWeight.w600, fontSize: 14),
                                ),
                                subtitle: Text(
                                  t.artist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: sub, fontSize: 12),
                                ),
                                trailing: IconButton(
                                  icon: Icon(LucideIcons.ellipsisVertical, color: sub, size: 17),
                                  onPressed: () => widget.onOpenTrackMenu(t),
                                ),
                              );
                            },
                          ),
              ),
            ],
          ),
        );
      },
    );
  }
}
