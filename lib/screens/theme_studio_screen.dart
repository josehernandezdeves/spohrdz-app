import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/app_updater.dart';
import '../player/audio_controller.dart';
import '../services/discord_rpc_service.dart';
import '../theme/theme_controller.dart';
import '../widgets/audio_fx_sheet.dart';
import '../widgets/glass_widgets.dart';
import '../widgets/sync_pairing_sheet.dart';

class ThemeStudioScreen extends StatelessWidget {
  final ThemeController theme;
  final PlayerController player;

  const ThemeStudioScreen({
    super.key,
    required this.theme,
    required this.player,
  });

  static const List<Color> _paletteSwatches = [
    Color(0xFF090C12),
    Color(0xFF07110C),
    Color(0xFF140912),
    Color(0xFF120D08),
    Color(0xFF0E1726),
    Color(0xFF161C28),
    Color(0xFF1E293B),
    Color(0xFF271425),
    Color(0xFF22D3EE),
    Color(0xFF1DB954),
    Color(0xFFF472B6),
    Color(0xFFF59E0B),
    Color(0xFFA78BFA),
    Color(0xFFFB7185),
    Color(0xFF38BDF8),
    Color(0xFFF8FAFC),
  ];

  Future<void> _pickBackgroundImage(BuildContext context) async {
    final picker = ImagePicker();
    final file = await picker.pickImage(source: ImageSource.gallery, imageQuality: 85);
    if (file != null) {
      await theme.update(theme.config.copyWith(backgroundImagePath: file.path));
    }
  }

