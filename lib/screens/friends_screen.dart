import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/rust_bridge.dart';
import '../models/models.dart';
import '../player/audio_controller.dart';
import '../services/supabase_service.dart';
import '../theme/theme_controller.dart';
import '../widgets/devices_handoff_sheet.dart';
import '../widgets/glass_widgets.dart';
import '../widgets/joint_playlist_sheet.dart';
import '../widgets/wrapped_stats_sheet.dart';

class FriendsProfileScreen extends StatefulWidget {
  final ThemeController theme;
  final PlayerController player;
  final VoidCallback onOpenAuth;
  final void Function(Track track)? onOpenTrackMenu;

  const FriendsProfileScreen({
    super.key,
    required this.theme,
    required this.player,
    required this.onOpenAuth,
    this.onOpenTrackMenu,
  });

  @override
  State<FriendsProfileScreen> createState() => _FriendsProfileScreenState();
}

class _FriendsProfileScreenState extends State<FriendsProfileScreen> {
  final _searchCtrl = TextEditingController();
  List<UserProfile> _searchResults = [];
  bool _searching = false;
  CloudPlaybackSnapshot? _cloudSnapshot;

  @override
  void initState() {
    super.initState();
    SupabaseService.instance.addListener(_onSupabaseChanged);
    if (SupabaseService.instance.isLoggedIn) {
      SupabaseService.instance.refreshFriendships();
      SupabaseService.instance.fetchJointPlaylists();
      _loadCloudSnapshot();
    }
  }

