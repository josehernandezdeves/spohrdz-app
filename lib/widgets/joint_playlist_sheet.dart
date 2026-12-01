import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/rust_bridge.dart';
import '../models/models.dart';
import '../player/audio_controller.dart';
import '../services/supabase_service.dart';
import '../theme/theme_controller.dart';
import 'glass_widgets.dart';

class JointPlaylistSheet extends StatefulWidget {
  final JointPlaylist playlist;
  final UserProfile userAProfile;
  final UserProfile userBProfile;
  final ThemeController theme;
  final PlayerController player;
  final void Function(Track track) onOpenTrackMenu;

  const JointPlaylistSheet({
    super.key,
    required this.playlist,
    required this.userAProfile,
    required this.userBProfile,
    required this.theme,
    required this.player,
    required this.onOpenTrackMenu,
  });

  static Future<void> show(
    BuildContext context, {
    required JointPlaylist playlist,
    required UserProfile userAProfile,
    required UserProfile userBProfile,
    required ThemeController theme,
    required PlayerController player,
    required void Function(Track track) onOpenTrackMenu,
  }) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => JointPlaylistSheet(
        playlist: playlist,
        userAProfile: userAProfile,
        userBProfile: userBProfile,
        theme: theme,
        player: player,
        onOpenTrackMenu: onOpenTrackMenu,
      ),
    );
  }

  @override
  State<JointPlaylistSheet> createState() => _JointPlaylistSheetState();
}

class _JointPlaylistSheetState extends State<JointPlaylistSheet> {
  late JointPlaylist _playlist;
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    _playlist = widget.playlist;
  }

  UserProfile get _friendProfile {
    final myId = SupabaseService.instance.userId;
    return widget.userAProfile.id == myId ? widget.userBProfile : widget.userAProfile;
  }

  Future<void> _refreshBlend() async {
    setState(() => _refreshing = true);
    try {
      final myLiked = RustEngine.instance.getLikedTracksSync();
      List<Track> myRecent = [];
      try {
        final feed = await RustEngine.instance.getHomeFeed().timeout(const Duration(seconds: 5));
        myRecent = feed.recent;
      } catch (_) {}

      final updated = await SupabaseService.instance.createOrRefreshJointPlaylist(
        friend: _friendProfile,
        myLiked: myLiked,
        myRecent: myRecent,
      );
      if (mounted) {
        setState(() {
          _playlist = updated;
          _refreshing = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _refreshing = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error actualizando fusión: $e')),
        );
      }
    }
  }

  Future<void> _saveToLocalLibrary() async {
    final tracks = _playlist.tracks.map((e) => e.track).toList();
    if (tracks.isEmpty) return;
    final pl = RustEngine.instance.createPlaylistSync(
      _playlist.name,
      '${_playlist.affinityPercent}% de afinidad musical',
    );
    for (final t in tracks) {
      RustEngine.instance.addToPlaylistSync(pl.id, t);
    }
    widget.player.librarySyncVersion.value++;
    widget.player.scheduleCloudSync();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Guardada en Biblioteca: ${pl.name}'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Widget _avatarCircle(UserProfile u, double radius, Color accent) {
    if (u.avatarUrl.isNotEmpty) {
      return CircleAvatar(
        radius: radius,
        backgroundColor: accent.withValues(alpha: 0.2),
        backgroundImage: CachedNetworkImageProvider(u.avatarUrl),
      );
    }
    final initial = u.displayName.isNotEmpty ? u.displayName[0].toUpperCase() : '?';
    return CircleAvatar(
      radius: radius,
      backgroundColor: accent.withValues(alpha: 0.25),
      child: Text(
        initial,
        style: TextStyle(color: accent, fontWeight: FontWeight.w800, fontSize: radius * 0.9),
      ),
    );
  }

  Widget _buildOwnershipAvatars(JointPlaylistTrack item, Color accent, Color surface) {
    if (item.fromUserA && item.fromUserB) {
      return SizedBox(
        width: 38,
        height: 24,
        child: Stack(
          children: [
            Positioned(
              left: 0,
              child: Container(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: surface, width: 1.5),
                ),
                child: _avatarCircle(widget.userAProfile, 10.5, accent),
              ),
            ),
            Positioned(
              left: 14,
              child: Container(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: surface, width: 1.5),
                ),
                child: _avatarCircle(widget.userBProfile, 10.5, accent),
              ),
            ),
          ],
        ),
      );
    }
    final owner = item.fromUserA ? widget.userAProfile : widget.userBProfile;
    return _avatarCircle(owner, 11, accent);
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final accent = theme.effectiveAccent;
    final text = theme.effectiveText;
    final sub = theme.secondaryText;
    final surface = theme.effectiveSurface;
    final rawTracks = _playlist.tracks.map((e) => e.track).toList();

    return Container(
      height: MediaQuery.of(context).size.height * 0.85,
      decoration: BoxDecoration(
        color: surface.withValues(alpha: 0.97),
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
                SizedBox(
                  width: 56,
                  height: 36,
                  child: Stack(
                    children: [
                      Positioned(
                        left: 0,
                        child: _avatarCircle(widget.userAProfile, 17, accent),
                      ),
                      Positioned(
                        left: 22,
                        child: Container(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(color: surface, width: 2),
                          ),
                          child: _avatarCircle(widget.userBProfile, 17, accent),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _playlist.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: text, fontSize: 18, fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: accent.withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              '${_playlist.affinityPercent}% afinidad musical',
                              style: TextStyle(
                                color: accent,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '${rawTracks.length} canciones',
                            style: TextStyle(color: sub, fontSize: 12),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Guardar copia en Biblioteca',
                  onPressed: rawTracks.isEmpty ? null : _saveToLocalLibrary,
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
                    onPressed: (rawTracks.isEmpty || _refreshing)
                        ? null
                        : () {
                            widget.player.playTrack(rawTracks.first, contextQueue: rawTracks);
                          },
                    icon: const Icon(LucideIcons.play, size: 16),
                    label: const Text('Reproducir', style: TextStyle(fontWeight: FontWeight.w700)),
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
                    onPressed: _refreshing ? null : _refreshBlend,
                    icon: _refreshing
                        ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                        : Icon(LucideIcons.refreshCw, size: 15, color: accent),
                    label: Text(
                      _refreshing ? 'Actualizando...' : 'Actualizar mezcla',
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
            child: rawTracks.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        'Aún no hay suficientes canciones escuchadas o favoritas entre ambos. Escuchen un poco más y sincronícense en la nube.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: sub, fontSize: 13.5),
                      ),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                    itemCount: _playlist.tracks.length,
                    itemBuilder: (_, i) {
                      final item = _playlist.tracks[i];
                      final t = item.track;
                      return ListTile(
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        onTap: () => widget.player.playTrack(t, contextQueue: rawTracks),
                        onLongPress: () => widget.onOpenTrackMenu(t),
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
                        trailing: _buildOwnershipAvatars(item, accent, surface),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
