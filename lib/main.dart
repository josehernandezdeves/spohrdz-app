import 'dart:io';
import 'dart:ui';

import 'package:audio_service/audio_service.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/app_updater.dart';
import 'core/rust_bridge.dart';
import 'models/models.dart';
import 'player/audio_controller.dart';
import 'screens/auth_screen.dart';
import 'screens/friends_screen.dart';
import 'screens/home_screen.dart';
import 'screens/library_screen.dart';
import 'screens/now_playing_screen.dart';
import 'screens/onboarding_screen.dart';
import 'screens/search_screen.dart';
import 'screens/theme_studio_screen.dart';
import 'services/discord_rpc_service.dart';
import 'services/p2p_sync_service.dart';
import 'services/supabase_service.dart';
import 'theme/theme_controller.dart';
import 'widgets/devices_handoff_sheet.dart';
import 'widgets/glass_widgets.dart';
import 'widgets/queue_sheet.dart';
import 'widgets/sync_pairing_sheet.dart';
import 'widgets/wrapped_stats_sheet.dart';

late SpohrdzAudioHandler _audioHandler;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
  ));

  final dir = await getApplicationDocumentsDirectory();
  await RustEngine.instance.init(dir.path);
  await SupabaseService.instance.init();
  if (Platform.isWindows) {
    await DiscordRpcService.instance.init();
  }

  _audioHandler = await AudioService.init(
    builder: () => SpohrdzAudioHandler(),
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'com.spohrdz.audio.v3',
      androidNotificationChannelName: 'Spohrdz Reproductor',
      androidNotificationChannelDescription: 'Controles multimedia y reproducción de Spohrdz',
      androidNotificationOngoing: true,
      androidStopForegroundOnPause: true,
      androidNotificationIcon: 'mipmap/ic_launcher',
      androidShowNotificationBadge: true,
    ),
  );

  final themeController = ThemeController();
  await themeController.load();

  final prefs = await SharedPreferences.getInstance();
  final showOnboarding = !(prefs.getBool('spohrdz_onboarding_done_v1') ?? false);

  final playerController = PlayerController(
    audioHandler: _audioHandler,
    themeController: themeController,
  );

  if (SupabaseService.instance.isLoggedIn) {
    // Hybrid sync: merge cloud <-> local in background without blocking startup
    Future.delayed(const Duration(seconds: 1), () {
      playerController.syncWithCloud();
    });
  }

  runApp(SpohrdzApp(
    themeController: themeController,
    playerController: playerController,
    initialShowOnboarding: showOnboarding,
  ));
}

class SpohrdzApp extends StatefulWidget {
  final ThemeController themeController;
  final PlayerController playerController;
  final bool initialShowOnboarding;

  const SpohrdzApp({
    super.key,
    required this.themeController,
    required this.playerController,
    required this.initialShowOnboarding,
  });

  @override
  State<SpohrdzApp> createState() => _SpohrdzAppState();
}

class _SpohrdzAppState extends State<SpohrdzApp> {
  late bool _showOnboarding;
  bool _offlineBypass = false;

  @override
  void initState() {
    super.initState();
    _showOnboarding = widget.initialShowOnboarding;
  }

  Future<void> _completeOnboarding() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('spohrdz_onboarding_done_v1', true);
    if (mounted) {
      setState(() => _showOnboarding = false);
    }
    widget.playerController.scheduleCloudSync();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([widget.themeController, SupabaseService.instance]),
      builder: (context, _) {
        final sb = SupabaseService.instance;
        Widget homeWidget;
        if (!sb.isLoggedIn && !_offlineBypass) {
          homeWidget = AuthScreen(
            theme: widget.themeController,
            onAuthenticated: () async {
              // Automatically migrate existing local SQLite data to Supabase & pull cloud library
              await widget.playerController.syncWithCloud();
              final prefs = await SharedPreferences.getInstance();
              final done = prefs.getBool('spohrdz_onboarding_done_v1') ?? false;
              if (mounted) {
                setState(() {
                  _offlineBypass = false;
                  _showOnboarding = !done;
                });
              }
            },
            onContinueOffline: () {
              setState(() => _offlineBypass = true);
            },
          );
        } else if (_showOnboarding) {
          homeWidget = OnboardingScreen(
            theme: widget.themeController,
            onFinished: _completeOnboarding,
          );
        } else {
          homeWidget = MainShell(
            theme: widget.themeController,
            player: widget.playerController,
            onOpenTasteSurvey: () => setState(() => _showOnboarding = true),
            onOpenAuth: () => setState(() => _offlineBypass = false),
          );
        }

        return MaterialApp(
          title: 'Spohrdz',
          debugShowCheckedModeBanner: false,
          builder: Platform.isWindows
              ? (context, child) => ExcludeSemantics(child: child ?? const SizedBox.shrink())
              : null,
          theme: ThemeData(
            brightness: Brightness.dark,
            scaffoldBackgroundColor: widget.themeController.effectiveBackground,
            colorScheme: ColorScheme.dark(
              primary: widget.themeController.effectiveAccent,
              surface: widget.themeController.effectiveSurface,
            ),
            useMaterial3: true,
          ),
          home: homeWidget,
        );
      },
    );
  }
}

