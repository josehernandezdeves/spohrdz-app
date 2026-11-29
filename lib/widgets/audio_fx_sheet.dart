import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../player/audio_controller.dart';
import '../theme/theme_controller.dart';
import 'glass_widgets.dart';

class AudioFxSheet extends StatelessWidget {
  final ThemeController theme;
  final PlayerController player;

  const AudioFxSheet({
    super.key,
    required this.theme,
    required this.player,
  });

  static void show(BuildContext context, ThemeController theme, PlayerController player) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: theme.effectiveSurface.withValues(alpha: 0.96),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(theme.config.cornerRadius + 4)),
      ),
      builder: (_) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.78,
        minChildSize: 0.5,
        maxChildSize: 0.92,
        builder: (_, scrollCtrl) => SingleChildScrollView(
          controller: scrollCtrl,
          child: AudioFxSheet(theme: theme, player: player),
        ),
      ),
    );
  }

  String _formatHz(double hz) {
    if (hz >= 1000) {
      return '${(hz / 1000).toStringAsFixed(hz % 1000 == 0 ? 0 : 1)}k';
    }
    return '${hz.round()}Hz';
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([theme, player]),
      builder: (context, _) {
        final text = theme.effectiveText;
        final sub = theme.secondaryText;
        final accent = theme.effectiveAccent;

        return Padding(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: text.withValues(alpha: 0.25),
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Icon(LucideIcons.slidersVertical, color: accent, size: 22),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Estudio de Audio',
                      style: TextStyle(
                        color: text,
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // Fade + Loudness + Speed
              GlassContainer(
                theme: theme,
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          children: [
                            Icon(LucideIcons.gitCompareArrows, color: accent, size: 17),
                            const SizedBox(width: 8),
                            Text('Crossfade entre canciones', style: TextStyle(color: text, fontWeight: FontWeight.w600)),
                          ],
                        ),
                        Text(
                          player.crossfadeSec == 0
                              ? 'Desactivado'
                              : '${player.crossfadeSec} s',
                          style: TextStyle(color: accent, fontSize: 12.5, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                    SliderTheme(
                      data: SliderThemeData(
                        activeTrackColor: accent,
                        inactiveTrackColor: text.withValues(alpha: 0.14),
                        thumbColor: accent,
                        trackHeight: 3,
                      ),
                      child: Slider(
                        value: player.crossfadeSec.toDouble(),
                        min: 0,
                        max: 12,
                        divisions: 12,
                        onChanged: (v) => player.setCrossfadeSec(v.round()),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          children: [
                            Icon(LucideIcons.audioWaveform, color: accent, size: 17),
                            const SizedBox(width: 8),
                            Text('Efecto Fade suave', style: TextStyle(color: text, fontWeight: FontWeight.w600)),
                          ],
                        ),
                        Text(
                          player.fadeDurationMs == 0
                              ? 'Desactivado'
                              : '${(player.fadeDurationMs / 1000).toStringAsFixed(1)} s',
                          style: TextStyle(color: accent, fontSize: 12.5, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                    SliderTheme(
                      data: SliderThemeData(
                        activeTrackColor: accent,
                        inactiveTrackColor: text.withValues(alpha: 0.14),
                        thumbColor: accent,
                        trackHeight: 3,
                      ),
                      child: Slider(
                        value: player.fadeDurationMs.toDouble(),
                        min: 0,
                        max: 4000,
                        divisions: 16,
                        onChanged: (v) => player.setFadeDurationMs(v.round()),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          children: [
                            Icon(LucideIcons.volume2, color: accent, size: 17),
                            const SizedBox(width: 8),
                            Text('Potenciador de volumen', style: TextStyle(color: text, fontWeight: FontWeight.w600)),
                          ],
                        ),
                        Text(
                          '+${(player.loudnessGain * 10).toStringAsFixed(1)} dB',
                          style: TextStyle(color: accent, fontSize: 12.5, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                    SliderTheme(
                      data: SliderThemeData(
                        activeTrackColor: accent,
                        inactiveTrackColor: text.withValues(alpha: 0.14),
                        thumbColor: accent,
                        trackHeight: 3,
                      ),
                      child: Slider(
                        value: player.loudnessGain,
                        min: 0.0,
                        max: 1.0,
                        onChanged: player.setLoudnessGain,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          children: [
                            Icon(LucideIcons.gauge, color: accent, size: 17),
                            const SizedBox(width: 8),
                            Text('Velocidad', style: TextStyle(color: text, fontWeight: FontWeight.w600)),
                          ],
                        ),
                        Text(
                          '${player.playbackSpeed.toStringAsFixed(2)}x',
                          style: TextStyle(color: accent, fontSize: 12.5, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                    SliderTheme(
                      data: SliderThemeData(
                        activeTrackColor: accent,
                        inactiveTrackColor: text.withValues(alpha: 0.14),
                        thumbColor: accent,
                        trackHeight: 3,
                      ),
                      child: Slider(
                        value: player.playbackSpeed,
                        min: 0.75,
                        max: 1.5,
                        divisions: 15,
                        onChanged: player.setPlaybackSpeed,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),

              // Equalizer section
              GlassContainer(
                theme: theme,
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(LucideIcons.slidersHorizontal, color: accent, size: 18),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Ecualizador DSP',
                            style: TextStyle(color: text, fontWeight: FontWeight.w700, fontSize: 15),
                          ),
                        ),
                        Switch(
                          activeThumbColor: accent,
                          value: player.eqEnabled,
                          onChanged: player.setEqEnabled,
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: PlayerController.eqPresetsNormalized.keys.map((name) {
                        final active = player.eqEnabled && player.eqPreset == name;
                        return GestureDetector(
                          onTap: () => player.applyEqPreset(name),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                            decoration: BoxDecoration(
                              color: active ? accent : theme.effectiveBackground.withValues(alpha: 0.5),
                              borderRadius: BorderRadius.circular(99),
                              border: Border.all(
                                color: active ? accent : text.withValues(alpha: 0.14),
                              ),
                            ),
                            child: Text(
                              name,
                              style: TextStyle(
                                color: active ? Colors.black : text,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 14),
                    FutureBuilder<AndroidEqualizerParameters>(
                      future: player.equalizer.parameters,
                      builder: (context, snap) {
                        if (!snap.hasData) {
                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: Text(
                              'Reproduce una canción para ajustar las bandas del ecualizador.',
                              style: TextStyle(color: sub, fontSize: 12.5),
                            ),
                          );
                        }
                        final params = snap.data!;
                        return SizedBox(
                          height: 168,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                            children: params.bands.map((band) {
                              return Expanded(
                                child: StreamBuilder<double>(
                                  stream: band.gainStream,
                                  builder: (_, gainSnap) {
                                    final gain = (gainSnap.data ?? band.gain)
                                        .clamp(params.minDecibels, params.maxDecibels);
                                    return Column(
                                      children: [
                                        Text(
                                          '${gain >= 0 ? '+' : ''}${gain.toStringAsFixed(0)}',
                                          style: TextStyle(color: sub, fontSize: 10.5),
                                        ),
                                        Expanded(
                                          child: RotatedBox(
                                            quarterTurns: 3,
                                            child: SliderTheme(
                                              data: SliderThemeData(
                                                activeTrackColor: player.eqEnabled ? accent : sub,
                                                inactiveTrackColor: text.withValues(alpha: 0.14),
                                                thumbColor: player.eqEnabled ? accent : sub,
                                                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                                                trackHeight: 3,
                                              ),
                                              child: Slider(
                                                value: gain,
                                                min: params.minDecibels,
                                                max: params.maxDecibels,
                                                onChanged: player.eqEnabled
                                                    ? (v) => band.setGain(v)
                                                    : null,
                                              ),
                                            ),
                                          ),
                                        ),
                                        Text(
                                          _formatHz(band.centerFrequency),
                                          style: TextStyle(
                                            color: text,
                                            fontSize: 11,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ],
                                    );
                                  },
                                ),
                              );
                            }).toList(),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),

              // Sleep Timer
              GlassContainer(
                theme: theme,
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(LucideIcons.moon, color: accent, size: 18),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Temporizador de sueño',
                            style: TextStyle(color: text, fontWeight: FontWeight.w700, fontSize: 14.5),
                          ),
                        ),
                        if (player.sleepEndTime != null)
                          TextButton(
                            onPressed: () => player.setSleepTimer(null),
                            child: Text('Cancelar', style: TextStyle(color: accent, fontSize: 12)),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: [15, 30, 45, 60].map((mins) {
                        return ActionChip(
                          backgroundColor: theme.effectiveBackground.withValues(alpha: 0.55),
                          side: BorderSide(color: text.withValues(alpha: 0.14)),
                          label: Text('$mins min', style: TextStyle(color: text, fontSize: 12)),
                          onPressed: () {
                            player.setSleepTimer(mins);
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('La música se pausará suavemente en $mins min'),
                                behavior: SnackBarBehavior.floating,
                              ),
                            );
                          },
                        );
                      }).toList(),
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
