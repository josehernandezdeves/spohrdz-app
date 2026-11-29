import 'dart:convert';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:path_provider/path_provider.dart';

import '../core/rust_bridge.dart';
import '../models/models.dart';
import '../player/audio_controller.dart';
import '../theme/theme_controller.dart';
import 'glass_widgets.dart';

class WrappedStatsSheet extends StatefulWidget {
  final ThemeController theme;
  final PlayerController player;

  const WrappedStatsSheet({super.key, required this.theme, required this.player});

  static Future<void> show(
    BuildContext context,
    ThemeController theme,
    PlayerController player,
  ) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => WrappedStatsSheet(theme: theme, player: player),
    );
  }

  @override
  State<WrappedStatsSheet> createState() => _WrappedStatsSheetState();
}

class _WrappedStatsSheetState extends State<WrappedStatsSheet> {
  bool _loading = true;
  bool _busyBackup = false;
  int _likedCount = 0;
  int _playlistCount = 0;
  int _totalPlays = 0;
  int _estimatedMinutes = 0;
  List<Track> _topTracks = [];
  List<MapEntry<String, int>> _topArtists = [];
  List<String> _topGenres = [];

  @override
  void initState() {
    super.initState();
    _loadStats();
  }

  Future<void> _loadStats() async {
    try {
      final liked = RustEngine.instance.getLikedTracksSync();
      final playlists = RustEngine.instance.listPlaylistsSync();
      HomeFeed feed = const HomeFeed();
      try {
        feed = await RustEngine.instance.getHomeFeed().timeout(const Duration(seconds: 6));
      } catch (_) {}

      final mapById = <String, Track>{};
      for (final t in [...feed.recent, ...liked]) {
        final existing = mapById[t.id];
        if (existing == null || t.playCount > existing.playCount) {
          mapById[t.id] = t;
        }
      }

      final allTracks = mapById.values.toList();
      allTracks.sort((a, b) => b.playCount.compareTo(a.playCount));

      final artistCounts = <String, int>{};
      int totalPlays = 0;
      int totalSeconds = 0;
      for (final t in allTracks) {
        final plays = t.playCount > 0 ? t.playCount : 1;
        totalPlays += plays;
        totalSeconds += plays * (t.durationSec > 0 ? t.durationSec : 200);
        if (t.artist.trim().isNotEmpty) {
          artistCounts[t.artist] = (artistCounts[t.artist] ?? 0) + plays;
        }
      }

      final sortedArtists = artistCounts.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));

