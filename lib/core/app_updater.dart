import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:path_provider/path_provider.dart';

import '../theme/theme_controller.dart';

const String kAppVersion = '2.2.0';
const String kGithubRepo = 'josehernandezdeves/spohrdz-app';

class UpdateInfo {
  final String version;
  final String tagName;
  final String notes;
  final String apkUrl;
  final int sizeBytes;

  const UpdateInfo({
    required this.version,
    required this.tagName,
    required this.notes,
    required this.apkUrl,
    required this.sizeBytes,
  });

  String get formattedSize {
    if (sizeBytes <= 0) return '';
    return '${(sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}

class AppUpdater {
  static const MethodChannel _channel = MethodChannel('com.spohrdz.spohrdz/updater');

  static bool isNewerVersion(String remote, String current) {
    final rParts = remote
        .replaceAll(RegExp(r'^v', caseSensitive: false), '')
        .split('.')
        .map((e) => int.tryParse(e.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0)
        .toList();
    final cParts = current
        .replaceAll(RegExp(r'^v', caseSensitive: false), '')
        .split('.')
        .map((e) => int.tryParse(e.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0)
        .toList();
    final len = rParts.length > cParts.length ? rParts.length : cParts.length;
    for (int i = 0; i < len; i++) {
      final rv = i < rParts.length ? rParts[i] : 0;
      final cv = i < cParts.length ? cParts[i] : 0;
      if (rv > cv) return true;
      if (rv < cv) return false;
    }
    return false;
  }

  static Future<UpdateInfo?> checkForUpdate() async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final uri = Uri.parse('https://api.github.com/repos/$kGithubRepo/releases/latest');
      final req = await client.getUrl(uri);
      req.headers.set('User-Agent', 'Spohrdz/$kAppVersion');
      req.headers.set('Accept', 'application/vnd.github+json');
      final resp = await req.close().timeout(const Duration(seconds: 10));
      if (resp.statusCode != 200) return null;

      final bodyStr = await resp.transform(utf8.decoder).join();
      final data = jsonDecode(bodyStr) as Map<String, dynamic>;
      final tag = (data['tag_name'] as String? ?? '').trim();
      final cleanVer = tag.replaceAll(RegExp(r'^v', caseSensitive: false), '');
      if (cleanVer.isEmpty || !isNewerVersion(cleanVer, kAppVersion)) {
        return null;
      }

      final assets = (data['assets'] as List<dynamic>? ?? []);
      Map<String, dynamic>? apkAsset;
      for (final a in assets) {
        final m = a as Map<String, dynamic>;
        final name = (m['name'] as String? ?? '').toLowerCase();
        if (name.endsWith('.apk')) {
          apkAsset = m;
          break;
        }
      }
      if (apkAsset == null) return null;

      final apkUrl = apkAsset['browser_download_url'] as String? ?? '';
      if (apkUrl.isEmpty) return null;

      return UpdateInfo(
        version: cleanVer,
        tagName: tag,
        notes: (data['body'] as String? ?? '').trim(),
        apkUrl: apkUrl,
        sizeBytes: (apkAsset['size'] as num?)?.toInt() ?? 0,
      );
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }

  static Future<void> downloadAndInstall(
    UpdateInfo info,
    void Function(double progress) onProgress,
  ) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
    try {
      final req = await client.getUrl(Uri.parse(info.apkUrl));
      req.headers.set('User-Agent', 'Spohrdz/$kAppVersion');
      final resp = await req.close();
      if (resp.statusCode != 200) {
        throw Exception('Error descargando APK (HTTP ${resp.statusCode})');
      }

      final dir = await getTemporaryDirectory();
      final outFile = File('${dir.path}/spohrdz_update.apk');
      if (await outFile.exists()) {
        await outFile.delete();
      }

      final total = resp.contentLength > 0 ? resp.contentLength : info.sizeBytes;
      int received = 0;
      final sink = outFile.openWrite();
      await for (final chunk in resp) {
        sink.add(chunk);
        received += chunk.length;
        if (total > 0) {
          onProgress((received / total).clamp(0.0, 1.0));
        }
      }
      await sink.flush();
      await sink.close();

      await _channel.invokeMethod('installApk', {'path': outFile.path});
    } finally {
      client.close();
    }
  }

  static Future<void> showUpdateDialog(
    BuildContext context,
    ThemeController theme,
    UpdateInfo info,
  ) async {
    bool downloading = false;
    double progress = 0.0;
    String? error;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final text = theme.effectiveText;
          final sub = theme.secondaryText;
          final accent = theme.effectiveAccent;
          return AlertDialog(
            backgroundColor: theme.effectiveSurface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(theme.config.cornerRadius),
            ),
            title: Row(
              children: [
                Icon(LucideIcons.circleArrowUp, color: accent, size: 22),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Nueva versión v${info.version}',
                    style: TextStyle(color: text, fontSize: 18, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Tienes v$kAppVersion instalada${info.formattedSize.isNotEmpty ? ' · ${info.formattedSize}' : ''}.',
                  style: TextStyle(color: sub, fontSize: 12.5),
                ),
                if (info.notes.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 160),
                    child: SingleChildScrollView(
                      child: Text(
                        info.notes,
                        style: TextStyle(color: text.withValues(alpha: 0.9), fontSize: 13),
                      ),
                    ),
                  ),
                ],
                if (downloading) ...[
                  const SizedBox(height: 16),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: LinearProgressIndicator(
                      value: progress > 0 ? progress : null,
                      minHeight: 6,
                      backgroundColor: text.withValues(alpha: 0.14),
                      valueColor: AlwaysStoppedAnimation<Color>(accent),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Descargando actualización... ${(progress * 100).round()}%',
                    style: TextStyle(color: sub, fontSize: 12),
                  ),
                ],
                if (error != null) ...[
                  const SizedBox(height: 10),
                  Text(error!, style: const TextStyle(color: Colors.redAccent, fontSize: 12)),
                ],
              ],
            ),
            actions: [
              TextButton(
                onPressed: downloading ? null : () => Navigator.pop(ctx),
                child: const Text('Más tarde'),
              ),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: accent,
                  foregroundColor: Colors.black,
                ),
                onPressed: downloading
                    ? null
                    : () async {
                        setDialogState(() {
                          downloading = true;
                          progress = 0.0;
                          error = null;
                        });
                        try {
                          await downloadAndInstall(info, (p) {
                            if (ctx.mounted) {
                              setDialogState(() => progress = p);
                            }
                          });
                          if (ctx.mounted) Navigator.pop(ctx);
                        } catch (e) {
                          setDialogState(() {
                            downloading = false;
                            error = e.toString().replaceAll('Exception: ', '');
                          });
                        }
                      },
                icon: const Icon(LucideIcons.download, size: 17),
                label: Text(downloading ? 'Descargando...' : 'Actualizar'),
              ),
            ],
          );
        },
      ),
    );
  }
}
