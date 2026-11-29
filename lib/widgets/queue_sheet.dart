import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/rust_bridge.dart';
import '../player/audio_controller.dart';
import '../theme/theme_controller.dart';

class QueueSheet extends StatefulWidget {
  final ThemeController theme;
  final PlayerController player;

  const QueueSheet({super.key, required this.theme, required this.player});

  static Future<void> show(
    BuildContext context,
    ThemeController theme,
    PlayerController player,
  ) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => QueueSheet(theme: theme, player: player),
    );
  }

  @override
  State<QueueSheet> createState() => _QueueSheetState();
}

class _QueueSheetState extends State<QueueSheet> {
  Future<void> _saveQueueAsPlaylist() async {
    final queue = widget.player.queue;
    if (queue.isEmpty) return;
    final ctrl = TextEditingController(
      text: 'Cola ${DateTime.now().day}/${DateTime.now().month}',
    );
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: widget.theme.effectiveSurface,
        title: Text('Guardar cola como playlist', style: TextStyle(color: widget.theme.effectiveText)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          style: TextStyle(color: widget.theme.effectiveText),
          decoration: InputDecoration(
            hintText: 'Nombre de la playlist',
            hintStyle: TextStyle(color: widget.theme.secondaryText),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('Cancelar', style: TextStyle(color: widget.theme.secondaryText)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            style: ElevatedButton.styleFrom(
              backgroundColor: widget.theme.effectiveAccent,
              foregroundColor: Colors.black,
            ),
            child: const Text('Guardar'),
          ),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    final pl = RustEngine.instance.createPlaylistSync(name, 'Guardada desde la cola');
    for (final t in queue) {
      RustEngine.instance.addToPlaylistSync(pl.id, t);
    }
    widget.player.librarySyncVersion.value++;
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Playlist "$name" guardada (${queue.length} canciones).'),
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
      animation: widget.player,
      builder: (context, _) {
        final queue = widget.player.queue;
        final currentIdx = widget.player.currentIndex;

        return Container(
          height: MediaQuery.of(context).size.height * 0.78,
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
                    Icon(LucideIcons.listMusic, color: accent, size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Cola de reproducción (${queue.length})',
                            style: TextStyle(color: text, fontWeight: FontWeight.w700, fontSize: 16),
                          ),
                          Text(
                            'Arrastra para reordenar tus próximas canciones',
                            style: TextStyle(color: sub, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Guardar como playlist',
                      icon: Icon(LucideIcons.listPlus, color: accent, size: 20),
                      onPressed: queue.isEmpty ? null : _saveQueueAsPlaylist,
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
                child: queue.isEmpty
                    ? Center(
                        child: Text('La cola está vacía.', style: TextStyle(color: sub)),
                      )
                    : ReorderableListView.builder(
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 32),
                        itemCount: queue.length,
                        onReorderItem: (oldIndex, newIndex) {
                          widget.player.reorderQueue(oldIndex, newIndex);
                        },
                        itemBuilder: (context, index) {
                          final track = queue[index];
                          final isCurrent = index == currentIdx;
                          return ListTile(
                            key: ValueKey('${track.id}_$index'),
                            contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            tileColor: isCurrent ? accent.withValues(alpha: 0.14) : Colors.transparent,
                            onTap: () => widget.player.playAtIndex(index),
                            leading: ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: track.coverUrl.isNotEmpty
                                  ? CachedNetworkImage(
                                      imageUrl: track.coverUrl,
                                      width: 44,
                                      height: 44,
                                      fit: BoxFit.cover,
                                    )
                                  : Container(
                                      width: 44,
                                      height: 44,
                                      color: accent.withValues(alpha: 0.2),
                                      child: Icon(LucideIcons.music, color: accent, size: 18),
                                    ),
                            ),
                            title: Text(
                              track.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: isCurrent ? accent : text,
                                fontWeight: isCurrent ? FontWeight.w700 : FontWeight.w500,
                                fontSize: 14,
                              ),
                            ),
                            subtitle: Text(
                              track.artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: sub, fontSize: 12),
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (!isCurrent)
                                  IconButton(
                                    tooltip: 'Quitar de la cola',
                                    icon: Icon(LucideIcons.x, size: 16, color: sub),
                                    onPressed: () => widget.player.removeFromQueue(index),
                                  ),
                                ReorderableDragStartListener(
                                  index: index,
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 6),
                                    child: Icon(LucideIcons.gripVertical, size: 18, color: sub),
                                  ),
                                ),
                              ],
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
