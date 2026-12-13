import 'dart:async';
import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:record/record.dart';

import '../core/rust_bridge.dart';
import '../models/models.dart';
import '../player/audio_controller.dart';
import '../theme/theme_controller.dart';
import 'glass_widgets.dart';

enum _ShazamPhase {
  listening,
  analyzing,
  found,
  notFound,
  error,
}

class ShazamSheet extends StatefulWidget {
  final ThemeController theme;
  final PlayerController player;
  final void Function(String query)? onSearchQuery;

  const ShazamSheet({
    super.key,
    required this.theme,
    required this.player,
    this.onSearchQuery,
  });

  @override
  State<ShazamSheet> createState() => _ShazamSheetState();
}

class _ShazamSheetState extends State<ShazamSheet>
    with SingleTickerProviderStateMixin {
  final AudioRecorder _recorder = AudioRecorder();
  late final AnimationController _pulseController;

  StreamSubscription<Uint8List>? _audioSub;
  Timer? _firstProbeTimer;
  Timer? _finalProbeTimer;
  final BytesBuilder _pcmBuffer = BytesBuilder(copy: false);

  _ShazamPhase _phase = _ShazamPhase.listening;
  String _statusText = 'Escuchando música cercana...';
  String? _errorText;
  ShazamMatch? _match;
  bool _probing = false;
  bool _downloading = false;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat();
    _startListening();
  }

  @override
  void dispose() {
    _disposed = true;
    _firstProbeTimer?.cancel();
    _finalProbeTimer?.cancel();
    _audioSub?.cancel();
    _recorder.stop().catchError((_) => null);
    _recorder.dispose();
    _pulseController.dispose();
    super.dispose();
  }

  Future<void> _stopRecording() async {
    _firstProbeTimer?.cancel();
    _finalProbeTimer?.cancel();
    await _audioSub?.cancel();
    _audioSub = null;
    try {
      if (await _recorder.isRecording()) {
        await _recorder.stop();
      }
    } catch (_) {}
  }

  Future<void> _startListening() async {
    await _stopRecording();
    _pcmBuffer.clear();
    _probing = false;

    if (!mounted || _disposed) return;
    setState(() {
      _phase = _ShazamPhase.listening;
      _statusText = 'Escuchando música cercana...';
      _errorText = null;
      _match = null;
    });

    try {
      final hasPerm = await _recorder.hasPermission();
      if (!hasPerm) {
        if (mounted) {
          setState(() {
            _phase = _ShazamPhase.error;
            _errorText = 'Necesitas conceder permiso de micrófono para identificar canciones.';
          });
        }
        return;
      }

      final stream = await _recorder.startStream(
        const RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          sampleRate: 16000,
          numChannels: 1,
          bitRate: 256000,
        ),
      );

      _audioSub = stream.listen(
        (chunk) {
          if (_disposed || _phase != _ShazamPhase.listening) return;
          _pcmBuffer.add(chunk);
        },
        onError: (Object e) {
          if (mounted && !_disposed) {
            setState(() {
              _phase = _ShazamPhase.error;
              _errorText = 'Error al capturar audio: $e';
            });
          }
        },
      );

      // Early probe at 4.5s while still recording
      _firstProbeTimer = Timer(const Duration(milliseconds: 4500), () {
        _runProbe(isFinal: false);
      });

      // Final probe at 9.0s
      _finalProbeTimer = Timer(const Duration(milliseconds: 9000), () {
        _runProbe(isFinal: true);
      });
    } catch (e) {
      if (mounted && !_disposed) {
        setState(() {
          _phase = _ShazamPhase.error;
          _errorText = 'No se pudo iniciar el micrófono: $e';
        });
      }
    }
  }

  Future<void> _runProbe({required bool isFinal}) async {
    if (_disposed || _probing || _phase == _ShazamPhase.found) return;

    final bytes = Uint8List.fromList(_pcmBuffer.toBytes());
    if (bytes.length < 32000) {
      if (isFinal) {
        await _stopRecording();
        if (mounted && !_disposed) {
          setState(() {
            _phase = _ShazamPhase.error;
            _errorText = 'No se capturó suficiente audio del micrófono.';
          });
        }
      }
      return;
    }

    _probing = true;
    if (isFinal) {
      await _stopRecording();
      if (mounted && !_disposed) {
        setState(() {
          _phase = _ShazamPhase.analyzing;
          _statusText = 'Analizando huella acústica...';
        });
      }
    } else if (mounted && !_disposed) {
      setState(() {
        _statusText = 'Buscando coincidencia...';
      });
    }

    try {
      final result = await RustEngine.instance.recognizePcm(bytes);
      if (_disposed || !mounted) return;

      if (result.found) {
        await _stopRecording();
        if (!mounted || _disposed) return;
        setState(() {
          _match = result;
          _phase = _ShazamPhase.found;
        });
      } else if (isFinal) {
        setState(() {
          _phase = _ShazamPhase.notFound;
        });
      } else {
        if (mounted && !_disposed && _phase == _ShazamPhase.listening) {
          setState(() {
            _statusText = 'Escuchando un poco más...';
          });
        }
      }
    } catch (e) {
      if (isFinal && mounted && !_disposed) {
        setState(() {
          _phase = _ShazamPhase.error;
          _errorText = e.toString().replaceFirst('Exception: ', '');
        });
      }
    } finally {
      _probing = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final text = theme.effectiveText;
    final sub = theme.secondaryText;
    final accent = theme.effectiveAccent;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 42,
              height: 4,
              decoration: BoxDecoration(
                color: sub.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(99),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Icon(LucideIcons.audioLines, color: accent, size: 20),
                const SizedBox(width: 8),
                Text(
                  'Identificar canción',
                  style: TextStyle(
                    color: text,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Spacer(),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: Icon(LucideIcons.x, color: sub, size: 20),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (_phase == _ShazamPhase.listening || _phase == _ShazamPhase.analyzing)
              _buildListeningView(text, sub, accent)
            else if (_phase == _ShazamPhase.found && _match != null)
              _buildFoundView(_match!, text, sub, accent)
            else if (_phase == _ShazamPhase.notFound)
              _buildRetryView(
                icon: LucideIcons.searchX,
                title: 'No se encontró coincidencia',
                subtitle: 'Acerca el micrófono a la fuente de sonido e inténtalo de nuevo.',
                text: text,
                sub: sub,
                accent: accent,
              )
            else
              _buildRetryView(
                icon: LucideIcons.circleAlert,
                title: 'No se pudo identificar',
                subtitle: _errorText ?? 'Ocurrió un problema con el micrófono o la red.',
                text: text,
                sub: sub,
                accent: accent,
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildListeningView(Color text, Color sub, Color accent) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 18),
      child: Column(
        children: [
          SizedBox(
            width: 150,
            height: 150,
            child: AnimatedBuilder(
              animation: _pulseController,
              builder: (_, __) {
                final v = _pulseController.value;
                return Stack(
                  alignment: Alignment.center,
                  children: [
                    Container(
                      width: 90 + (60 * v),
                      height: 90 + (60 * v),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: accent.withValues(alpha: (1 - v) * 0.25),
                      ),
                    ),
                    Container(
                      width: 84 + (38 * ((v + 0.5) % 1.0)),
                      height: 84 + (38 * ((v + 0.5) % 1.0)),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: accent.withValues(alpha: (1 - ((v + 0.5) % 1.0)) * 0.22),
                      ),
                    ),
                    Container(
                      width: 82,
                      height: 82,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: accent,
                        boxShadow: [
                          BoxShadow(
                            color: accent.withValues(alpha: 0.45),
                            blurRadius: 24,
                            spreadRadius: 2,
                          ),
                        ],
                      ),
                      child: Icon(
                        _phase == _ShazamPhase.analyzing
                            ? LucideIcons.sparkles
                            : LucideIcons.mic,
                        color: Colors.black,
                        size: 34,
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
          const SizedBox(height: 18),
          Text(
            _statusText,
            style: TextStyle(
              color: text,
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Motor acústico SongRec (100% local + gratis)',
            style: TextStyle(color: sub, fontSize: 12.5),
          ),
          const SizedBox(height: 18),
          if (_phase == _ShazamPhase.listening)
            TextButton.icon(
              onPressed: () => _runProbe(isFinal: true),
              icon: Icon(LucideIcons.zap, size: 16, color: accent),
              label: Text('Analizar ahora', style: TextStyle(color: accent)),
            ),
        ],
      ),
    );
  }

  Widget _buildFoundView(ShazamMatch m, Color text, Color sub, Color accent) {
    final track = m.track;
    final cover = m.coverUrl.isNotEmpty ? m.coverUrl : (track?.coverUrl ?? '');

    return GlassContainer(
      theme: widget.theme,
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: cover.isNotEmpty
                    ? CachedNetworkImage(
                        imageUrl: cover,
                        width: 78,
                        height: 78,
                        fit: BoxFit.cover,
                      )
                    : Container(
                        width: 78,
                        height: 78,
                        color: widget.theme.effectiveSurface,
                        child: Icon(LucideIcons.disc3, color: accent, size: 32),
                      ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      m.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: text,
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      m.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: sub, fontSize: 14),
                    ),
                    if (m.album.isNotEmpty || m.genres.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        [
                          if (m.album.isNotEmpty) m.album,
                          if (m.genres.isNotEmpty) m.genres.first,
                        ].join(' • '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: accent, fontSize: 12),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              if (track != null)
                Expanded(
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: accent,
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    onPressed: () {
                      widget.player.startRadio(track);
                      Navigator.pop(context);
                    },
                    icon: const Icon(LucideIcons.play, size: 18),
                    label: const Text(
                      'Reproducir',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                )
              else
                Expanded(
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: accent,
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    onPressed: () {
                      Navigator.pop(context);
                      widget.onSearchQuery?.call('${m.title} ${m.artist}'.trim());
                    },
                    icon: const Icon(LucideIcons.search, size: 18),
                    label: const Text(
                      'Buscar en Spohrdz',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              if (track != null) ...[
                const SizedBox(width: 10),
                IconButton.filledTonal(
                  tooltip: 'Descargar offline',
                  onPressed: _downloading
                      ? null
                      : () async {
                          setState(() => _downloading = true);
                          await widget.player.downloadOffline(track);
                          if (mounted) setState(() => _downloading = false);
                        },
                  icon: _downloading
                      ? SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: accent,
                          ),
                        )
                      : Icon(
                          track.isDownloaded
                              ? LucideIcons.circleCheck
                              : LucideIcons.download,
                          color: accent,
                        ),
                ),
              ],
              const SizedBox(width: 6),
              IconButton.filledTonal(
                tooltip: 'Identificar otra',
                onPressed: _startListening,
                icon: Icon(LucideIcons.rotateCcw, color: text),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildRetryView({
    required IconData icon,
    required String title,
    required String subtitle,
    required Color text,
    required Color sub,
    required Color accent,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Column(
        children: [
          Icon(icon, color: sub, size: 42),
          const SizedBox(height: 12),
          Text(
            title,
            style: TextStyle(color: text, fontSize: 16, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: TextStyle(color: sub, fontSize: 13),
          ),
          const SizedBox(height: 18),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: accent,
              foregroundColor: Colors.black,
            ),
            onPressed: _startListening,
            icon: const Icon(LucideIcons.mic, size: 18),
            label: const Text(
              'Intentar de nuevo',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}
