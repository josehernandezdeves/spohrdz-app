import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:video_player/video_player.dart';

import '../core/rust_bridge.dart';
import '../models/models.dart';
import '../player/audio_controller.dart';
import '../theme/theme_controller.dart';

class MusicVideoScreen extends StatefulWidget {
  final Track track;
  final ThemeController theme;
  final PlayerController player;

  const MusicVideoScreen({
    super.key,
    required this.track,
    required this.theme,
    required this.player,
  });

  @override
  State<MusicVideoScreen> createState() => _MusicVideoScreenState();
}

class _MusicVideoScreenState extends State<MusicVideoScreen> {
  VideoPlayerController? _controller;
  MusicVideoStream? _stream;
  bool _loading = true;
  String? _error;
  bool _showOverlay = true;
  bool _isLandscape = false;
  bool _muted = false;
  Timer? _hideTimer;

  @override
  void initState() {
    super.initState();
    // Pause background music so audio does not overlap with the video
    if (widget.player.isPlaying) {
      widget.player.togglePlayPause();
    }
    _loadVideo();
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _controller?.dispose();
    if (Platform.isAndroid || Platform.isIOS) {
      SystemChrome.setPreferredOrientations(DeviceOrientation.values);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    super.dispose();
  }

  void _scheduleHideOverlay() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && (_controller?.value.isPlaying ?? false)) {
        setState(() => _showOverlay = false);
      }
    });
  }

  Future<void> _loadVideo() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final stream = await RustEngine.instance.resolveMusicVideo(
        widget.track.title,
        widget.track.artist,
        widget.track.id,
      );
      if (!mounted) return;

      final ctrl = VideoPlayerController.networkUrl(
        Uri.parse(stream.url),
        httpHeaders: stream.headers,
        formatHint: stream.isHls ? VideoFormat.hls : null,
      );

      await ctrl.initialize();
      if (!mounted) {
        await ctrl.dispose();
        return;
      }

      ctrl.addListener(_onVideoTick);
      await ctrl.play();

      setState(() {
        _stream = stream;
        _controller = ctrl;
        _loading = false;
      });
      _scheduleHideOverlay();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  void _onVideoTick() {
    if (mounted) setState(() {});
  }

  void _togglePlayPause() {
    final c = _controller;
    if (c == null) return;
    if (c.value.isPlaying) {
      c.pause();
      _hideTimer?.cancel();
      setState(() => _showOverlay = true);
    } else {
      c.play();
      _scheduleHideOverlay();
      setState(() {});
    }
  }

  void _seekRelative(int seconds) {
    final c = _controller;
    if (c == null) return;
    final target = c.value.position + Duration(seconds: seconds);
    final clamped = Duration(
      milliseconds: target.inMilliseconds.clamp(0, c.value.duration.inMilliseconds),
    );
    c.seekTo(clamped);
    _scheduleHideOverlay();
  }

  void _toggleOrientation() {
    if (!Platform.isAndroid && !Platform.isIOS) return;
    setState(() => _isLandscape = !_isLandscape);
    if (_isLandscape) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    } else {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    }
  }

  String _fmt(Duration d) {
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final accent = widget.theme.effectiveAccent;
    final c = _controller;
    final isInit = c != null && c.value.isInitialized;
    final pos = isInit ? c.value.position : Duration.zero;
    final dur = isInit ? c.value.duration : Duration.zero;
    final isBuffering = isInit && c.value.isBuffering;

    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            setState(() => _showOverlay = !_showOverlay);
            if (_showOverlay) _scheduleHideOverlay();
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Center video surface
              Center(
                child: _loading
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircularProgressIndicator(color: accent, strokeWidth: 2.8),
                          const SizedBox(height: 16),
                          const Text(
                            'Buscando video musical...',
                            style: TextStyle(color: Colors.white70, fontSize: 14),
                          ),
                        ],
                      )
                    : _error != null
                        ? Padding(
                            padding: const EdgeInsets.all(28),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(LucideIcons.videoOff,
                                    color: Colors.white54, size: 46),
                                const SizedBox(height: 14),
                                const Text(
                                  'No se pudo cargar el video musical',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  _error!,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(color: Colors.white60, fontSize: 13),
                                ),
                                const SizedBox(height: 18),
                                FilledButton.icon(
                                  style: FilledButton.styleFrom(
                                    backgroundColor: accent,
                                    foregroundColor: Colors.black,
                                  ),
                                  onPressed: _loadVideo,
                                  icon: const Icon(LucideIcons.rotateCcw, size: 17),
                                  label: const Text(
                                    'Reintentar',
                                    style: TextStyle(fontWeight: FontWeight.w700),
                                  ),
                                ),
                              ],
                            ),
                          )
                        : isInit
                            ? AspectRatio(
                                aspectRatio: c.value.aspectRatio > 0
                                    ? c.value.aspectRatio
                                    : 16 / 9,
                                child: VideoPlayer(c),
                              )
                            : const SizedBox.shrink(),
              ),

              if (isBuffering && !_loading)
                Center(
                  child: CircularProgressIndicator(color: accent, strokeWidth: 2.6),
                ),

              // Controls overlay
              AnimatedOpacity(
                opacity: (_showOverlay || _loading || _error != null) ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 220),
                child: IgnorePointer(
                  ignoring: !(_showOverlay || _loading || _error != null),
                  child: Container(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.black87,
                          Colors.transparent,
                          Colors.transparent,
                          Colors.black87,
                        ],
                        stops: [0.0, 0.25, 0.72, 1.0],
                      ),
                    ),
                    child: Column(
                      children: [
                        // Top bar
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          child: Row(
                            children: [
                              IconButton(
                                onPressed: () => Navigator.pop(context),
                                icon: const Icon(LucideIcons.arrowLeft,
                                    color: Colors.white, size: 22),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      _stream?.title.isNotEmpty == true
                                          ? _stream!.title
                                          : widget.track.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 15,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    Text(
                                      _stream?.channel.isNotEmpty == true
                                          ? _stream!.channel
                                          : widget.track.artist,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                          color: Colors.white70, fontSize: 12),
                                    ),
                                  ],
                                ),
                              ),
                              if (isInit)
                                IconButton(
                                  tooltip: _muted ? 'Activar sonido' : 'Silenciar',
                                  onPressed: () {
                                    setState(() => _muted = !_muted);
                                    c.setVolume(_muted ? 0.0 : 1.0);
                                  },
                                  icon: Icon(
                                    _muted ? LucideIcons.volumeX : LucideIcons.volume2,
                                    color: Colors.white,
                                    size: 20,
                                  ),
                                ),
                              if (Platform.isAndroid || Platform.isIOS)
                                IconButton(
                                  tooltip: _isLandscape ? 'Vertical' : 'Pantalla completa',
                                  onPressed: _toggleOrientation,
                                  icon: Icon(
                                    _isLandscape
                                        ? LucideIcons.minimize2
                                        : LucideIcons.maximize2,
                                    color: Colors.white,
                                    size: 20,
                                  ),
                                ),
                            ],
                          ),
                        ),

                        const Spacer(),

                        // Center transport buttons
                        if (isInit)
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              IconButton(
                                onPressed: () => _seekRelative(-10),
                                icon: const Icon(LucideIcons.rotateCcw,
                                    color: Colors.white, size: 28),
                              ),
                              const SizedBox(width: 28),
                              GestureDetector(
                                onTap: _togglePlayPause,
                                child: Container(
                                  width: 64,
                                  height: 64,
                                  decoration: BoxDecoration(
                                    color: accent,
                                    shape: BoxShape.circle,
                                  ),
                                  child: Icon(
                                    c.value.isPlaying
                                        ? LucideIcons.pause
                                        : LucideIcons.play,
                                    color: Colors.black,
                                    size: 30,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 28),
                              IconButton(
                                onPressed: () => _seekRelative(10),
                                icon: const Icon(LucideIcons.rotateCw,
                                    color: Colors.white, size: 28),
                              ),
                            ],
                          ),

                        const Spacer(),

                        // Bottom seek slider
                        if (isInit)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                            child: Column(
                              children: [
                                SliderTheme(
                                  data: SliderThemeData(
                                    activeTrackColor: accent,
                                    inactiveTrackColor: Colors.white24,
                                    thumbColor: Colors.white,
                                    thumbShape: const RoundSliderThumbShape(
                                        enabledThumbRadius: 6),
                                    trackHeight: 3.5,
                                    overlayShape: SliderComponentShape.noOverlay,
                                  ),
                                  child: Slider(
                                    value: pos.inMilliseconds
                                        .clamp(0, dur.inMilliseconds.clamp(1, 36000000))
                                        .toDouble(),
                                    min: 0,
                                    max: dur.inMilliseconds
                                        .clamp(1, 36000000)
                                        .toDouble(),
                                    onChanged: (v) {
                                      c.seekTo(Duration(milliseconds: v.round()));
                                      _scheduleHideOverlay();
                                    },
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(_fmt(pos),
                                        style: const TextStyle(
                                            color: Colors.white70, fontSize: 12)),
                                    Text(_fmt(dur),
                                        style: const TextStyle(
                                            color: Colors.white70, fontSize: 12)),
                                  ],
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