class MainShell extends StatefulWidget {
  final ThemeController theme;
  final PlayerController player;
  final VoidCallback onOpenTasteSurvey;
  final VoidCallback onOpenAuth;

  const MainShell({
    super.key,
    required this.theme,
    required this.player,
    required this.onOpenTasteSurvey,
    required this.onOpenAuth,
  });

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int _tabIndex = 0;
  String? _lastShownError;
  String? _lastShownStatus;

  @override
  void initState() {
    super.initState();
    widget.player.addListener(_handlePlayerMessages);
    Future.delayed(const Duration(seconds: 2), _checkGitHubUpdate);
  }

  Future<void> _checkGitHubUpdate() async {
    final info = await AppUpdater.checkForUpdate();
    if (info != null && mounted) {
      AppUpdater.showUpdateDialog(context, widget.theme, info);
    }
  }

  @override
  void dispose() {
    widget.player.removeListener(_handlePlayerMessages);
    super.dispose();
  }

  void _handlePlayerMessages() {
    if (!mounted) return;
    final err = widget.player.errorMessage;
    if (err != null && err != _lastShownError) {
      _lastShownError = err;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(err, style: TextStyle(color: widget.theme.effectiveText)),
          backgroundColor: widget.theme.effectiveSurface.withValues(alpha: 0.95),
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 140),
          duration: const Duration(seconds: 3),
        ),
      );
      widget.player.clearError();
    }
    final status = widget.player.statusMessage;
    if (status != null && status != _lastShownStatus) {
      _lastShownStatus = status;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(status, style: TextStyle(color: widget.theme.effectiveText)),
          backgroundColor: widget.theme.effectiveSurface.withValues(alpha: 0.95),
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 140),
          duration: const Duration(seconds: 3),
        ),
      );
      widget.player.clearStatus();
    }
  }

  void _openTrackMenu(Track track) {
    final theme = widget.theme;
    final text = theme.effectiveText;
    final accent = theme.effectiveAccent;

    showModalBottomSheet(
      context: context,
      backgroundColor: theme.effectiveSurface.withValues(alpha: 0.95),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(theme.config.cornerRadius)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: TrackArtwork(track: track, size: 48, radius: 10, theme: theme),
                title: Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: text, fontWeight: FontWeight.w700)),
                subtitle: Text('${track.artist} · ${track.primaryGenre}',
                    style: TextStyle(color: theme.secondaryText, fontSize: 12)),
              ),
              Divider(color: text.withValues(alpha: 0.1)),
              ListTile(
                leading: Icon(LucideIcons.radio, color: accent),
                title: Text('Iniciar radio similar', style: TextStyle(color: text)),
                onTap: () {
                  Navigator.pop(ctx);
                  widget.player.startRadio(track);
                },
              ),
              ListTile(
                leading: Icon(LucideIcons.listStart, color: accent),
                title: Text('Reproducir a continuación', style: TextStyle(color: text)),
                onTap: () {
                  Navigator.pop(ctx);
                  widget.player.playNext(track);
                },
              ),
              ListTile(
                leading: Icon(LucideIcons.listMusic, color: text),
                title: Text('Añadir a la cola', style: TextStyle(color: text)),
                onTap: () {
                  Navigator.pop(ctx);
                  widget.player.addToQueue(track);
                },
              ),
              ListTile(
                leading: Icon(
                  track.isDownloaded
                      ? LucideIcons.trash2
                      : LucideIcons.download,
                  color: track.isDownloaded ? Colors.redAccent : accent,
                ),
                title: Text(
                  track.isDownloaded ? 'Eliminar descarga offline' : 'Descargar para modo offline',
                  style: TextStyle(color: text),
                ),
                onTap: () async {
                  Navigator.pop(ctx);
                  if (track.isDownloaded) {
                    await widget.player.deleteOffline(track.id);
                  } else {
                    await widget.player.downloadOffline(track);
                  }
                },
              ),
              ListTile(
                leading: Icon(LucideIcons.listMusic, color: text),
                title: Text('Agregar a playlist', style: TextStyle(color: text)),
                onTap: () {
                  Navigator.pop(ctx);
                  _pickPlaylistForTrack(track);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pickPlaylistForTrack(Track track) async {
    final playlists = await RustEngine.instance.listPlaylists();
    if (!mounted) return;
    final theme = widget.theme;
    await showModalBottomSheet(
      context: context,
      backgroundColor: theme.effectiveSurface.withValues(alpha: 0.96),
      builder: (ctx) => SafeArea(
        child: playlists.isEmpty
            ? Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'Primero crea una playlist en la pestaña Biblioteca.',
                  style: TextStyle(color: theme.effectiveText),
                ),
              )
            : ListView(
                shrinkWrap: true,
                children: playlists.map((pl) {
                  return ListTile(
                    leading: Icon(LucideIcons.listMusic,
                        color: theme.effectiveAccent),
                    title: Text(pl.name, style: TextStyle(color: theme.effectiveText)),
                    onTap: () async {
                      await RustEngine.instance.addToPlaylist(pl.id, track);
                      if (ctx.mounted) Navigator.pop(ctx);
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Añadida a ${pl.name}')),
                        );
                      }
                    },
                  );
                }).toList(),
              ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;
    final isDesktop = screenWidth >= 750;

    return AnimatedBuilder(
      animation: Listenable.merge([widget.theme, widget.player, SupabaseService.instance]),
      builder: (context, _) {
        final theme = widget.theme;
        final cfg = theme.config;
        final curr = widget.player.currentTrack;
        final pendingFriends = SupabaseService.instance.pendingRequestCount;

        if (isDesktop) {
          return CallbackShortcuts(
            bindings: <ShortcutActivator, VoidCallback>{
              const SingleActivator(LogicalKeyboardKey.arrowRight, control: true): () => widget.player.next(),
              const SingleActivator(LogicalKeyboardKey.arrowLeft, control: true): () => widget.player.previous(),
              const SingleActivator(LogicalKeyboardKey.keyM, control: true): () => widget.player.toggleMute(),
              const SingleActivator(LogicalKeyboardKey.space, control: true): () => widget.player.togglePlayPause(),
            },
            child: Focus(
              autofocus: true,
              child: Scaffold(
                backgroundColor: theme.effectiveBackground,
                body: Column(
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          _DesktopSidebar(
                            tabIndex: _tabIndex,
                            theme: theme,
                            pendingFriendRequests: pendingFriends,
                            onTabSelected: (i) => setState(() => _tabIndex = i),
                            onOpenSync: () => SyncPairingSheet.show(context, theme, player: widget.player),
                            onOpenWrapped: () => WrappedStatsSheet.show(context, theme, widget.player),
                          ),
                          Expanded(
                            child: IndexedStack(
                              index: _tabIndex,
                              children: [
                                HomeScreen(
                                  theme: theme,
                                  player: widget.player,
                                  onNavigateTab: (i) => setState(() => _tabIndex = i),
                                  onOpenTrackMenu: _openTrackMenu,
                                  onOpenTasteSurvey: widget.onOpenTasteSurvey,
                                ),
                                SearchScreen(
                                  theme: theme,
                                  player: widget.player,
                                  onOpenTrackMenu: _openTrackMenu,
                                ),
                                LibraryScreen(
                                  theme: theme,
                                  player: widget.player,
                                  onOpenTrackMenu: _openTrackMenu,
                                ),
                                FriendsProfileScreen(
                                  theme: theme,
                                  player: widget.player,
                                  onOpenAuth: widget.onOpenAuth,
                                  onOpenTrackMenu: _openTrackMenu,
                                ),
                                ThemeStudioScreen(theme: theme, player: widget.player),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    _DesktopBottomBar(
                      track: curr,
                      theme: theme,
                      player: widget.player,
                      onOpenTrackMenu: _openTrackMenu,
                    ),
                  ],
                ),
              ),
            ),
          );
        }

        return Scaffold(
          backgroundColor: theme.effectiveBackground,
          body: Stack(
            fit: StackFit.expand,
            children: [
              // Animated base background
              AnimatedContainer(
                duration: const Duration(milliseconds: 500),
                color: theme.effectiveBackground,
              ),

              // Custom gallery image background OR lightweight atmospheric backdrop
              if (cfg.backgroundImagePath != null && File(cfg.backgroundImagePath!).existsSync())
                Opacity(
                  opacity: cfg.coverBackdropOpacity.clamp(0.15, 0.85),
                  child: Image.file(
                    File(cfg.backgroundImagePath!),
                    cacheWidth: 720,
                    fit: BoxFit.cover,
                  ),
                )
              else if (cfg.coverBackdropEnabled && curr != null && !cfg.performanceMode)
                Opacity(
                  opacity: cfg.coverBackdropOpacity,
                  child: ImageFiltered(
                    imageFilter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                    child: (curr.localCoverPath != null && File(curr.localCoverPath!).existsSync())
                        ? Image.file(File(curr.localCoverPath!), cacheWidth: 256, fit: BoxFit.cover)
                        : (curr.coverUrl.isNotEmpty
                            ? CachedNetworkImage(
                                imageUrl: curr.coverUrl,
                                memCacheWidth: 256,
                                fit: BoxFit.cover,
                              )
                            : const SizedBox.shrink()),
                  ),
                ),

              // Subtle atmospheric gradient (zero GPU blur cost)
              Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      theme.effectiveSurface.withValues(alpha: cfg.coverBackdropEnabled ? 0.55 : 0.20),
                      theme.effectiveBackground.withValues(alpha: 0.92),
                    ],
                  ),
                ),
              ),

              // Main content
              SafeArea(
                bottom: false,
                child: IndexedStack(
                  index: _tabIndex,
                  children: [
                    HomeScreen(
                      theme: theme,
                      player: widget.player,
                      onNavigateTab: (i) => setState(() => _tabIndex = i),
                      onOpenTrackMenu: _openTrackMenu,
                      onOpenTasteSurvey: widget.onOpenTasteSurvey,
                    ),
                    SearchScreen(
                      theme: theme,
                      player: widget.player,
                      onOpenTrackMenu: _openTrackMenu,
                    ),
                    LibraryScreen(
                      theme: theme,
                      player: widget.player,
                      onOpenTrackMenu: _openTrackMenu,
                    ),
                    FriendsProfileScreen(
                      theme: theme,
                      player: widget.player,
                      onOpenAuth: widget.onOpenAuth,
                      onOpenTrackMenu: _openTrackMenu,
                    ),
                    ThemeStudioScreen(theme: theme, player: widget.player),
                  ],
                ),
              ),

              // Floating Mini-Player + Translucent Navigation Bar
              Positioned(
                left: 12,
                right: 12,
                bottom: MediaQuery.of(context).padding.bottom + 10,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (curr != null) ...[
                      _MiniPlayer(
                        track: curr,
                        theme: theme,
                        player: widget.player,
                        onTap: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => NowPlayingScreen(
                                theme: theme,
                                player: widget.player,
                                onOpenTrackMenu: _openTrackMenu,
                              ),
                            ),
                          );
                        },
                      ),
                      const SizedBox(height: 8),
                    ],
                    GlassContainer(
                      theme: theme,
                      opacityOverride: cfg.miniPlayerOpacity,
                      radiusOverride: cfg.cornerRadius + 4,
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceAround,
                        children: [
                          _NavItem(
                            icon: LucideIcons.house,
                            label: 'Inicio',
                            active: _tabIndex == 0,
                            theme: theme,
                            onTap: () => setState(() => _tabIndex = 0),
                          ),
                          _NavItem(
                            icon: LucideIcons.search,
                            label: 'Buscar',
                            active: _tabIndex == 1,
                            theme: theme,
                            onTap: () => setState(() => _tabIndex = 1),
                          ),
                          _NavItem(
                            icon: LucideIcons.library,
                            label: 'Biblioteca',
                            active: _tabIndex == 2,
                            theme: theme,
                            onTap: () => setState(() => _tabIndex = 2),
                          ),
                          _NavItem(
                            icon: LucideIcons.users,
                            label: 'Amigos',
                            active: _tabIndex == 3,
                            badgeCount: pendingFriends,
                            theme: theme,
                            onTap: () => setState(() => _tabIndex = 3),
                          ),
                          _NavItem(
                            icon: LucideIcons.palette,
                            label: 'Tema',
                            active: _tabIndex == 4,
                            theme: theme,
                            onTap: () => setState(() => _tabIndex = 4),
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
      },
    );
  }
}

class _MiniPlayer extends StatelessWidget {
  final Track track;
  final ThemeController theme;
  final PlayerController player;
  final VoidCallback onTap;

  const _MiniPlayer({
    required this.track,
    required this.theme,
    required this.player,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final accent = theme.effectiveAccent;
    final text = theme.effectiveText;
    final sub = theme.secondaryText;

    return RepaintBoundary(
      child: GestureDetector(
        onTap: onTap,
        child: GlassContainer(
          theme: theme,
          enableBlur: !theme.config.performanceMode,
          opacityOverride: theme.config.miniPlayerOpacity,
          padding: const EdgeInsets.fromLTRB(10, 8, 8, 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  TrackArtwork(track: track, size: 44, radius: 10, theme: theme),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          track.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: text, fontWeight: FontWeight.w600, fontSize: 13.5),
                        ),
                        Text(
                          track.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: sub, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  if (player.isLoadingTrack)
                    Padding(
                      padding: const EdgeInsets.all(10),
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2, color: accent),
                      ),
                    )
                  else
                    IconButton(
                      onPressed: player.togglePlayPause,
                      icon: Icon(
                        player.isPlaying
                            ? LucideIcons.pause
                            : LucideIcons.play,
                        color: text,
                        size: 22,
                      ),
                    ),
                  IconButton(
                    onPressed: player.next,
                    icon: Icon(
                      LucideIcons.skipForward,
                      color: text,
                      size: 20,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              ValueListenableBuilder<Duration>(
                valueListenable: player.positionNotifier,
                builder: (_, pos, __) {
                  final dur = player.durationNotifier.value;
                  final totalMs = dur.inMilliseconds > 0
                      ? dur.inMilliseconds
                      : (track.durationSec * 1000).clamp(1, 3600000);
                  final progress = (pos.inMilliseconds / totalMs).clamp(0.0, 1.0);
                  return ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: progress,
                      minHeight: 2.5,
                      backgroundColor: text.withValues(alpha: 0.14),
                      valueColor: AlwaysStoppedAnimation<Color>(accent),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final ThemeController theme;
  final VoidCallback onTap;
  final int badgeCount;

  const _NavItem({
    required this.icon,
    required this.label,
    required this.active,
    required this.theme,
    required this.onTap,
    this.badgeCount = 0,
  });

  @override
  Widget build(BuildContext context) {
    final color = active ? theme.effectiveAccent : theme.secondaryText;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                Icon(icon, color: color, size: 22),
                if (badgeCount > 0)
                  Positioned(
                    right: -6,
                    top: -4,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEF4444),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        '$badgeCount',
                        style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w800),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(
                color: color,
                fontSize: 10.5,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DesktopSidebar extends StatelessWidget {
  final int tabIndex;
  final ThemeController theme;
  final int pendingFriendRequests;
  final ValueChanged<int> onTabSelected;
  final VoidCallback onOpenSync;
  final VoidCallback onOpenWrapped;

  const _DesktopSidebar({
    required this.tabIndex,
    required this.theme,
    required this.pendingFriendRequests,
    required this.onTabSelected,
    required this.onOpenSync,
    required this.onOpenWrapped,
  });

  @override
  Widget build(BuildContext context) {
    final text = theme.effectiveText;
    final sub = theme.secondaryText;
    final accent = theme.effectiveAccent;
    final sync = P2pSyncService.instance;

    return Container(
      width: 220,
      decoration: BoxDecoration(
        color: theme.effectiveSurface.withValues(alpha: 0.75),
        border: Border(right: BorderSide(color: text.withValues(alpha: 0.08))),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(LucideIcons.music2, color: accent, size: 22),
              ),
              const SizedBox(width: 10),
              Text(
                'Spohrdz',
                style: TextStyle(
                  color: text,
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.5,
                ),
              ),
            ],
          ),
          const SizedBox(height: 28),
          _DesktopNavItem(
            icon: LucideIcons.house,
            label: 'Inicio',
            active: tabIndex == 0,
            theme: theme,
            onTap: () => onTabSelected(0),
          ),
          const SizedBox(height: 4),
          _DesktopNavItem(
            icon: LucideIcons.search,
            label: 'Buscar',
            active: tabIndex == 1,
            theme: theme,
            onTap: () => onTabSelected(1),
          ),
          const SizedBox(height: 4),
          _DesktopNavItem(
            icon: LucideIcons.library,
            label: 'Tu Biblioteca',
            active: tabIndex == 2,
            theme: theme,
            onTap: () => onTabSelected(2),
          ),
          const SizedBox(height: 4),
          _DesktopNavItem(
            icon: LucideIcons.users,
            label: 'Amigos y Perfil',
            active: tabIndex == 3,
            badgeCount: pendingFriendRequests,
            theme: theme,
            onTap: () => onTabSelected(3),
          ),
          const SizedBox(height: 4),
          _DesktopNavItem(
            icon: LucideIcons.palette,
            label: 'Ajustes y Tema',
            active: tabIndex == 4,
            theme: theme,
            onTap: () => onTabSelected(4),
          ),
          const Spacer(),
          InkWell(
            onTap: onOpenWrapped,
            borderRadius: BorderRadius.circular(12),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: accent.withValues(alpha: 0.3)),
              ),
              child: Row(
                children: [
                  Icon(LucideIcons.barChart3, size: 17, color: accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Tu Wrapped y Backup',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: text, fontSize: 12.5, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          AnimatedBuilder(
            animation: sync,
            builder: (ctx, _) {
              final isConnected = sync.isConnected;
              return InkWell(
                onTap: onOpenSync,
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: isConnected
                        ? const Color(0xFF10B981).withValues(alpha: 0.15)
                        : text.withValues(alpha: 0.05),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: isConnected
                          ? const Color(0xFF10B981).withValues(alpha: 0.4)
                          : text.withValues(alpha: 0.1),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        LucideIcons.wifi,
                        size: 18,
                        color: isConnected ? const Color(0xFF10B981) : sub,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          isConnected
                              ? (sync.connectedPeerName ?? 'Sincronizado')
                              : 'Wi-Fi P2P Sync',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: isConnected ? const Color(0xFF10B981) : text,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (isConnected)
                        Container(
                          width: 8,
                          height: 8,
                          decoration: const BoxDecoration(
                            shape: BoxShape.circle,
                            color: Color(0xFF10B981),
                          ),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _DesktopNavItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final int badgeCount;
  final ThemeController theme;
  final VoidCallback onTap;

  const _DesktopNavItem({
    required this.icon,
    required this.label,
    required this.active,
    this.badgeCount = 0,
    required this.theme,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final accent = theme.effectiveAccent;
    final text = theme.effectiveText;
    final sub = theme.secondaryText;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: active ? accent.withValues(alpha: 0.16) : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            Icon(icon, size: 20, color: active ? accent : sub),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: active ? text : sub,
                  fontSize: 14,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ),
            if (badgeCount > 0)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0xFFEF4444),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '$badgeCount',
                  style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _DesktopBottomBar extends StatelessWidget {
  final Track? track;
  final ThemeController theme;
  final PlayerController player;
  final void Function(Track) onOpenTrackMenu;

  const _DesktopBottomBar({
    required this.track,
    required this.theme,
    required this.player,
    required this.onOpenTrackMenu,
  });

  String _formatTime(Duration d) {
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final accent = theme.effectiveAccent;
    final text = theme.effectiveText;
    final sub = theme.secondaryText;

    return Container(
      height: 86,
      decoration: BoxDecoration(
        color: theme.effectiveSurface.withValues(alpha: 0.94),
        border: Border(top: BorderSide(color: text.withValues(alpha: 0.08))),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Row(
        children: [
          SizedBox(
            width: 260,
            child: track != null
                ? Row(
                    children: [
                      TrackArtwork(track: track!, size: 52, radius: 8, theme: theme),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              track!.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: text, fontWeight: FontWeight.w700, fontSize: 13.5),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              track!.artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: sub, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        icon: Icon(
                          track!.isLiked ? LucideIcons.heart : LucideIcons.heart,
                          size: 18,
                          color: track!.isLiked ? const Color(0xFFEF4444) : sub,
                        ),
                        onPressed: () => player.toggleLike(track!),
                      ),
                    ],
                  )
                : Text('Sin reproducción activa', style: TextStyle(color: sub, fontSize: 13)),
          ),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton(
                      icon: Icon(
                        LucideIcons.shuffle,
                        size: 17,
                        color: player.shuffle ? accent : sub,
                      ),
                      onPressed: player.toggleShuffle,
                    ),
                    IconButton(
                      icon: Icon(LucideIcons.skipBack, size: 20, color: text),
                      onPressed: player.previous,
                    ),
                    const SizedBox(width: 6),
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: accent,
                        shape: BoxShape.circle,
                      ),
                      child: IconButton(
                        padding: EdgeInsets.zero,
                        icon: Icon(
                          player.isPlaying ? LucideIcons.pause : LucideIcons.play,
                          size: 20,
                          color: Colors.black,
                        ),
                        onPressed: player.togglePlayPause,
                      ),
                    ),
                    const SizedBox(width: 6),
                    IconButton(
                      icon: Icon(LucideIcons.skipForward, size: 20, color: text),
                      onPressed: () => player.next(),
                    ),
                    IconButton(
                      icon: Icon(
                        player.repeatOne ? LucideIcons.repeat1 : LucideIcons.repeat,
                        size: 17,
                        color: player.repeatOne ? accent : sub,
                      ),
                      onPressed: player.toggleRepeatOne,
                    ),
                  ],
                ),
                ValueListenableBuilder<Duration>(
                  valueListenable: player.positionNotifier,
                  builder: (_, pos, __) {
                    final dur = player.durationNotifier.value;
                    final totalMs = dur.inMilliseconds > 0
                        ? dur.inMilliseconds
                        : ((track?.durationSec ?? 0) * 1000).clamp(1, 3600000);
                    final currentMs = pos.inMilliseconds.clamp(0, totalMs);
                    return Row(
                      children: [
                        Text(_formatTime(pos), style: TextStyle(color: sub, fontSize: 11)),
                        Expanded(
                          child: SliderTheme(
                            data: SliderThemeData(
                              activeTrackColor: accent,
                              inactiveTrackColor: text.withValues(alpha: 0.12),
                              thumbColor: accent,
                              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
                              trackHeight: 3,
                              overlayShape: const RoundSliderOverlayShape(overlayRadius: 10),
                            ),
                            child: Slider(
                              value: currentMs.toDouble(),
                              min: 0,
                              max: totalMs.toDouble(),
                              onChanged: (val) {
                                player.seekTo(Duration(milliseconds: val.toInt()));
                              },
                            ),
                          ),
                        ),
                        Text(
                          _formatTime(dur.inSeconds > 0 ? dur : Duration(seconds: track?.durationSec ?? 0)),
                          style: TextStyle(color: sub, fontSize: 11),
                        ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
          SizedBox(
            width: 280,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                IconButton(
                  tooltip: player.isMuted ? 'Activar sonido' : 'Silenciar (Ctrl+M)',
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    player.isMuted || player.volume == 0 ? LucideIcons.volumeX : LucideIcons.volume2,
                    size: 17,
                  ),
                  color: sub,
                  onPressed: player.toggleMute,
                ),
                SizedBox(
                  width: 82,
                  child: SliderTheme(
                    data: SliderThemeData(
                      activeTrackColor: accent,
                      inactiveTrackColor: text.withValues(alpha: 0.14),
                      thumbColor: accent,
                      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
                      trackHeight: 3,
                      overlayShape: const RoundSliderOverlayShape(overlayRadius: 9),
                    ),
                    child: Slider(
                      value: player.volume,
                      min: 0.0,
                      max: 1.0,
                      onChanged: (v) => player.setVolume(v),
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(LucideIcons.monitorSmartphone, size: 18),
                  color: SupabaseService.instance.otherActiveDevice != null
                      ? const Color(0xFF10B981)
                      : sub,
                  tooltip: 'Dispositivos y Handoff',
                  onPressed: () => DevicesHandoffSheet.show(context, theme, player),
                ),
                IconButton(
                  icon: const Icon(LucideIcons.listMusic, size: 18),
                  color: sub,
                  tooltip: 'Cola de reproducción',
                  onPressed: () => QueueSheet.show(context, theme, player),
                ),
                if (track != null)
                  IconButton(
                    icon: const Icon(LucideIcons.maximize2, size: 18),
                    color: sub,
                    tooltip: 'Pantalla completa',
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => NowPlayingScreen(
                            theme: theme,
                            player: player,
                            onOpenTrackMenu: onOpenTrackMenu,
                          ),
                        ),
                      );
                    },
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
