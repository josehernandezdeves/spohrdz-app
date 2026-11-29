import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/rust_bridge.dart';
import '../models/models.dart';
import '../player/audio_controller.dart';
import '../theme/theme_controller.dart';
import '../widgets/glass_widgets.dart';

class LibraryScreen extends StatefulWidget {
  final ThemeController theme;
  final PlayerController player;
  final void Function(Track track) onOpenTrackMenu;

  const LibraryScreen({
    super.key,
    required this.theme,
    required this.player,
    required this.onOpenTrackMenu,
  });

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  int _segment = 0; // 0 = Favoritos, 1 = Descargas Offline, 2 = Playlists
  List<Track> _liked = [];
  DownloadStats _downloads = const DownloadStats();
  List<Playlist> _playlists = [];
  Playlist? _selectedPlaylist;
  List<Track> _playlistTracks = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _refresh();
    widget.player.librarySyncVersion.addListener(_refresh);
  }

  @override
  void dispose() {
    widget.player.librarySyncVersion.removeListener(_refresh);
    super.dispose();
  }

  Future<void> _refresh() async {
    setState(() => _loading = true);
    try {
      final liked = await RustEngine.instance.getLikedTracks();
      final downloads = await RustEngine.instance.getDownloads();
      final playlists = await RustEngine.instance.listPlaylists();
      if (mounted) {
        setState(() {
          _liked = liked;
          _downloads = downloads;
          _playlists = playlists;
          _loading = false;
        });
      }
      if (_selectedPlaylist != null) {
        final pts = await RustEngine.instance.getPlaylistTracks(_selectedPlaylist!.id);
        if (mounted) setState(() => _playlistTracks = pts);
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _createPlaylistDialog() async {
    final nameCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: widget.theme.effectiveSurface,
        title: Text('Nueva playlist', style: TextStyle(color: widget.theme.effectiveText)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameCtrl,
              style: TextStyle(color: widget.theme.effectiveText),
              decoration: InputDecoration(
                labelText: 'Nombre',
                labelStyle: TextStyle(color: widget.theme.secondaryText),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: descCtrl,
              style: TextStyle(color: widget.theme.effectiveText),
              decoration: InputDecoration(
                labelText: 'Descripción (opcional)',
                labelStyle: TextStyle(color: widget.theme.secondaryText),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: widget.theme.effectiveAccent,
              foregroundColor: Colors.black,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Crear'),
          ),
        ],
      ),
    );
    if (ok == true && nameCtrl.text.trim().isNotEmpty) {
      await RustEngine.instance.createPlaylist(nameCtrl.text.trim(), descCtrl.text.trim());
      _refresh();
    }
  }

  Future<void> _importPlaylistUrlDialog() async {
    final urlCtrl = TextEditingController();
    bool importing = false;
    String? errMsg;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final theme = widget.theme;
          return AlertDialog(
            backgroundColor: theme.effectiveSurface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(theme.config.cornerRadius),
            ),
            title: Row(
              children: [
                Icon(LucideIcons.link, color: theme.effectiveAccent, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Importar playlist por URL',
                    style: TextStyle(color: theme.effectiveText, fontSize: 17),
                  ),
                ),
              ],
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Pega un enlace público de playlist/álbum de Spotify o una playlist de YouTube / YouTube Music.',
                  style: TextStyle(color: theme.secondaryText, fontSize: 12.5),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: urlCtrl,
                  enabled: !importing,
                  style: TextStyle(color: theme.effectiveText, fontSize: 13.5),
                  decoration: InputDecoration(
                    hintText: 'https://open.spotify.com/playlist/...',
                    hintStyle: TextStyle(color: theme.secondaryText.withValues(alpha: 0.6)),
                    suffixIcon: IconButton(
                      onPressed: importing
                          ? null
                          : () async {
                              final data = await Clipboard.getData(Clipboard.kTextPlain);
                              if (data?.text != null) {
                                urlCtrl.text = data!.text!.trim();
                              }
                            },
                      icon: Icon(LucideIcons.clipboardPaste, color: theme.effectiveAccent, size: 19),
                      tooltip: 'Pegar enlace',
                    ),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
                if (importing) ...[
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: theme.effectiveAccent,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Importando y emparejando pistas oficiales...',
                          style: TextStyle(color: theme.secondaryText, fontSize: 12.5),
                        ),
                      ),
                    ],
                  ),
                ],
                if (errMsg != null) ...[
                  const SizedBox(height: 10),
                  Text(errMsg!, style: const TextStyle(color: Colors.redAccent, fontSize: 12)),
                ],
              ],
            ),
            actions: [
              TextButton(
                onPressed: importing ? null : () => Navigator.pop(ctx),
                child: const Text('Cancelar'),
              ),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: theme.effectiveAccent,
                  foregroundColor: Colors.black,
                ),
                onPressed: importing
                    ? null
                    : () async {
                        final url = urlCtrl.text.trim();
                        if (url.isEmpty) return;
                        setDialogState(() {
                          importing = true;
                          errMsg = null;
                        });
                        try {
                          final res = await RustEngine.instance.importPlaylistUrl(url);
                          if (ctx.mounted) Navigator.pop(ctx);
                          await _refresh();
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  'Importada "${res.playlist.name}" (${res.importedCount} canciones)',
                                  style: TextStyle(color: theme.effectiveText),
                                ),
                                backgroundColor: theme.effectiveSurface.withValues(alpha: 0.95),
                                behavior: SnackBarBehavior.floating,
                                margin: const EdgeInsets.fromLTRB(16, 0, 16, 140),
                              ),
                            );
                          }
                        } catch (e) {
                          setDialogState(() {
                            importing = false;
                            errMsg = e.toString().replaceAll('Exception: ', '');
                          });
                        }
                      },
                icon: const Icon(LucideIcons.download, size: 17),
                label: Text(importing ? 'Importando...' : 'Importar'),
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final text = theme.effectiveText;
    final sub = theme.secondaryText;
    final accent = theme.effectiveAccent;

    return RefreshIndicator(
      onRefresh: _refresh,
      color: accent,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 160),
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Tu Biblioteca',
                  style: TextStyle(
                    color: text,
                    fontSize: 26,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.5,
                  ),
                ),
              ),
              if (_segment == 2) ...[
                GlassContainer(
                  theme: theme,
                  radiusOverride: 99,
                  padding: EdgeInsets.zero,
                  child: IconButton(
                    onPressed: _importPlaylistUrlDialog,
                    icon: Icon(LucideIcons.link, color: accent, size: 20),
                    tooltip: 'Importar desde Spotify o YouTube',
                  ),
                ),
                const SizedBox(width: 8),
                GlassContainer(
                  theme: theme,
                  radiusOverride: 99,
                  padding: EdgeInsets.zero,
                  child: IconButton(
                    onPressed: _createPlaylistDialog,
                    icon: Icon(LucideIcons.plus, color: accent, size: 20),
                    tooltip: 'Crear playlist',
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 14),

          // Segment tabs
          Row(
            children: [
              _SegmentChip(
                label: 'Favoritos',
                icon: LucideIcons.heart,
                active: _segment == 0,
                theme: theme,
                onTap: () => setState(() {
                  _segment = 0;
                  _selectedPlaylist = null;
                }),
              ),
              const SizedBox(width: 8),
              _SegmentChip(
                label: 'Offline (${_downloads.trackCount})',
                icon: LucideIcons.cloudCheck,
                active: _segment == 1,
                theme: theme,
                onTap: () => setState(() {
                  _segment = 1;
                  _selectedPlaylist = null;
                }),
              ),
              const SizedBox(width: 8),
              _SegmentChip(
                label: 'Playlists',
                icon: LucideIcons.listMusic,
                active: _segment == 2,
                theme: theme,
                onTap: () => setState(() => _segment = 2),
              ),
            ],
          ),
          const SizedBox(height: 16),

          if (_loading)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 48),
              child: Center(child: CircularProgressIndicator(color: accent)),
            )
          else if (_segment == 0)
            _buildTrackList(_liked, 'Aún no tienes canciones en favoritos.', LucideIcons.heart)
          else if (_segment == 1)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                GlassContainer(
                  theme: theme,
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    children: [
                      Icon(LucideIcons.hardDrive, color: accent, size: 24),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Almacenamiento offline en la app',
                              style: TextStyle(color: text, fontWeight: FontWeight.w600, fontSize: 14),
                            ),
                            Text(
                              '${_downloads.trackCount} canciones · ${_downloads.formattedSize}',
                              style: TextStyle(color: sub, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                      if (_downloads.tracks.isNotEmpty)
                        IconButton(
                          onPressed: () => widget.player.playTrack(
                            _downloads.tracks.first,
                            contextQueue: _downloads.tracks,
                          ),
                          icon: Icon(
                            LucideIcons.circlePlay,
                            color: accent,
                            size: 32,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                _buildTrackList(
                  _downloads.tracks,
                  'Descarga cualquier canción con el icono de descarga para escucharla sin internet dentro de la app.',
                  LucideIcons.cloudDownload,
                  allowDeleteDownload: true,
                ),
              ],
            )
          else
            _buildPlaylistsSection(),
        ],
      ),
    );
  }

  Widget _buildTrackList(
    List<Track> list,
    String emptyMsg,
    IconData emptyIcon, {
    bool allowDeleteDownload = false,
  }) {
    final theme = widget.theme;
    if (list.isEmpty) {
      return GlassContainer(
        theme: theme,
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            Icon(emptyIcon, color: theme.effectiveAccent, size: 36),
            const SizedBox(height: 10),
            Text(
              emptyMsg,
              textAlign: TextAlign.center,
              style: TextStyle(color: theme.secondaryText, fontSize: 13.5),
            ),
          ],
        ),
      );
    }

    return GlassContainer(
      theme: theme,
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        children: list.map((t) {
          return TrackTile(
            track: t,
            theme: theme,
            isCurrent: widget.player.currentTrack?.id == t.id,
            isDownloading: widget.player.isDownloading(t.id),
            onTap: () => widget.player.playTrack(t, contextQueue: list),
            onLike: () async {
              await widget.player.toggleLike(t);
              _refresh();
            },
            onDownload: () async {
              if (t.isDownloaded && allowDeleteDownload) {
                await widget.player.deleteOffline(t.id);
                _refresh();
              } else if (!t.isDownloaded) {
                await widget.player.downloadOffline(t);
                _refresh();
              }
            },
            onMore: () => widget.onOpenTrackMenu(t),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildPlaylistsSection() {
    final theme = widget.theme;
    final text = theme.effectiveText;
    final sub = theme.secondaryText;
    final accent = theme.effectiveAccent;

    if (_selectedPlaylist != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconButton(
                onPressed: () => setState(() => _selectedPlaylist = null),
                icon: Icon(LucideIcons.arrowLeft, color: text),
              ),
              Expanded(
                child: Text(
                  _selectedPlaylist!.name,
                  style: TextStyle(color: text, fontSize: 18, fontWeight: FontWeight.w700),
                ),
              ),
              if (_playlistTracks.isNotEmpty)
                IconButton(
                  onPressed: () => widget.player.playTrack(
                    _playlistTracks.first,
                    contextQueue: _playlistTracks,
                  ),
                  icon: Icon(LucideIcons.circlePlay, color: accent, size: 30),
                ),
            ],
          ),
          const SizedBox(height: 8),
          _buildTrackList(
            _playlistTracks,
            'Esta playlist está vacía. Agrega canciones desde el menú de tres puntos de cualquier pista.',
            LucideIcons.listPlus,
          ),
        ],
      );
    }

    if (_playlists.isEmpty) {
      return GlassContainer(
        theme: theme,
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            Icon(LucideIcons.listMusic, color: accent, size: 36),
            const SizedBox(height: 10),
            Text(
              'Crea tus propias playlists locales.',
              style: TextStyle(color: sub, fontSize: 13.5),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: accent, foregroundColor: Colors.black),
                  onPressed: _importPlaylistUrlDialog,
                  icon: const Icon(LucideIcons.link, size: 17),
                  label: const Text('Importar URL'),
                ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: text,
                    side: BorderSide(color: text.withValues(alpha: 0.25)),
                  ),
                  onPressed: _createPlaylistDialog,
                  icon: const Icon(LucideIcons.plus, size: 17),
                  label: const Text('Crear vacía'),
                ),
              ],
            ),
          ],
        ),
      );
    }

    return GlassContainer(
      theme: theme,
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        children: _playlists.map((pl) {
          return ListTile(
            onTap: () async {
              final tracks = await RustEngine.instance.getPlaylistTracks(pl.id);
              setState(() {
                _selectedPlaylist = pl;
                _playlistTracks = tracks;
              });
            },
            leading: Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(LucideIcons.listMusic, color: accent),
            ),
            title: Text(pl.name, style: TextStyle(color: text, fontWeight: FontWeight.w600)),
            subtitle: Text('${pl.trackCount} canciones', style: TextStyle(color: sub, fontSize: 12)),
            trailing: IconButton(
              onPressed: () async {
                await RustEngine.instance.deletePlaylist(pl.id);
                _refresh();
              },
              icon: Icon(LucideIcons.trash2, color: sub, size: 19),
            ),
          );
        }).toList(),
      ),
    );
  }
}

class _SegmentChip extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool active;
  final ThemeController theme;
  final VoidCallback onTap;

  const _SegmentChip({
    required this.label,
    required this.icon,
    required this.active,
    required this.theme,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final accent = theme.effectiveAccent;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: active ? accent : theme.effectiveSurface.withValues(alpha: theme.config.panelOpacity),
          borderRadius: BorderRadius.circular(99),
          border: Border.all(
            color: active ? accent : theme.effectiveText.withValues(alpha: 0.10),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: active ? Colors.black : theme.effectiveText),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                color: active ? Colors.black : theme.effectiveText,
                fontWeight: FontWeight.w600,
                fontSize: 12.5,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