  @override
  void dispose() {
    SupabaseService.instance.removeListener(_onSupabaseChanged);
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onSupabaseChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadCloudSnapshot() async {
    final snap = await SupabaseService.instance.fetchCloudPlaybackSnapshot();
    if (mounted) {
      setState(() {
        _cloudSnapshot = snap;
      });
    }
  }

  Future<void> _performSearch(String q) async {
    if (q.trim().isEmpty) {
      setState(() {
        _searchResults = [];
        _searching = false;
      });
      return;
    }
    setState(() => _searching = true);
    try {
      final results = await SupabaseService.instance.searchUsers(q);
      if (mounted) {
        setState(() {
          _searchResults = results;
          _searching = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _searching = false);
    }
  }

  Future<void> _openEditProfileDialog() async {
    final sb = SupabaseService.instance;
    final profile = sb.profile;
    if (profile == null) return;

    final nameCtrl = TextEditingController(text: profile.displayName);
    final userCtrl = TextEditingController(text: profile.username);
    String? pickedAvatar;
    bool saving = false;
    String? errorMsg;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) {
          final theme = widget.theme;
          final accent = theme.effectiveAccent;
          final text = theme.effectiveText;
          final sub = theme.secondaryText;

          return AlertDialog(
            backgroundColor: theme.effectiveSurface,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
            title: Text('Editar perfil', style: TextStyle(color: text, fontWeight: FontWeight.w700)),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  GestureDetector(
                    onTap: () async {
                      final picker = ImagePicker();
                      final img = await picker.pickImage(
                        source: ImageSource.gallery,
                        maxWidth: 512,
                        maxHeight: 512,
                        imageQuality: 85,
                      );
                      if (img != null) {
                        setDlgState(() => pickedAvatar = img.path);
                      }
                    },
                    child: Stack(
                      alignment: Alignment.bottomRight,
                      children: [
                        _buildAvatar(
                          avatarUrl: profile.avatarUrl,
                          localFile: pickedAvatar,
                          radius: 40,
                          accent: accent,
                          text: text,
                        ),
                        Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
                          child: const Icon(LucideIcons.camera, size: 14, color: Colors.black),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: nameCtrl,
                    style: TextStyle(color: text),
                    decoration: InputDecoration(
                      labelText: 'Nombre',
                      labelStyle: TextStyle(color: sub),
                      filled: true,
                      fillColor: text.withValues(alpha: 0.06),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: userCtrl,
                    style: TextStyle(color: text),
                    decoration: InputDecoration(
                      labelText: 'Username',
                      prefixText: '@',
                      labelStyle: TextStyle(color: sub),
                      filled: true,
                      fillColor: text.withValues(alpha: 0.06),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                  if (errorMsg != null) ...[
                    const SizedBox(height: 10),
                    Text(errorMsg!, style: const TextStyle(color: Color(0xFFEF4444), fontSize: 12)),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: saving ? null : () => Navigator.pop(ctx),
                child: Text('Cancelar', style: TextStyle(color: sub)),
              ),
              ElevatedButton(
                onPressed: saving
                    ? null
                    : () async {
                        setDlgState(() {
                          saving = true;
                          errorMsg = null;
                        });
                        try {
                          await sb.updateProfile(
                            displayName: nameCtrl.text,
                            username: userCtrl.text,
                            avatarFilePath: pickedAvatar,
                          );
                          if (ctx.mounted) Navigator.pop(ctx);
                        } catch (e) {
                          setDlgState(() {
                            saving = false;
                            errorMsg = e.toString().replaceAll('Exception: ', '');
                          });
                        }
                      },
                style: ElevatedButton.styleFrom(
                  backgroundColor: accent,
                  foregroundColor: Colors.black,
                ),
                child: Text(saving ? 'Guardando...' : 'Guardar'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _openOrCreateJointPlaylist(UserProfile friend) async {
    final sb = SupabaseService.instance;
    final me = sb.profile;
    if (me == null) return;
    final myId = sb.userId ?? '';
    final meIsA = myId.compareTo(friend.id) < 0;
    final userAProf = meIsA ? me : friend;
    final userBProf = meIsA ? friend : me;

    // Check if one already exists
    JointPlaylist? existing;
    for (final jp in sb.jointPlaylists) {
      if ((jp.userA == userAProf.id && jp.userB == userBProf.id)) {
        existing = jp;
        break;
      }
    }

    if (existing == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Creando playlist conjunta con ${friend.displayName}...'),
          duration: const Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
      final myLiked = RustEngine.instance.getLikedTracksSync();
      List<Track> myRecent = [];
      try {
        final feed = await RustEngine.instance.getHomeFeed().timeout(const Duration(seconds: 5));
        myRecent = feed.recent;
      } catch (_) {}
      existing = await sb.createOrRefreshJointPlaylist(
        friend: friend,
        myLiked: myLiked,
        myRecent: myRecent,
      );
    }

    if (!mounted) return;
    await JointPlaylistSheet.show(
      context,
      playlist: existing,
      userAProfile: userAProf,
      userBProfile: userBProf,
      theme: widget.theme,
      player: widget.player,
      onOpenTrackMenu: widget.onOpenTrackMenu ?? (_) {},
    );
  }

  Widget _buildAvatar({
    required String avatarUrl,
    String? localFile,
    required double radius,
    required Color accent,
    required Color text,
  }) {
    if (localFile != null && localFile.isNotEmpty) {
      return CircleAvatar(
        radius: radius,
        backgroundImage: FileImage(File(localFile)),
      );
    }
    if (avatarUrl.isNotEmpty) {
      return CircleAvatar(
        radius: radius,
        backgroundColor: accent.withValues(alpha: 0.16),
        backgroundImage: CachedNetworkImageProvider(avatarUrl),
      );
    }
    return CircleAvatar(
      radius: radius,
      backgroundColor: accent.withValues(alpha: 0.16),
      child: Icon(LucideIcons.user, color: accent, size: radius * 0.9),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final accent = theme.effectiveAccent;
    final text = theme.effectiveText;
    final sub = theme.secondaryText;
    final sb = SupabaseService.instance;

    if (!sb.isLoggedIn) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: GlassContainer(
            theme: theme,
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(LucideIcons.users, color: accent, size: 42),
                const SizedBox(height: 12),
                Text(
                  'Modo Offline Activo',
                  style: TextStyle(color: text, fontSize: 18, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Text(
                  'Inicia sesión o crea tu cuenta para sincronizar tu música en la nube, continuar donde quedaste en otro dispositivo y agregar amigos.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: sub, fontSize: 13),
                ),
                const SizedBox(height: 18),
                ElevatedButton.icon(
                  onPressed: widget.onOpenAuth,
                  icon: const Icon(LucideIcons.logIn, size: 18),
                  label: const Text('Iniciar sesión / Crear cuenta'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: accent,
                    foregroundColor: Colors.black,
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final profile = sb.profile;
    final incoming = sb.incomingRequests;
    final friends = sb.friends;
    final outgoingIds = sb.outgoingRequests.map((e) => e.peer.id).toSet();
    final friendIds = friends.map((e) => e.peer.id).toSet();
    final incomingIds = incoming.map((e) => e.peer.id).toSet();

    return RefreshIndicator(
      color: accent,
      onRefresh: () async {
        await sb.fetchMyProfile();
        await sb.refreshFriendships();
        await sb.fetchJointPlaylists();
        await _loadCloudSnapshot();
      },
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 150),
        children: [
          // Profile Card
          GlassContainer(
            theme: theme,
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                Row(
                  children: [
                    _buildAvatar(
                      avatarUrl: profile?.avatarUrl ?? '',
                      radius: 26,
                      accent: accent,
                      text: text,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            profile?.displayName ?? 'Usuario Spohrdz',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: text,
                              fontSize: 16.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '@${profile?.username ?? 'usuario'}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: accent, fontSize: 13, fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
                    PopupMenuButton<String>(
                      icon: Icon(LucideIcons.ellipsisVertical, color: sub, size: 20),
                      color: theme.effectiveSurface,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      onSelected: (val) async {
                        if (val == 'edit') {
                          await _openEditProfileDialog();
                        } else if (val == 'wrapped') {
                          WrappedStatsSheet.show(context, theme, widget.player);
                        } else if (val == 'logout') {
                          await sb.signOut();
                        }
                      },
                      itemBuilder: (_) => [
                        PopupMenuItem(
                          value: 'wrapped',
                          child: Row(
                            children: [
                              Icon(LucideIcons.barChart3, color: accent, size: 16),
                              const SizedBox(width: 10),
                              Text('Tu Wrapped y Backup', style: TextStyle(color: text, fontSize: 13.5)),
                            ],
                          ),
                        ),
                        PopupMenuItem(
                          value: 'edit',
                          child: Row(
                            children: [
                              Icon(LucideIcons.pencil, color: sub, size: 16),
                              const SizedBox(width: 10),
                              Text('Editar perfil', style: TextStyle(color: text, fontSize: 13.5)),
                            ],
                          ),
                        ),
                        const PopupMenuItem(
                          value: 'logout',
                          child: Row(
                            children: [
                              Icon(LucideIcons.logOut, color: Color(0xFFEF4444), size: 16),
                              SizedBox(width: 10),
                              Text('Cerrar sesión', style: TextStyle(color: Color(0xFFEF4444), fontSize: 13.5)),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: sb.isSyncing
                            ? null
                            : () async {
                                await widget.player.syncWithCloud();
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text('Biblioteca sincronizada con la nube.'),
                                      behavior: SnackBarBehavior.floating,
                                    ),
                                  );
                                }
                              },
                        icon: sb.isSyncing
                            ? const SizedBox(
                                width: 13,
                                height: 13,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : Icon(LucideIcons.cloud, size: 15, color: accent),
                        label: Text(
                          sb.isSyncing ? 'Sincronizando' : 'Sincronizar',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: text, fontSize: 12.5, fontWeight: FontWeight.w600),
                        ),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                          side: BorderSide(color: accent.withValues(alpha: 0.4)),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => DevicesHandoffSheet.show(context, theme, widget.player),
                        icon: Icon(
                          LucideIcons.monitorSmartphone,
                          size: 15,
                          color: sb.otherActiveDevice != null ? const Color(0xFF10B981) : sub,
                        ),
                        label: Text(
                          'Dispositivos',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: text, fontSize: 12.5, fontWeight: FontWeight.w600),
                        ),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                          side: BorderSide(color: text.withValues(alpha: 0.16)),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          // Cloud Handoff Card (Continuar desde otro dispositivo)
          if (_cloudSnapshot != null) ...[
            const SizedBox(height: 14),
            GlassContainer(
              theme: theme,
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: _cloudSnapshot!.track.coverUrl.isNotEmpty
                        ? CachedNetworkImage(
                            imageUrl: _cloudSnapshot!.track.coverUrl,
                            width: 48,
                            height: 48,
                            fit: BoxFit.cover,
                          )
                        : Container(
                            width: 48,
                            height: 48,
                            color: accent.withValues(alpha: 0.2),
                            child: Icon(LucideIcons.music, color: accent),
                          ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Continuar desde ${_cloudSnapshot!.deviceName}',
                          style: TextStyle(
                            color: accent,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          _cloudSnapshot!.track.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: text, fontSize: 14, fontWeight: FontWeight.w600),
                        ),
                        Text(
                          _cloudSnapshot!.track.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: sub, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  ElevatedButton.icon(
                    onPressed: () async {
                      final snap = _cloudSnapshot!;
                      await widget.player.resumeFromCloudSnapshot(snap);
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('Continuando "${snap.track.title}" aquí.'),
                            behavior: SnackBarBehavior.floating,
                          ),
                        );
                      }
                    },
                    icon: const Icon(LucideIcons.play, size: 14),
                    label: const Text('Aquí'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: accent,
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                ],
              ),
            ),
          ],

          // Incoming Friend Requests (In-app notification banner)
          if (incoming.isNotEmpty) ...[
            const SizedBox(height: 18),
            Row(
              children: [
                Icon(LucideIcons.bellRing, color: accent, size: 18),
                const SizedBox(width: 8),
                Text(
                  'Solicitudes de amistad (${incoming.length})',
                  style: TextStyle(color: text, fontSize: 15, fontWeight: FontWeight.w700),
                ),
              ],
            ),
            const SizedBox(height: 10),
            ...incoming.map((req) => Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: GlassContainer(
                    theme: theme,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    child: Row(
                      children: [
                        _buildAvatar(
                          avatarUrl: req.peer.avatarUrl,
                          radius: 20,
                          accent: accent,
                          text: text,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                req.peer.displayName,
                                style: TextStyle(color: text, fontWeight: FontWeight.w600),
                              ),
                              Text(
                                '@${req.peer.username}',
                                style: TextStyle(color: sub, fontSize: 12),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Rechazar',
                          icon: const Icon(LucideIcons.x, color: Color(0xFFEF4444), size: 20),
                          onPressed: () => sb.removeFriendship(req.id),
                        ),
                        ElevatedButton(
                          onPressed: () => sb.acceptFriendRequest(req.id),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: accent,
                            foregroundColor: Colors.black,
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                          child: const Text('Aceptar', style: TextStyle(fontWeight: FontWeight.w700)),
                        ),
                      ],
                    ),
                  ),
                )),
          ],

          // Search Users to Add Friend
          const SizedBox(height: 18),
          Text(
            'Agregar amigos',
            style: TextStyle(color: text, fontSize: 15, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _searchCtrl,
            style: TextStyle(color: text, fontSize: 14),
            onChanged: _performSearch,
            decoration: InputDecoration(
              hintText: 'Buscar por @username o nombre...',
              hintStyle: TextStyle(color: sub.withValues(alpha: 0.55)),
              prefixIcon: Icon(LucideIcons.search, color: sub, size: 18),
              suffixIcon: _searching
                  ? const Padding(
                      padding: EdgeInsets.all(12),
                      child: SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                    )
                  : (_searchCtrl.text.isNotEmpty
                      ? IconButton(
                          icon: Icon(LucideIcons.x, size: 16, color: sub),
                          onPressed: () {
                            _searchCtrl.clear();
                            _performSearch('');
                          },
                        )
                      : null),
              filled: true,
              fillColor: text.withValues(alpha: 0.06),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
            ),
          ),

          if (_searchResults.isNotEmpty) ...[
            const SizedBox(height: 10),
            ..._searchResults.map((u) {
              final isFriend = friendIds.contains(u.id);
              final isSent = outgoingIds.contains(u.id);
              final isIncoming = incomingIds.contains(u.id);

              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: GlassContainer(
                  theme: theme,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  child: Row(
                    children: [
                      _buildAvatar(
                        avatarUrl: u.avatarUrl,
                        radius: 20,
                        accent: accent,
                        text: text,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(u.displayName, style: TextStyle(color: text, fontWeight: FontWeight.w600)),
                            Text('@${u.username}', style: TextStyle(color: sub, fontSize: 12)),
                          ],
                        ),
                      ),
                      if (isFriend)
                        Text('Amigos', style: TextStyle(color: accent, fontSize: 12, fontWeight: FontWeight.w600))
                      else if (isSent)
                        Text('Enviada', style: TextStyle(color: sub, fontSize: 12))
                      else if (isIncoming)
                        Text('Te invitó', style: TextStyle(color: accent, fontSize: 12))
                      else
                        ElevatedButton.icon(
                          onPressed: () async {
                            try {
                              await sb.sendFriendRequest(u.id);
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text('Solicitud enviada a @${u.username}'),
                                    behavior: SnackBarBehavior.floating,
                                  ),
                                );
                              }
                            } catch (e) {
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text('Error: $e')),
                                );
                              }
                            }
                          },
                          icon: const Icon(LucideIcons.userPlus, size: 14),
                          label: const Text('Agregar'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: accent,
                            foregroundColor: Colors.black,
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                        ),
                    ],
                  ),
                ),
              );
            }),
          ],

          // Friends List + Live Listening Activity
          const SizedBox(height: 20),
          Text(
            'Tus amigos (${friends.length})',
            style: TextStyle(color: text, fontSize: 15, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 10),
          if (friends.isEmpty)
            GlassContainer(
              theme: theme,
              padding: const EdgeInsets.all(20),
              child: Text(
                'Aún no tienes amigos agregados. Busca a tus panas por su @username arriba para ver qué están escuchando.',
                textAlign: TextAlign.center,
                style: TextStyle(color: sub, fontSize: 13),
              ),
            )
          else
            ...friends.map((f) {
              final track = f.peer.currentTrack;
              final active = f.peer.isPlaying && f.peer.isRecentlyActive && track != null;
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: GlassContainer(
                  theme: theme,
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    children: [
                      Stack(
                        children: [
                          _buildAvatar(
                            avatarUrl: f.peer.avatarUrl,
                            radius: 22,
                            accent: accent,
                            text: text,
                          ),
                          if (active)
                            Positioned(
                              right: 0,
                              bottom: 0,
                              child: Container(
                                width: 12,
                                height: 12,
                                decoration: BoxDecoration(
                                  color: const Color(0xFF10B981),
                                  shape: BoxShape.circle,
                                  border: Border.all(color: theme.effectiveSurface, width: 2),
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    f.peer.displayName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(color: text, fontWeight: FontWeight.w600, fontSize: 14.5),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text('@${f.peer.username}', style: TextStyle(color: sub, fontSize: 12)),
                              ],
                            ),
                            const SizedBox(height: 3),
                            if (track != null)
                              Row(
                                children: [
                                  Icon(
                                    active ? LucideIcons.volume2 : LucideIcons.music,
                                    size: 13,
                                    color: active ? const Color(0xFF10B981) : sub,
                                  ),
                                  const SizedBox(width: 5),
                                  Expanded(
                                    child: Text(
                                      '${track.title} · ${track.artist}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: active ? const Color(0xFF10B981) : sub,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ),
                                ],
                              )
                            else
                              Text(
                                'Sin actividad reciente',
                                style: TextStyle(color: sub.withValues(alpha: 0.7), fontSize: 12),
                              ),
                          ],
                        ),
                      ),
                      if (track != null)
                        IconButton(
                          tooltip: 'Escuchar esta canción',
                          icon: Icon(LucideIcons.play, color: accent, size: 18),
                          onPressed: () => widget.player.playTrack(track),
                        ),
                      IconButton(
                        tooltip: 'Playlist conjunta (Fusión)',
                        icon: Icon(LucideIcons.disc3, color: accent, size: 18),
                        onPressed: () => _openOrCreateJointPlaylist(f.peer),
                      ),
                      IconButton(
                        tooltip: 'Eliminar amigo',
                        icon: Icon(LucideIcons.userMinus, color: sub.withValues(alpha: 0.7), size: 16),
                        onPressed: () => sb.removeFriendship(f.id),
                      ),
                    ],
                  ),
                ),
              );
            }),

          // Joint Playlists Section
          if (sb.jointPlaylists.isNotEmpty) ...[
            const SizedBox(height: 20),
            Text(
              'Playlists conjuntas (${sb.jointPlaylists.length})',
              style: TextStyle(color: text, fontSize: 15, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 10),
            ...sb.jointPlaylists.map((jp) {
              final myId = sb.userId ?? '';
              final friendId = jp.userA == myId ? jp.userB : jp.userA;
              UserProfile? friendProf;
              for (final f in friends) {
                if (f.peer.id == friendId) {
                  friendProf = f.peer;
                  break;
                }
              }
              if (friendProf == null) return const SizedBox.shrink();
              final me = sb.profile!;
              final meIsA = myId.compareTo(friendProf.id) < 0;
              final uA = meIsA ? me : friendProf;
              final uB = meIsA ? friendProf : me;

              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => JointPlaylistSheet.show(
                    context,
                    playlist: jp,
                    userAProfile: uA,
                    userBProfile: uB,
                    theme: theme,
                    player: widget.player,
                    onOpenTrackMenu: widget.onOpenTrackMenu ?? (_) {},
                  ),
                  child: GlassContainer(
                    theme: theme,
                    padding: const EdgeInsets.all(14),
                    child: Row(
                      children: [
                        Icon(LucideIcons.disc3, color: accent, size: 24),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                jp.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: text, fontWeight: FontWeight.w700, fontSize: 14.5),
                              ),
                              Text(
                                '${jp.tracks.length} canciones · ${jp.affinityPercent}% afinidad musical',
                                style: TextStyle(color: accent, fontSize: 12, fontWeight: FontWeight.w600),
                              ),
                            ],
                          ),
                        ),
                        Icon(LucideIcons.chevronRight, color: sub, size: 18),
                      ],
                    ),
                  ),
                ),
              );
            }),
          ],
        ],
      ),
    );
  }
}
