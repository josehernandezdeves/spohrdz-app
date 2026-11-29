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
import 'screens/home_screen.dart';
import 'screens/library_screen.dart';
import 'screens/now_playing_screen.dart';
import 'screens/onboarding_screen.dart';
import 'screens/search_screen.dart';
import 'screens/theme_studio_screen.dart';
import 'theme/theme_controller.dart';
import 'widgets/glass_widgets.dart';

late SpohrdzAudioHandler _audioHandler;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
  ));

  final dir = await getApplicationDocumentsDirectory();
  await RustEngine.instance.init(dir.path);

  _audioHandler = await AudioService.init(
    builder: () => SpohrdzAudioHandler(),
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'com.spohrdz.audio.v2',
      androidNotificationChannelName: 'Spohrdz Reproductor',
      androidNotificationChannelDescription: 'Controles multimedia de Spohrdz',
      androidNotificationOngoing: true,
      androidStopForegroundOnPause: true,
      androidNotificationIcon: 'drawable/ic_notification',
      androidShowNotificationBadge: true,
      notificationColor: const Color(0xFF1DB954),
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
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.themeController,
      builder: (context, _) {
        return MaterialApp(
          title: 'Spohrdz',
          debugShowCheckedModeBanner: false,
          theme: ThemeData(
            brightness: Brightness.dark,
            scaffoldBackgroundColor: widget.themeController.effectiveBackground,
            colorScheme: ColorScheme.dark(
              primary: widget.themeController.effectiveAccent,
              surface: widget.themeController.effectiveSurface,
            ),
            useMaterial3: true,
          ),
          home: _showOnboarding
              ? OnboardingScreen(
                  theme: widget.themeController,
                  onFinished: _completeOnboarding,
                )
              : MainShell(
                  theme: widget.themeController,
                  player: widget.playerController,
                  onOpenTasteSurvey: () => setState(() => _showOnboarding = true),
                ),
        );
      },
    );
  }
}

class MainShell extends StatefulWidget {
  final ThemeController theme;
  final PlayerController player;
  final VoidCallback onOpenTasteSurvey;

  const MainShell({
    super.key,
    required this.theme,
    required this.player,
    required this.onOpenTasteSurvey,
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
    return AnimatedBuilder(
      animation: Listenable.merge([widget.theme, widget.player]),
      builder: (context, _) {
        final theme = widget.theme;
        final cfg = theme.config;
        final curr = widget.player.currentTrack;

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
                            icon: LucideIcons.palette,
                            label: 'Tema',
                            active: _tabIndex == 3,
                            theme: theme,
                            onTap: () => setState(() => _tabIndex = 3),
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

  const _NavItem({
    required this.icon,
    required this.label,
    required this.active,
    required this.theme,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = active ? theme.effectiveAccent : theme.secondaryText;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: color, size: 22),
            const SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(
                color: color,
                fontSize: 11,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
