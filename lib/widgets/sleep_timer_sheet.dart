import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../player/audio_controller.dart';
import '../theme/theme_controller.dart';

class SleepTimerSheet extends StatelessWidget {
  final ThemeController theme;
  final PlayerController player;

  const SleepTimerSheet({super.key, required this.theme, required this.player});

  static Future<void> show(
    BuildContext context,
    ThemeController theme,
    PlayerController player,
  ) {
    return showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => SleepTimerSheet(theme: theme, player: player),
    );
  }

  @override
  Widget build(BuildContext context) {
    final accent = theme.effectiveAccent;
    final text = theme.effectiveText;
    final sub = theme.secondaryText;

    return AnimatedBuilder(
      animation: player,
      builder: (context, _) {
        final remaining = player.sleepTimerRemaining;
        final stopAfterCurrent = player.stopAfterCurrentTrack;

        final options = <(String, Duration?)>[
          ('10 minutos', const Duration(minutes: 10)),
          ('15 minutos', const Duration(minutes: 15)),
          ('30 minutos', const Duration(minutes: 30)),
          ('45 minutos', const Duration(minutes: 45)),
          ('60 minutos', const Duration(minutes: 60)),
        ];

        return Container(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
          decoration: BoxDecoration(
            color: theme.effectiveSurface.withValues(alpha: 0.97),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 44,
                  height: 4,
                  decoration: BoxDecoration(
                    color: text.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Icon(LucideIcons.moon, color: accent, size: 20),
                  const SizedBox(width: 10),
                  Text(
                    'Temporizador de apagado',
                    style: TextStyle(color: text, fontSize: 17, fontWeight: FontWeight.w700),
                  ),
                ],
              ),
              if (remaining != null) ...[
                const SizedBox(height: 8),
                Text(
                  'Se detendrá en ${remaining.inMinutes}:${(remaining.inSeconds % 60).toString().padLeft(2, '0')} con bajada suave de volumen.',
                  style: TextStyle(color: accent, fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ] else if (stopAfterCurrent) ...[
                const SizedBox(height: 8),
                Text(
                  'Se detendrá al terminar la canción actual.',
                  style: TextStyle(color: accent, fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ],
              const SizedBox(height: 12),
              ...options.map((opt) => ListTile(
                    dense: true,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    leading: Icon(LucideIcons.clock, color: sub, size: 18),
                    title: Text(opt.$1, style: TextStyle(color: text, fontSize: 14.5)),
                    onTap: () {
                      player.setSleepTimer(opt.$2!.inMinutes);
                      Navigator.pop(context);
                    },
                  )),
              ListTile(
                dense: true,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                leading: Icon(LucideIcons.disc3, color: sub, size: 18),
                title: Text('Al terminar esta canción', style: TextStyle(color: text, fontSize: 14.5)),
                onTap: () {
                  player.setStopAfterCurrentTrack(true);
                  Navigator.pop(context);
                },
              ),
              if (remaining != null || stopAfterCurrent) ...[
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: () {
                      player.cancelSleepTimer();
                      Navigator.pop(context);
                    },
                    icon: const Icon(LucideIcons.x, size: 16),
                    label: const Text('Desactivar temporizador'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFFEF4444),
                      side: const BorderSide(color: Color(0xFFEF4444)),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}