      if (mounted) {
        setState(() {
          _likedCount = liked.length;
          _playlistCount = playlists.length;
          _totalPlays = totalPlays;
          _estimatedMinutes = (totalSeconds / 60).round();
          _topTracks = allTracks.take(8).toList();
          _topArtists = sortedArtists.take(6).toList();
          _topGenres = feed.topGenres.take(8).toList();
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _exportBackup() async {
    setState(() => _busyBackup = true);
    try {
      final payload = await widget.player.exportLibraryData();
      final dir = await getApplicationDocumentsDirectory();
      final now = DateTime.now();
      final fname = 'spohrdz_backup_${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}.spohrdz';
      final file = File('${dir.path}${Platform.pathSeparator}$fname');
      await file.writeAsString(const JsonEncoder.withIndent('  ').convert({
        'format': 'spohrdz_backup_v1',
        'exportedAt': now.toIso8601String(),
        'data': payload,
      }));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Backup guardado en: ${file.path}'),
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 4),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error al exportar backup: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busyBackup = false);
    }
  }

  Future<void> _importLatestBackup() async {
    setState(() => _busyBackup = true);
    try {
      final dir = await getApplicationDocumentsDirectory();
      final files = dir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.spohrdz'))
          .toList()
        ..sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));

      if (files.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('No se encontró ningún archivo .spohrdz en Documentos.'),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
        return;
      }

      final raw = await files.first.readAsString();
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final data = (decoded['data'] as Map<String, dynamic>?) ?? decoded;
      await widget.player.importLibraryData(data);
      await _loadStats();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Backup restaurado desde ${files.first.uri.pathSegments.last}'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error al importar backup: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busyBackup = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final accent = theme.effectiveAccent;
    final text = theme.effectiveText;
    final sub = theme.secondaryText;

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
                Icon(LucideIcons.barChart3, color: accent, size: 22),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Tu Spohrdz Wrapped',
                    style: TextStyle(color: text, fontWeight: FontWeight.w800, fontSize: 18),
                  ),
                ),
                IconButton(
                  icon: Icon(LucideIcons.x, color: sub),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: Colors.white10),
          Expanded(
            child: _loading
                ? Center(child: CircularProgressIndicator(color: accent))
                : ListView(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 36),
                    children: [
                      // Summary Grid
                      Row(
                        children: [
                          Expanded(child: _statTile('Minutos', '$_estimatedMinutes', LucideIcons.clock, accent, text, sub, theme)),
                          const SizedBox(width: 10),
                          Expanded(child: _statTile('Reproducciones', '$_totalPlays', LucideIcons.play, accent, text, sub, theme)),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(child: _statTile('Favoritas', '$_likedCount', LucideIcons.heart, accent, text, sub, theme)),
                          const SizedBox(width: 10),
                          Expanded(child: _statTile('Playlists', '$_playlistCount', LucideIcons.listMusic, accent, text, sub, theme)),
                        ],
                      ),

                      if (_topGenres.isNotEmpty) ...[
                        const SizedBox(height: 20),
                        Text('Tus géneros dominantes', style: TextStyle(color: text, fontWeight: FontWeight.w700, fontSize: 15)),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: _topGenres
                              .map((g) => Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                    decoration: BoxDecoration(
                                      color: accent.withValues(alpha: 0.16),
                                      borderRadius: BorderRadius.circular(20),
                                      border: Border.all(color: accent.withValues(alpha: 0.4)),
                                    ),
                                    child: Text(g, style: TextStyle(color: text, fontSize: 12.5, fontWeight: FontWeight.w600)),
                                  ))
                              .toList(),
                        ),
                      ],

                      if (_topArtists.isNotEmpty) ...[
                        const SizedBox(height: 20),
                        Text('Top Artistas', style: TextStyle(color: text, fontWeight: FontWeight.w700, fontSize: 15)),
                        const SizedBox(height: 8),
                        ..._topArtists.asMap().entries.map((entry) {
                          final rank = entry.key + 1;
                          final artist = entry.value.key;
                          final count = entry.value.value;
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: GlassContainer(
                              theme: theme,
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                              child: Row(
                                children: [
                                  SizedBox(
                                    width: 24,
                                    child: Text(
                                      '#$rank',
                                      style: TextStyle(color: accent, fontWeight: FontWeight.w800),
                                    ),
                                  ),
                                  Expanded(
                                    child: Text(artist, style: TextStyle(color: text, fontWeight: FontWeight.w600)),
                                  ),
                                  Text('$count plays', style: TextStyle(color: sub, fontSize: 12)),
                                ],
                              ),
                            ),
                          );
                        }),
                      ],

                      if (_topTracks.isNotEmpty) ...[
                        const SizedBox(height: 20),
                        Text('Tus más escuchadas', style: TextStyle(color: text, fontWeight: FontWeight.w700, fontSize: 15)),
                        const SizedBox(height: 8),
                        ..._topTracks.map((t) => ListTile(
                              contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                              onTap: () {
                                widget.player.playTrack(t);
                                Navigator.pop(context);
                              },
                              leading: ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: t.coverUrl.isNotEmpty
                                    ? CachedNetworkImage(imageUrl: t.coverUrl, width: 42, height: 42, fit: BoxFit.cover)
                                    : Container(
                                        width: 42,
                                        height: 42,
                                        color: accent.withValues(alpha: 0.2),
                                        child: Icon(LucideIcons.music, color: accent, size: 18),
                                      ),
                              ),
                              title: Text(
                                t.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: text, fontSize: 14, fontWeight: FontWeight.w600),
                              ),
                              subtitle: Text(
                                t.artist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: sub, fontSize: 12),
                              ),
                              trailing: Text('${t.playCount > 0 ? t.playCount : 1}x', style: TextStyle(color: accent, fontWeight: FontWeight.w700)),
                            )),
                      ],

                      const SizedBox(height: 22),
                      GlassContainer(
                        theme: theme,
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(LucideIcons.hardDriveDownload, color: accent, size: 18),
                                const SizedBox(width: 8),
                                Text(
                                  'Respaldo local (.spohrdz)',
                                  style: TextStyle(color: text, fontWeight: FontWeight.w700, fontSize: 14),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Exporta o restaura tus playlists, favoritas e historial en un archivo local.',
                              style: TextStyle(color: sub, fontSize: 12),
                            ),
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                Expanded(
                                  child: ElevatedButton.icon(
                                    onPressed: _busyBackup ? null : _exportBackup,
                                    icon: const Icon(LucideIcons.download, size: 15),
                                    label: const Text('Exportar'),
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: accent,
                                      foregroundColor: Colors.black,
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: OutlinedButton.icon(
                                    onPressed: _busyBackup ? null : _importLatestBackup,
                                    icon: Icon(LucideIcons.upload, size: 15, color: text),
                                    label: Text('Restaurar', style: TextStyle(color: text)),
                                    style: OutlinedButton.styleFrom(
                                      side: BorderSide(color: text.withValues(alpha: 0.2)),
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _statTile(
    String label,
    String value,
    IconData icon,
    Color accent,
    Color text,
    Color sub,
    ThemeController theme,
  ) {
    return GlassContainer(
      theme: theme,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: accent, size: 18),
          const SizedBox(height: 8),
          Text(value, style: TextStyle(color: text, fontSize: 22, fontWeight: FontWeight.w800)),
          Text(label, style: TextStyle(color: sub, fontSize: 12)),
        ],
      ),
    );
  }
}
