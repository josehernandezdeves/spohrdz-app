import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';

Color hexToColor(String hex, {Color fallback = const Color(0xFF1DB954)}) {
  final clean = hex.replaceAll('#', '').trim();
  if (clean.length == 6) {
    final val = int.tryParse('FF$clean', radix: 16);
    if (val != null) return Color(val);
  } else if (clean.length == 8) {
    final val = int.tryParse(clean, radix: 16);
    if (val != null) return Color(val);
  }
  return fallback;
}

String colorToHex(Color c) {
  final r = (c.r * 255).round().toRadixString(16).padLeft(2, '0');
  final g = (c.g * 255).round().toRadixString(16).padLeft(2, '0');
  final b = (c.b * 255).round().toRadixString(16).padLeft(2, '0');
  return '#${r.toUpperCase()}${g.toUpperCase()}${b.toUpperCase()}';
}

class SpohrdzThemeConfig {
  final String name;
  final Color backgroundColor;
  final Color surfaceColor;
  final Color accentColor;
  final Color textColor;
  final double panelOpacity;
  final double miniPlayerOpacity;
  final double blurSigma;
  final double cornerRadius;
  final bool adaptiveFromCover;
  final bool coverBackdropEnabled;
  final double coverBackdropOpacity;
  final String? backgroundImagePath;
  final bool performanceMode;

  const SpohrdzThemeConfig({
    this.name = 'Obsidian Glass',
    this.backgroundColor = const Color(0xFF090C12),
    this.surfaceColor = const Color(0xFF161C28),
    this.accentColor = const Color(0xFF22D3EE),
    this.textColor = const Color(0xFFF4F6FA),
    this.panelOpacity = 0.62,
    this.miniPlayerOpacity = 0.84,
    this.blurSigma = 8.0,
    this.cornerRadius = 18.0,
    this.adaptiveFromCover = true,
    this.coverBackdropEnabled = true,
    this.coverBackdropOpacity = 0.28,
    this.backgroundImagePath,
    this.performanceMode = true,
  });

  SpohrdzThemeConfig copyWith({
    String? name,
    Color? backgroundColor,
    Color? surfaceColor,
    Color? accentColor,
    Color? textColor,
    double? panelOpacity,
    double? miniPlayerOpacity,
    double? blurSigma,
    double? cornerRadius,
    bool? adaptiveFromCover,
    bool? coverBackdropEnabled,
    double? coverBackdropOpacity,
    String? backgroundImagePath,
    bool clearBackgroundImage = false,
    bool? performanceMode,
  }) {
    return SpohrdzThemeConfig(
      name: name ?? this.name,
      backgroundColor: backgroundColor ?? this.backgroundColor,
      surfaceColor: surfaceColor ?? this.surfaceColor,
      accentColor: accentColor ?? this.accentColor,
      textColor: textColor ?? this.textColor,
      panelOpacity: panelOpacity ?? this.panelOpacity,
      miniPlayerOpacity: miniPlayerOpacity ?? this.miniPlayerOpacity,
      blurSigma: blurSigma ?? this.blurSigma,
      cornerRadius: cornerRadius ?? this.cornerRadius,
      adaptiveFromCover: adaptiveFromCover ?? this.adaptiveFromCover,
      coverBackdropEnabled: coverBackdropEnabled ?? this.coverBackdropEnabled,
      coverBackdropOpacity: coverBackdropOpacity ?? this.coverBackdropOpacity,
      backgroundImagePath: clearBackgroundImage ? null : (backgroundImagePath ?? this.backgroundImagePath),
      performanceMode: performanceMode ?? this.performanceMode,
    );
  }

  Map<String, dynamic> toJson() => {
        'name': name,
        'backgroundColor': colorToHex(backgroundColor),
        'surfaceColor': colorToHex(surfaceColor),
        'accentColor': colorToHex(accentColor),
        'textColor': colorToHex(textColor),
        'panelOpacity': panelOpacity,
        'miniPlayerOpacity': miniPlayerOpacity,
        'blurSigma': blurSigma,
        'cornerRadius': cornerRadius,
        'adaptiveFromCover': adaptiveFromCover,
        'coverBackdropEnabled': coverBackdropEnabled,
        'coverBackdropOpacity': coverBackdropOpacity,
        'backgroundImagePath': backgroundImagePath,
        'performanceMode': performanceMode,
      };

  factory SpohrdzThemeConfig.fromJson(Map<String, dynamic> j) => SpohrdzThemeConfig(
        name: j['name'] as String? ?? 'Personalizado',
        backgroundColor: hexToColor(j['backgroundColor'] as String? ?? '#090C12'),
        surfaceColor: hexToColor(j['surfaceColor'] as String? ?? '#161C28'),
        accentColor: hexToColor(j['accentColor'] as String? ?? '#22D3EE'),
        textColor: hexToColor(j['textColor'] as String? ?? '#F4F6FA'),
        panelOpacity: (j['panelOpacity'] as num?)?.toDouble() ?? 0.62,
        miniPlayerOpacity: (j['miniPlayerOpacity'] as num?)?.toDouble() ?? 0.84,
        blurSigma: (j['blurSigma'] as num?)?.toDouble() ?? 8.0,
        cornerRadius: (j['cornerRadius'] as num?)?.toDouble() ?? 18.0,
        adaptiveFromCover: j['adaptiveFromCover'] as bool? ?? true,
        coverBackdropEnabled: j['coverBackdropEnabled'] as bool? ?? true,
        coverBackdropOpacity: (j['coverBackdropOpacity'] as num?)?.toDouble() ?? 0.28,
        backgroundImagePath: j['backgroundImagePath'] as String?,
        performanceMode: j['performanceMode'] as bool? ?? true,
      );

