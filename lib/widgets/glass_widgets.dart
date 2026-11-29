import 'dart:io';
import 'dart:ui';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../models/models.dart';
import '../theme/theme_controller.dart';

class GlassContainer extends StatelessWidget {
  final Widget child;
  final ThemeController theme;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final double? opacityOverride;
  final double? radiusOverride;
  final bool enableBlur;

  const GlassContainer({
    super.key,
    required this.child,
    required this.theme,
    this.padding,
    this.margin,
    this.opacityOverride,
    this.radiusOverride,
    this.enableBlur = false,
  });

  @override
  Widget build(BuildContext context) {
    final cfg = theme.config;
    final radius = radiusOverride ?? cfg.cornerRadius;
    final opacity = opacityOverride ?? cfg.panelOpacity;
    final surface = theme.effectiveSurface.withValues(alpha: opacity);

    Widget content = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: theme.effectiveText.withValues(alpha: 0.10),
          width: 1,
        ),
      ),
      child: child,
    );

    final shouldBlur = (enableBlur || !cfg.performanceMode) && cfg.blurSigma > 0.5;
    if (shouldBlur) {
      final sigma = cfg.performanceMode ? cfg.blurSigma.clamp(0.0, 10.0) : cfg.blurSigma;
      content = ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
          child: content,
        ),
      );
    }

    if (margin != null) {
      return Padding(padding: margin!, child: content);
    }
    return content;
  }
}

class TrackArtwork extends StatelessWidget {
  final Track track;
  final double size;
  final double radius;
  final ThemeController theme;

  const TrackArtwork({
    super.key,
    required this.track,
    required this.size,
    required this.radius,
    required this.theme,
  });

  String _highResCoverUrl(String url) {
    if (url.isEmpty) return url;
    final targetPx = size >= 150 ? 800 : 300;
    if (url.contains('googleusercontent.com') || url.contains('ggpht.com')) {
      final base = url.replaceFirst(RegExp(r'=(w\d+-h\d+|s\d+).*$'), '');
      return '$base=w$targetPx-h$targetPx-l90-rj';
    }
    if (url.contains('dzcdn.net')) {
      return url.replaceFirst(RegExp(r'/\d+x\d+-'), '/${targetPx}x$targetPx-');
    }
    if (url.contains('mzstatic.com')) {
      return url.replaceFirst(RegExp(r'\d+x\d+bb'), '${targetPx}x${targetPx}bb');
    }
    if (url.contains('i.ytimg.com/vi/')) {
      return url
          .replaceFirst('/default.jpg', '/hqdefault.jpg')
          .replaceFirst('/mqdefault.jpg', '/hqdefault.jpg');
    }
    return url;
  }

  @override
  Widget build(BuildContext context) {
    final cachePx = (size * 2.5).round().clamp(96, 900);
    final hdUrl = _highResCoverUrl(track.coverUrl);
    final useLocalFile = size < 150 &&
        track.localCoverPath != null &&
        File(track.localCoverPath!).existsSync();

    Widget img;
    if (useLocalFile) {
      img = Image.file(
        File(track.localCoverPath!),
        width: size,
        height: size,
        cacheWidth: cachePx,
        cacheHeight: cachePx,
        filterQuality: FilterQuality.medium,
        fit: BoxFit.cover,
      );
    } else if (hdUrl.isNotEmpty) {
      img = CachedNetworkImage(
        imageUrl: hdUrl,
        width: size,
        height: size,
        memCacheWidth: cachePx,
        memCacheHeight: cachePx,
        filterQuality: FilterQuality.medium,
        fit: BoxFit.cover,
        fadeInDuration: const Duration(milliseconds: 120),
        placeholder: (_, __) => _placeholder(),
        errorWidget: (_, __, ___) {
          if (track.localCoverPath != null && File(track.localCoverPath!).existsSync()) {
            return Image.file(
              File(track.localCoverPath!),
              width: size,
              height: size,
              fit: BoxFit.cover,
            );
          }
          return _placeholder();
        },
      );
    } else if (track.localCoverPath != null && File(track.localCoverPath!).existsSync()) {
      img = Image.file(
        File(track.localCoverPath!),
        width: size,
        height: size,
        cacheWidth: cachePx,
        cacheHeight: cachePx,
        fit: BoxFit.cover,
      );
    } else {
      img = _placeholder();
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: img,
    );
  }

  Widget _placeholder() {
    return Container(
      width: size,
      height: size,
      color: theme.effectiveSurface.withValues(alpha: 0.8),
      alignment: Alignment.center,
      child: Icon(
        LucideIcons.music,
        color: theme.effectiveAccent,
        size: size * 0.44,
      ),
    );
  }
}

class TrackTile extends StatelessWidget {
  final Track track;
  final ThemeController theme;
  final bool isCurrent;
  final bool isDownloading;
  final VoidCallback onTap;
  final VoidCallback onLike;
  final VoidCallback onDownload;
  final VoidCallback? onMore;

  const TrackTile({
    super.key,
    required this.track,
    required this.theme,
    required this.isCurrent,
    required this.isDownloading,
    required this.onTap,
    required this.onLike,
    required this.onDownload,
    this.onMore,
  });

  @override
  Widget build(BuildContext context) {
    final accent = theme.effectiveAccent;
    final text = theme.effectiveText;
    final sub = theme.secondaryText;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(theme.config.cornerRadius * 0.8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Row(
          children: [
            Stack(
              alignment: Alignment.center,
              children: [
                TrackArtwork(
                  track: track,
                  size: 52,
                  radius: (theme.config.cornerRadius * 0.55).clamp(6, 14),
                  theme: theme,
                ),
                if (isCurrent)
                  Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular((theme.config.cornerRadius * 0.55).clamp(6, 14)),
                    ),
                    child: Icon(
                      LucideIcons.audioLines,
                      color: accent,
                      size: 24,
                    ),
                  ),
              ],
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    track.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: isCurrent ? accent : text,
                      fontWeight: FontWeight.w600,
                      fontSize: 15,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      if (track.isDownloaded) ...[
                        Icon(
                          LucideIcons.circleCheck,
                          color: accent,
                          size: 13,
                        ),
                        const SizedBox(width: 4),
                      ],
                      Expanded(
                        child: Text(
                          '${track.artist}  ·  ${track.primaryGenre}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: sub, fontSize: 12.5),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (isDownloading)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2, color: accent),
                ),
              )
            else
              IconButton(
                onPressed: onDownload,
                icon: Icon(
                  track.isDownloaded
                      ? LucideIcons.cloudCheck
                      : LucideIcons.download,
                  color: track.isDownloaded ? accent : sub,
                  size: 20,
                ),
                tooltip: track.isDownloaded ? 'Guardada offline' : 'Descargar offline',
              ),
            IconButton(
              onPressed: onLike,
              icon: Icon(
                LucideIcons.heart,
                color: track.isLiked ? accent : sub,
                size: 20,
              ),
            ),
            if (onMore != null)
              IconButton(
                onPressed: onMore,
                icon: Icon(
                  LucideIcons.ellipsisVertical,
                  color: sub,
                  size: 20,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
