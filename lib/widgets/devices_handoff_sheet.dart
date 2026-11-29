import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../player/audio_controller.dart';
import '../services/supabase_service.dart';
import '../theme/theme_controller.dart';
import 'glass_widgets.dart';
import 'sync_pairing_sheet.dart';

class DevicesHandoffSheet extends StatefulWidget {
  final ThemeController theme;
  final PlayerController player;

  const DevicesHandoffSheet({
    super.key,
    required this.theme,
    required this.player,
  });

  static Future<void> show(
    BuildContext context,
    ThemeController theme,
    PlayerController player,
  ) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => DevicesHandoffSheet(theme: theme, player: player),
    );
  }

  @override
  State<DevicesHandoffSheet> createState() => _DevicesHandoffSheetState();
}

class _DevicesHandoffSheetState extends State<DevicesHandoffSheet> {
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    SupabaseService.instance.refreshDevices();
  }

  IconData _deviceIcon(String platform) {
    final p = platform.toLowerCase();
    if (p.contains('win') || p.contains('mac') || p.contains('linux')) {
      return LucideIcons.monitor;
    }
    return LucideIcons.smartphone;
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final accent = theme.effectiveAccent;
    final text = theme.effectiveText;
    final sub = theme.secondaryText;

    return AnimatedBuilder(
      animation: Listenable.merge([SupabaseService.instance, widget.player]),
      builder: (context, _) {
        final sb = SupabaseService.instance;
        final others = sb.otherDevices;
        final myTrack = widget.player.currentTrack;

        return Container(
          height: MediaQuery.of(context).size.height * 0.72,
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
                    Icon(LucideIcons.monitorSmartphone, color: accent, size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Dispositivos y Handoff',
                            style: TextStyle(color: text, fontWeight: FontWeight.w700, fontSize: 16.5),
                          ),
                          Text(
                            'Pasa la música o controla tus otros equipos en 1 toque',
                            style: TextStyle(color: sub, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Actualizar',
                      icon: Icon(LucideIcons.refreshCw, color: sub, size: 18),
                      onPressed: () => sb.refreshDevices(),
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
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
                  children: [
                    // Current device card
                    GlassContainer(
                      theme: theme,
                      padding: const EdgeInsets.all(14),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: accent.withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Icon(
                              _deviceIcon(sb.localDeviceName.contains('PC') ? 'windows' : 'android'),
                              color: accent,
                              size: 20,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Text(
                                      'Este dispositivo',
                                      style: TextStyle(color: accent, fontWeight: FontWeight.w700, fontSize: 12),
                                    ),
                                    const SizedBox(width: 6),
                                    Container(
                                      width: 7,
                                      height: 7,
                                      decoration: const BoxDecoration(
                                        color: Color(0xFF10B981),
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                  ],
                                ),
                                Text(
                                  sb.localDeviceName,
                                  style: TextStyle(color: text, fontWeight: FontWeight.w600, fontSize: 14.5),
                                ),
                                if (myTrack != null)
                                  Text(
                                    '${widget.player.isPlaying ? "Sonando" : "En pausa"}: ${myTrack.title}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(color: sub, fontSize: 12),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),

                    Text(
                      'Otros dispositivos en tu cuenta',
                      style: TextStyle(color: text, fontWeight: FontWeight.w700, fontSize: 14),
                    ),
                    const SizedBox(height: 8),

                    if (!sb.isLoggedIn)
                      GlassContainer(
                        theme: theme,
                        padding: const EdgeInsets.all(16),
                        child: Text(
                          'Inicia sesión en tu cuenta para ver y controlar tus otros dispositivos desde cualquier red.',
                          style: TextStyle(color: sub, fontSize: 13),
                        ),
                      )
                    else if (others.isEmpty)
                      GlassContainer(
                        theme: theme,
                        padding: const EdgeInsets.all(16),
                        child: Text(
                          'Abre Spohrdz con la misma cuenta en tu PC o teléfono para pasar la reproducción entre ambos.',
                          style: TextStyle(color: sub, fontSize: 13),
                        ),
                      )
                    else
                      ...others.map((dev) {
                        final track = dev.currentTrack;
                        final online = dev.isOnline;
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: GlassContainer(
                            theme: theme,
                            padding: const EdgeInsets.all(14),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Icon(
                                      _deviceIcon(dev.platform),
                                      color: online ? accent : sub,
                                      size: 20,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Flexible(
                                                child: Text(
                                                  dev.deviceName,
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    color: text,
                                                    fontWeight: FontWeight.w700,
                                                    fontSize: 14.5,
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(width: 8),
                                              Container(
                                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                                decoration: BoxDecoration(
                                                  color: (online ? const Color(0xFF10B981) : sub)
                                                      .withValues(alpha: 0.16),
                                                  borderRadius: BorderRadius.circular(8),
                                                ),
                                                child: Text(
                                                  online ? 'En línea' : 'Inactivo',
                                                  style: TextStyle(
                                                    color: online ? const Color(0xFF10B981) : sub,
                                                    fontSize: 10.5,
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                          if (track != null)
                                            Text(
                                              '${dev.isPlaying ? "Reproduciendo" : "En pausa"}: ${track.title} · ${track.artist}',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(color: sub, fontSize: 12),
                                            )
                                          else
                                            Text(
                                              'Sin reproducción activa',
                                              style: TextStyle(color: sub.withValues(alpha: 0.7), fontSize: 12),
                                            ),
                                        ],
                                      ),
                                    ),
                                    if (track != null && track.coverUrl.isNotEmpty)
                                      ClipRRect(
                                        borderRadius: BorderRadius.circular(8),
                                        child: CachedNetworkImage(
                                          imageUrl: track.coverUrl,
                                          width: 40,
                                          height: 40,
                                          fit: BoxFit.cover,
                                        ),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                // Handoff actions
                                Row(
                                  children: [
                                    if (myTrack != null)
                                      Expanded(
                                        child: ElevatedButton.icon(
                                          onPressed: _busy
                                              ? null
                                              : () async {
                                                  setState(() => _busy = true);
                                                  try {
                                                    await widget.player.transferPlaybackToDevice(dev);
                                                    if (context.mounted) Navigator.pop(context);
                                                  } finally {
                                                    if (mounted) setState(() => _busy = false);
                                                  }
                                                },
                                          icon: const Icon(LucideIcons.send, size: 14),
                                          label: const Text(
                                            'Enviar allá',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                                          ),
                                          style: ElevatedButton.styleFrom(
                                            backgroundColor: accent,
                                            foregroundColor: Colors.black,
                                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                          ),
                                        ),
                                      ),
                                    if (myTrack != null && track != null) const SizedBox(width: 8),
                                    if (track != null)
                                      Expanded(
                                        child: OutlinedButton.icon(
                                          onPressed: _busy
                                              ? null
                                              : () async {
                                                  setState(() => _busy = true);
                                                  try {
                                                    await widget.player.pullPlaybackFromDevice(dev);
                                                    if (context.mounted) Navigator.pop(context);
                                                  } finally {
                                                    if (mounted) setState(() => _busy = false);
                                                  }
                                                },
                                          icon: Icon(LucideIcons.arrowDownLeft, size: 14, color: accent),
                                          label: Text(
                                            'Traer aquí',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(color: text, fontSize: 12.5, fontWeight: FontWeight.w600),
                                          ),
                                          style: OutlinedButton.styleFrom(
                                            side: BorderSide(color: accent.withValues(alpha: 0.45)),
                                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),

                                // Cloud Remote Control bar (Spotify Connect style, no PIN!)
                                if (online) ...[
                                  const SizedBox(height: 10),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                    decoration: BoxDecoration(
                                      color: text.withValues(alpha: 0.05),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                                      children: [
                                        Text('Control remoto:', style: TextStyle(color: sub, fontSize: 11.5)),
                                        IconButton(
                                          tooltip: 'Anterior',
                                          visualDensity: VisualDensity.compact,
                                          icon: Icon(LucideIcons.skipBack, size: 17, color: text),
                                          onPressed: () => sb.sendDeviceCommand(dev.id, {'type': 'prev'}),
                                        ),
                                        IconButton(
                                          tooltip: dev.isPlaying ? 'Pausar' : 'Reproducir',
                                          visualDensity: VisualDensity.compact,
                                          icon: Icon(
                                            dev.isPlaying ? LucideIcons.pause : LucideIcons.play,
                                            size: 18,
                                            color: accent,
                                          ),
                                          onPressed: () => sb.sendDeviceCommand(
                                            dev.id,
                                            {'type': dev.isPlaying ? 'pause' : 'play'},
                                          ),
                                        ),
                                        IconButton(
                                          tooltip: 'Siguiente',
                                          visualDensity: VisualDensity.compact,
                                          icon: Icon(LucideIcons.skipForward, size: 17, color: text),
                                          onPressed: () => sb.sendDeviceCommand(dev.id, {'type': 'next'}),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        );
                      }),

                    const SizedBox(height: 8),
                    TextButton.icon(
                      onPressed: () {
                        Navigator.pop(context);
                        SyncPairingSheet.show(context, theme, player: widget.player);
                      },
                      icon: Icon(LucideIcons.wifi, size: 15, color: sub),
                      label: Text(
                        '¿Sin internet? Abrir Wi-Fi P2P Local (PIN)',
                        style: TextStyle(color: sub, fontSize: 12.5),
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