  static const List<SpohrdzThemeConfig> builtInPresets = [
    SpohrdzThemeConfig(
      name: 'Obsidian Glass',
      backgroundColor: Color(0xFF090C12),
      surfaceColor: Color(0xFF161C28),
      accentColor: Color(0xFF22D3EE),
      textColor: Color(0xFFF4F6FA),
      panelOpacity: 0.50,
      miniPlayerOpacity: 0.74,
      blurSigma: 20,
      cornerRadius: 18,
      adaptiveFromCover: true,
      coverBackdropEnabled: true,
      coverBackdropOpacity: 0.30,
    ),
    SpohrdzThemeConfig(
      name: 'Midnight Emerald',
      backgroundColor: Color(0xFF07110C),
      surfaceColor: Color(0xFF12231B),
      accentColor: Color(0xFF1DB954),
      textColor: Color(0xFFF2FBF5),
      panelOpacity: 0.58,
      miniPlayerOpacity: 0.78,
      blurSigma: 16,
      cornerRadius: 16,
      adaptiveFromCover: false,
      coverBackdropEnabled: true,
      coverBackdropOpacity: 0.22,
    ),
    SpohrdzThemeConfig(
      name: 'Velvet Rose',
      backgroundColor: Color(0xFF140912),
      surfaceColor: Color(0xFF271425),
      accentColor: Color(0xFFF472B6),
      textColor: Color(0xFFFFF1F7),
      panelOpacity: 0.46,
      miniPlayerOpacity: 0.68,
      blurSigma: 24,
      cornerRadius: 22,
      adaptiveFromCover: false,
      coverBackdropEnabled: true,
      coverBackdropOpacity: 0.34,
    ),
    SpohrdzThemeConfig(
      name: 'Amber Dusk',
      backgroundColor: Color(0xFF120D08),
      surfaceColor: Color(0xFF261B12),
      accentColor: Color(0xFFF59E0B),
      textColor: Color(0xFFFFF8EE),
      panelOpacity: 0.54,
      miniPlayerOpacity: 0.76,
      blurSigma: 14,
      cornerRadius: 14,
      adaptiveFromCover: false,
      coverBackdropEnabled: true,
      coverBackdropOpacity: 0.24,
    ),
    SpohrdzThemeConfig(
      name: 'Crystal Frost',
      backgroundColor: Color(0xFF0E1726),
      surfaceColor: Color(0xFF283B57),
      accentColor: Color(0xFF93C5FD),
      textColor: Color(0xFFF8FAFC),
      panelOpacity: 0.32,
      miniPlayerOpacity: 0.52,
      blurSigma: 28,
      cornerRadius: 24,
      adaptiveFromCover: true,
      coverBackdropEnabled: true,
      coverBackdropOpacity: 0.40,
    ),
  ];
}

class ThemeController extends ChangeNotifier {
  static const _kThemeKey = 'spohrdz_active_theme_v1';

  SpohrdzThemeConfig _config = SpohrdzThemeConfig.builtInPresets.first;
  CoverPalette? _dynamicPalette;

  SpohrdzThemeConfig get config => _config;

  Color get effectiveBackground {
    if (_config.adaptiveFromCover && _dynamicPalette != null) {
      return hexToColor(_dynamicPalette!.backgroundHex, fallback: _config.backgroundColor);
    }
    return _config.backgroundColor;
  }

  Color get effectiveSurface {
    if (_config.adaptiveFromCover && _dynamicPalette != null) {
      return hexToColor(_dynamicPalette!.surfaceHex, fallback: _config.surfaceColor);
    }
    return _config.surfaceColor;
  }

  Color get effectiveAccent {
    if (_config.adaptiveFromCover && _dynamicPalette != null) {
      return hexToColor(_dynamicPalette!.accentHex, fallback: _config.accentColor);
    }
    return _config.accentColor;
  }

  Color get effectiveDominant {
    if (_config.adaptiveFromCover && _dynamicPalette != null) {
      return hexToColor(_dynamicPalette!.dominantHex, fallback: _config.surfaceColor);
    }
    return _config.surfaceColor;
  }

  Color get effectiveText => _config.textColor;
  Color get secondaryText => _config.textColor.withValues(alpha: 0.66);

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kThemeKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        _config = SpohrdzThemeConfig.fromJson(jsonDecode(raw) as Map<String, dynamic>);
      } catch (_) {}
    }
    notifyListeners();
  }

  Future<void> update(SpohrdzThemeConfig next) async {
    _config = next;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kThemeKey, jsonEncode(_config.toJson()));
  }

  void applyDynamicPalette(CoverPalette? palette) {
    _dynamicPalette = palette;
    if (_config.adaptiveFromCover) {
      notifyListeners();
    }
  }

  String exportJson() => const JsonEncoder.withIndent('  ').convert(_config.toJson());

  Future<bool> importJson(String raw) async {
    try {
      final parsed = SpohrdzThemeConfig.fromJson(jsonDecode(raw) as Map<String, dynamic>);
      await update(parsed);
      return true;
    } catch (_) {
      return false;
    }
  }
}