  Future<void> _openExportImportDialog(BuildContext context) async {
    final ctrl = TextEditingController(text: theme.exportJson());
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: theme.effectiveSurface,
        title: Text('Compartir o importar tema', style: TextStyle(color: theme.effectiveText)),
        content: SizedBox(
          width: double.maxFinite,
          child: TextField(
            controller: ctrl,
            maxLines: 10,
            style: TextStyle(color: theme.effectiveText, fontSize: 11.5, fontFamily: 'monospace'),
            decoration: InputDecoration(
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
        ),
        actions: [
          TextButton.icon(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: ctrl.text));
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Tema copiado al portapapeles')),
              );
            },
            icon: Icon(LucideIcons.copy, size: 18),
            label: const Text('Copiar'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: theme.effectiveAccent,
              foregroundColor: Colors.black,
            ),
            onPressed: () async {
              final ok = await theme.importJson(ctrl.text);
              if (ctx.mounted) Navigator.pop(ctx);
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(ok ? 'Tema aplicado' : 'JSON inválido')),
                );
              }
            },
            child: const Text('Aplicar JSON'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cfg = theme.config;
    final text = theme.effectiveText;
    final sub = theme.secondaryText;
    final accent = theme.effectiveAccent;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 160),
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Estudio de Tema',
                    style: TextStyle(
                      color: text,
                      fontSize: 26,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.5,
                    ),
                  ),
                  Text(
                    'Personaliza colores, vidrio y transparencias en vivo',
                    style: TextStyle(color: sub, fontSize: 12.5),
                  ),
                ],
              ),
            ),
            GlassContainer(
              theme: theme,
              radiusOverride: 99,
              padding: EdgeInsets.zero,
              child: IconButton(
                onPressed: () => _openExportImportDialog(context),
                icon: Icon(LucideIcons.share2, color: accent),
                tooltip: 'Compartir / Importar tema',
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),

        // Presets
        Text('Presets rápidos', style: TextStyle(color: text, fontSize: 15, fontWeight: FontWeight.w600)),
        const SizedBox(height: 10),
        SizedBox(
          height: 82,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: SpohrdzThemeConfig.builtInPresets.length,
            separatorBuilder: (_, __) => const SizedBox(width: 10),
            itemBuilder: (_, i) {
              final p = SpohrdzThemeConfig.builtInPresets[i];
              final selected = cfg.name == p.name;
              return GestureDetector(
                onTap: () => theme.update(p),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  width: 136,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [p.backgroundColor, p.surfaceColor],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: selected ? p.accentColor : text.withValues(alpha: 0.14),
                      width: selected ? 2 : 1,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 14,
                            height: 14,
                            decoration: BoxDecoration(color: p.accentColor, shape: BoxShape.circle),
                          ),
                          const Spacer(),
                          if (selected)
                            Icon(LucideIcons.circleCheck,
                                color: p.accentColor, size: 16),
                        ],
                      ),
                      Text(
                        p.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: p.textColor,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 20),

        // Dynamic switches & custom background
        GlassContainer(
          theme: theme,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Column(
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                activeThumbColor: accent,
                title: Text('Modo Fluido (ahorro GPU)', style: TextStyle(color: text, fontSize: 14.5)),
                subtitle: Text('Recomendado para máxima fluidez en cualquier celular', style: TextStyle(color: sub, fontSize: 12)),
                value: cfg.performanceMode,
                onChanged: (v) => theme.update(cfg.copyWith(performanceMode: v, name: 'Personalizado')),
              ),
              Divider(color: text.withValues(alpha: 0.08), height: 1),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                activeThumbColor: accent,
                title: Text('Colores dinámicos del cover', style: TextStyle(color: text, fontSize: 14.5)),
                subtitle: Text('Rust extrae la paleta de la canción actual', style: TextStyle(color: sub, fontSize: 12)),
                value: cfg.adaptiveFromCover,
                onChanged: (v) => theme.update(cfg.copyWith(adaptiveFromCover: v, name: 'Personalizado')),
              ),
              Divider(color: text.withValues(alpha: 0.08), height: 1),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                activeThumbColor: accent,
                title: Text('Fondo difuminado del cover', style: TextStyle(color: text, fontSize: 14.5)),
                subtitle: Text('Ambiente translúcido según la carátula', style: TextStyle(color: sub, fontSize: 12)),
                value: cfg.coverBackdropEnabled,
                onChanged: (v) => theme.update(cfg.copyWith(coverBackdropEnabled: v, name: 'Personalizado')),
              ),
              Divider(color: text.withValues(alpha: 0.08), height: 1),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(LucideIcons.image, color: accent),
                title: Text('Imagen de fondo propia', style: TextStyle(color: text, fontSize: 14.5)),
                subtitle: Text(
                  cfg.backgroundImagePath != null ? 'Imagen personalizada activa' : 'Elegir desde tu galería',
                  style: TextStyle(color: sub, fontSize: 12),
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (cfg.backgroundImagePath != null)
                      IconButton(
                        onPressed: () => theme.update(cfg.copyWith(clearBackgroundImage: true)),
                        icon: Icon(LucideIcons.trash2, color: sub, size: 19),
                      ),
                    IconButton(
                      onPressed: () => _pickBackgroundImage(context),
                      icon: Icon(LucideIcons.folderOpen, color: accent, size: 20),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Transparency & Glassmorphism sliders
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
                  Text('Transparencias y Vidrio', style: TextStyle(color: text, fontWeight: FontWeight.w600, fontSize: 15)),
                ],
              ),
              const SizedBox(height: 12),
              _sliderRow(
                label: 'Opacidad de tarjetas y paneles',
                valueLabel: '${(cfg.panelOpacity * 100).round()}%',
                value: cfg.panelOpacity,
                min: 0.12,
                max: 0.95,
                accent: accent,
                text: text,
                sub: sub,
                onChanged: (v) => theme.update(cfg.copyWith(panelOpacity: v, name: 'Personalizado')),
              ),
              _sliderRow(
                label: 'Opacidad del Mini-Player y barra',
                valueLabel: '${(cfg.miniPlayerOpacity * 100).round()}%',
                value: cfg.miniPlayerOpacity,
                min: 0.20,
                max: 0.98,
                accent: accent,
                text: text,
                sub: sub,
                onChanged: (v) => theme.update(cfg.copyWith(miniPlayerOpacity: v, name: 'Personalizado')),
              ),
              _sliderRow(
                label: 'Intensidad de Blur (Glassmorphism)',
                valueLabel: cfg.blurSigma.toStringAsFixed(0),
                value: cfg.blurSigma,
                min: 0.0,
                max: 32.0,
                accent: accent,
                text: text,
                sub: sub,
                onChanged: (v) => theme.update(cfg.copyWith(blurSigma: v, name: 'Personalizado')),
              ),
              _sliderRow(
                label: 'Visibilidad del fondo / cover',
                valueLabel: '${(cfg.coverBackdropOpacity * 100).round()}%',
                value: cfg.coverBackdropOpacity,
                min: 0.05,
                max: 0.70,
                accent: accent,
                text: text,
                sub: sub,
                onChanged: (v) => theme.update(cfg.copyWith(coverBackdropOpacity: v, name: 'Personalizado')),
              ),
              _sliderRow(
                label: 'Redondeo de bordes',
                valueLabel: '${cfg.cornerRadius.round()} px',
                value: cfg.cornerRadius,
                min: 4.0,
                max: 28.0,
                accent: accent,
                text: text,
                sub: sub,
                onChanged: (v) => theme.update(cfg.copyWith(cornerRadius: v, name: 'Personalizado')),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Manual color pickers
        GlassContainer(
          theme: theme,
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(LucideIcons.paintbrush, color: accent, size: 18),
                  const SizedBox(width: 8),
                  Text('Colores base', style: TextStyle(color: text, fontWeight: FontWeight.w600, fontSize: 15)),
                ],
              ),
              const SizedBox(height: 12),
              _colorRow(
                label: 'Color de acento',
                current: cfg.accentColor,
                text: text,
                onSelect: (c) => theme.update(cfg.copyWith(accentColor: c, adaptiveFromCover: false, name: 'Personalizado')),
              ),
              const SizedBox(height: 12),
              _colorRow(
                label: 'Color de fondo',
                current: cfg.backgroundColor,
                text: text,
                onSelect: (c) => theme.update(cfg.copyWith(backgroundColor: c, adaptiveFromCover: false, name: 'Personalizado')),
              ),
              const SizedBox(height: 12),
              _colorRow(
                label: 'Color de superficies',
                current: cfg.surfaceColor,
                text: text,
                onSelect: (c) => theme.update(cfg.copyWith(surfaceColor: c, adaptiveFromCover: false, name: 'Personalizado')),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Audio Studio shortcut
        GlassContainer(
          theme: theme,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(LucideIcons.slidersVertical, color: accent),
            title: Text('Estudio de Audio', style: TextStyle(color: text, fontWeight: FontWeight.w600, fontSize: 14.5)),
            subtitle: Text(
              'Crossfade (${player.crossfadeSec}s), Ecualizador, Fade y Volumen',
              style: TextStyle(color: sub, fontSize: 12),
            ),
            trailing: Icon(LucideIcons.chevronRight, color: sub, size: 18),
            onTap: () => AudioFxSheet.show(context, theme, player),
          ),
        ),
        const SizedBox(height: 12),

        // P2P Wi-Fi Sync section
        GlassContainer(
          theme: theme,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(LucideIcons.wifi, color: accent),
            title: Text('Sincronización Wi-Fi (P2P)', style: TextStyle(color: text, fontWeight: FontWeight.w600, fontSize: 14.5)),
            subtitle: Text('Emparejar por PIN · Escuchar juntos o control remoto', style: TextStyle(color: sub, fontSize: 12)),
            trailing: Icon(LucideIcons.chevronRight, color: sub, size: 18),
            onTap: () => SyncPairingSheet.show(context, theme, player: player),
          ),
        ),
        const SizedBox(height: 12),

        // Discord Rich Presence (Desktop)
        GlassContainer(
          theme: theme,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(LucideIcons.gamepad2, color: accent),
            title: Text('Discord Rich Presence', style: TextStyle(color: text, fontWeight: FontWeight.w600, fontSize: 14.5)),
            subtitle: Text('Mostrar reproducción en Discord · Configurar App ID', style: TextStyle(color: sub, fontSize: 12)),
            trailing: Icon(LucideIcons.chevronRight, color: sub, size: 18),
            onTap: () => _showDiscordSettingsDialog(context),
          ),
        ),
        const SizedBox(height: 12),

        // Auto-Updater section
        GlassContainer(
          theme: theme,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(LucideIcons.circleArrowUp, color: accent),
            title: Text('Buscar actualizaciones', style: TextStyle(color: text, fontWeight: FontWeight.w600, fontSize: 14.5)),
            subtitle: Text('Versión actual: v$kAppVersion · GitHub Releases', style: TextStyle(color: sub, fontSize: 12)),
            trailing: Icon(LucideIcons.chevronRight, color: sub, size: 18),
            onTap: () async {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text('Comprobando actualizaciones en GitHub...', style: TextStyle(color: text)),
                  backgroundColor: theme.effectiveSurface.withValues(alpha: 0.95),
                  behavior: SnackBarBehavior.floating,
                  margin: const EdgeInsets.fromLTRB(16, 0, 16, 140),
                  duration: const Duration(seconds: 2),
                ),
              );
              final info = await AppUpdater.checkForUpdate();
              if (!context.mounted) return;
              if (info != null) {
                AppUpdater.showUpdateDialog(context, theme, info);
              } else {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('Ya tienes la última versión (v$kAppVersion)', style: TextStyle(color: text)),
                    backgroundColor: theme.effectiveSurface.withValues(alpha: 0.95),
                    behavior: SnackBarBehavior.floating,
                    margin: const EdgeInsets.fromLTRB(16, 0, 16, 140),
                  ),
                );
              }
            },
          ),
        ),
      ],
    );
  }

  Widget _sliderRow({
    required String label,
    required String valueLabel,
    required double value,
    required double min,
    required double max,
    required Color accent,
    required Color text,
    required Color sub,
    required ValueChanged<double> onChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: TextStyle(color: text, fontSize: 13)),
            Text(valueLabel, style: TextStyle(color: sub, fontSize: 12.5, fontWeight: FontWeight.w600)),
          ],
        ),
        SliderTheme(
          data: SliderThemeData(
            activeTrackColor: accent,
            inactiveTrackColor: text.withValues(alpha: 0.14),
            thumbColor: accent,
            overlayColor: accent.withValues(alpha: 0.18),
            trackHeight: 3,
          ),
          child: Slider(value: value.clamp(min, max), min: min, max: max, onChanged: onChanged),
        ),
      ],
    );
  }

  Widget _colorRow({
    required String label,
    required Color current,
    required Color text,
    required ValueChanged<Color> onSelect,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(color: text, fontSize: 13)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: _paletteSwatches.map((c) {
            final selected = c.toARGB32() == current.toARGB32();
            return GestureDetector(
              onTap: () => onSelect(c),
              child: Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: c,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: selected ? Colors.white : Colors.white.withValues(alpha: 0.22),
                    width: selected ? 2.5 : 1,
                  ),
                ),
              ),
            );
          }).toList(),
        ),
      ],
    );
  }

  Future<void> _showDiscordSettingsDialog(BuildContext context) async {
    final rpc = DiscordRpcService.instance;
    final ctrl = TextEditingController(text: rpc.appId);
    bool enabled = rpc.isEnabled;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          backgroundColor: theme.effectiveSurface,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Row(
            children: [
              Icon(LucideIcons.gamepad2, color: theme.effectiveAccent, size: 22),
              const SizedBox(width: 10),
              Text(
                'Discord Rich Presence',
                style: TextStyle(color: theme.effectiveText, fontSize: 17, fontWeight: FontWeight.w700),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                activeThumbColor: theme.effectiveAccent,
                title: Text('Habilitar presencia', style: TextStyle(color: theme.effectiveText, fontSize: 14)),
                value: enabled,
                onChanged: (val) {
                  setDlgState(() => enabled = val);
                  rpc.setEnabled(val);
                },
              ),
              const SizedBox(height: 12),
              Text(
                'Discord Application ID (Client ID):',
                style: TextStyle(color: theme.secondaryText, fontSize: 12.5),
              ),
              const SizedBox(height: 6),
              TextField(
                controller: ctrl,
                style: TextStyle(color: theme.effectiveText, fontSize: 13),
                decoration: InputDecoration(
                  hintText: DiscordRpcService.defaultAppId,
                  hintStyle: TextStyle(color: theme.secondaryText.withValues(alpha: 0.4)),
                  filled: true,
                  fillColor: theme.effectiveText.withValues(alpha: 0.06),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: rpc.isConnected ? const Color(0xFF10B981) : Colors.grey,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    rpc.isConnected
                        ? 'Conectado a Discord'
                        : (Platform.isWindows ? 'Discord no detectado' : 'Disponible en Windows'),
                    style: TextStyle(
                      color: rpc.isConnected ? const Color(0xFF10B981) : theme.secondaryText,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () {
                rpc.setAppId(ctrl.text.trim());
                Navigator.pop(ctx);
              },
              child: Text('Guardar', style: TextStyle(color: theme.effectiveAccent)),
            ),
          ],
        ),
      ),
    );
  }
}
