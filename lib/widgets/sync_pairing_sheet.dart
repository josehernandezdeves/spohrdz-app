import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../player/audio_controller.dart';
import '../services/p2p_sync_service.dart';
import '../theme/theme_controller.dart';
import 'glass_widgets.dart';

class SyncPairingSheet extends StatefulWidget {
  final ThemeController theme;
  final PlayerController? player;

  const SyncPairingSheet({super.key, required this.theme, this.player});

  static Future<void> show(
    BuildContext context,
    ThemeController theme, {
    PlayerController? player,
  }) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => SyncPairingSheet(theme: theme, player: player),
    );
  }

  @override
  State<SyncPairingSheet> createState() => _SyncPairingSheetState();
}

class _SyncPairingSheetState extends State<SyncPairingSheet> with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final TextEditingController _pinController = TextEditingController();
  final TextEditingController _manualIpController = TextEditingController();
  String? _selectedHostIp;
  final int _selectedHostPort = P2pSyncService.defaultHttpPort;
  bool _connecting = false;
  bool _closingAfterConnect = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    P2pSyncService.instance.addListener(_onSyncStateChanged);
    P2pSyncService.instance.startDiscovery();
  }

  void _onSyncStateChanged() {
    if (!mounted || _closingAfterConnect) return;
    if (_selectedHostIp == null && P2pSyncService.instance.discoveredHosts.length == 1) {
      _selectedHostIp = P2pSyncService.instance.discoveredHosts.first.ip;
    }
    setState(() {});
  }

  @override
  void dispose() {
    P2pSyncService.instance.removeListener(_onSyncStateChanged);
    P2pSyncService.instance.stopDiscovery();
    _tabController.dispose();
    _pinController.dispose();
    _manualIpController.dispose();
    super.dispose();
  }

  Future<void> _startHostSession() async {
    setState(() => _errorMessage = null);
    try {
      final name = Platform.localHostname.isNotEmpty
          ? Platform.localHostname
          : (Platform.isWindows ? 'PC Windows' : 'Dispositivo Móvil');
      await P2pSyncService.instance.startHosting(deviceName: name);
    } catch (e) {
      setState(() => _errorMessage = 'Error al crear sesión: $e');
    }
  }

  Future<void> _connectToSelectedHost() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final pin = _pinController.text.trim();
    final targetIp = _selectedHostIp ?? _manualIpController.text.trim();

    if (targetIp.isEmpty) {
      setState(() => _errorMessage = 'Selecciona o ingresa la IP del anfitrión.');
      return;
    }
    if (pin.length < 6) {
      setState(() => _errorMessage = 'Ingresa el código PIN de 6 dígitos.');
      return;
    }

    setState(() {
      _connecting = true;
      _closingAfterConnect = true;
      _errorMessage = null;
    });

    final messenger = ScaffoldMessenger.of(context);
    try {
      final myName = Platform.isWindows ? 'Spohrdz Desktop' : 'Spohrdz Móvil';
      final ok = await P2pSyncService.instance.connectToHost(
        hostIp: targetIp,
        port: _selectedHostPort,
        pin: pin,
        myDeviceName: myName,
      );
      if (ok && mounted) {
        Navigator.pop(context);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          messenger.showSnackBar(
            const SnackBar(
              content: Text('Dispositivos sincronizados. Recibiendo biblioteca...'),
              behavior: SnackBarBehavior.floating,
            ),
          );
        });
      }
    } catch (e) {
      _closingAfterConnect = false;
      if (mounted) {
        setState(() => _errorMessage = e.toString().replaceAll('Exception: ', ''));
      }
    } finally {
      if (mounted && !_closingAfterConnect) setState(() => _connecting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final accent = theme.effectiveAccent;
    final text = theme.effectiveText;
    final sub = theme.secondaryText;
    final sync = P2pSyncService.instance;

    return Container(
      height: MediaQuery.of(context).size.height * 0.75,
      decoration: BoxDecoration(
        color: theme.effectiveSurface.withValues(alpha: 0.96),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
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
          const SizedBox(height: 16),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                Icon(LucideIcons.wifi, color: accent, size: 22),
                const SizedBox(width: 12),
                Text(
                  'Sincronización Local Wi-Fi',
                  style: TextStyle(
                    color: text,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Spacer(),
                if (sync.isConnected)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFF10B981).withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFF10B981).withValues(alpha: 0.4)),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(LucideIcons.circleCheck, color: Color(0xFF10B981), size: 14),
                        SizedBox(width: 6),
                        Text(
                          'Conectado',
                          style: TextStyle(
                            color: Color(0xFF10B981),
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Text(
              'Escucha la misma música o controla la reproducción en tiempo real entre tus dispositivos en la misma red.',
              style: TextStyle(color: sub, fontSize: 13, height: 1.35),
            ),
          ),
          const SizedBox(height: 14),

          // Tabs
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 20),
            decoration: BoxDecoration(
              color: text.withValues(alpha: 0.05),
              borderRadius: BorderRadius.circular(12),
            ),
            child: TabBar(
              controller: _tabController,
              indicatorSize: TabBarIndicatorSize.tab,
              indicator: BoxDecoration(
                color: accent.withValues(alpha: 0.22),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: accent.withValues(alpha: 0.4)),
              ),
              labelColor: text,
              unselectedLabelColor: sub,
              labelStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
              dividerColor: Colors.transparent,
              tabs: const [
                Tab(text: 'Compartir sesión (PIN)'),
                Tab(text: 'Conectar a dispositivo'),
              ],
            ),
          ),

          if (_errorMessage != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
              child: Text(
                _errorMessage!,
                style: const TextStyle(color: Color(0xFFEF4444), fontSize: 12.5),
              ),
            ),

          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                _buildHostTab(context, theme, accent, text, sub, sync),
                _buildClientTab(context, theme, accent, text, sub, sync),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // -------------------------------------------------------------
  // TAB 1: Host Room
  // -------------------------------------------------------------
  Widget _buildHostTab(
    BuildContext context,
    ThemeController theme,
    Color accent,
    Color text,
    Color sub,
    P2pSyncService sync,
  ) {
    final pin = sync.currentPin;
    final isHosting = sync.isHosting;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (!isHosting) ...[
            const SizedBox(height: 20),
            Icon(LucideIcons.cast, size: 48, color: sub.withValues(alpha: 0.4)),
            const SizedBox(height: 14),
            Text(
              'Crea una sala local para que otro dispositivo se conecte mediante un código seguro.',
              textAlign: TextAlign.center,
              style: TextStyle(color: sub, fontSize: 13.5),
            ),
            const SizedBox(height: 24),
            ElevatedButton.icon(
              onPressed: _startHostSession,
              icon: const Icon(LucideIcons.radio, size: 18),
              label: const Text('Generar código de emparejamiento'),
              style: ElevatedButton.styleFrom(
                backgroundColor: accent,
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
            ),
          ] else ...[
            Text(
              'Código de emparejamiento:',
              style: TextStyle(color: sub, fontSize: 13),
            ),
            const SizedBox(height: 12),
            GestureDetector(
              onTap: () {
                if (pin != null) {
                  Clipboard.setData(ClipboardData(text: pin));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Código copiado al portapapeles.'),
                      duration: Duration(seconds: 2),
                    ),
                  );
                }
              },
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
                decoration: BoxDecoration(
                  color: text.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: accent.withValues(alpha: 0.5), width: 1.5),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '${pin?.substring(0, 3)} ${pin?.substring(3)}',
                      style: TextStyle(
                        color: text,
                        fontSize: 32,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 4,
                        fontFamily: 'monospace',
                      ),
                    ),
                    const SizedBox(width: 14),
                    Icon(LucideIcons.copy, color: accent, size: 20),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 10),
                Text(
                  sync.connectedPeerName != null
                      ? 'Conectado con: ${sync.connectedPeerName}'
                      : 'Esperando conexión en la red local...',
                  style: TextStyle(color: sub, fontSize: 13),
                ),
              ],
            ),
            if (sync.connectedPeerName != null) ...[
              const SizedBox(height: 18),
              GlassContainer(
                theme: theme,
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(LucideIcons.sparkles, color: accent, size: 18),
                        const SizedBox(width: 8),
                        Text(
                          'Sincronizar biblioteca y recomendaciones',
                          style: TextStyle(color: text, fontWeight: FontWeight.w600, fontSize: 13.5),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Envía tu historial de escuchados, favoritos y afinidades al dispositivo vinculado.',
                      style: TextStyle(color: sub, fontSize: 12),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        onPressed: (widget.player?.isSyncingLibrary ?? false)
                            ? null
                            : () async {
                                await widget.player?.syncLibraryNow();
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text('¡Biblioteca y recomendaciones sincronizadas con éxito!'),
                                      duration: Duration(seconds: 2),
                                    ),
                                  );
                                }
                              },
                        icon: (widget.player?.isSyncingLibrary ?? false)
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(LucideIcons.refreshCw, size: 15),
                        label: Text(
                          (widget.player?.isSyncingLibrary ?? false)
                              ? 'Sincronizando...'
                              : 'Sincronizar mi música ahora',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: accent,
                          foregroundColor: Colors.black,
                          padding: const EdgeInsets.symmetric(vertical: 11),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 20),
            OutlinedButton.icon(
              onPressed: () => sync.stopAll(),
              icon: const Icon(LucideIcons.power, size: 16),
              label: const Text('Cerrar sesión local'),
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFFEF4444),
                side: const BorderSide(color: Color(0xFFEF4444)),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ],
        ],
      ),
    );
  }

  // -------------------------------------------------------------
  // TAB 2: Connect as Client
  // -------------------------------------------------------------
  Widget _buildClientTab(
    BuildContext context,
    ThemeController theme,
    Color accent,
    Color text,
    Color sub,
    P2pSyncService sync,
  ) {
    final hosts = sync.discoveredHosts;
    final isConnected = sync.isClient && sync.isConnected;

    if (isConnected) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(LucideIcons.checkCircle2, color: Color(0xFF10B981), size: 52),
            const SizedBox(height: 16),
            Text(
              'Conectado al anfitrión',
              style: TextStyle(color: text, fontSize: 18, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text(
              sync.connectedPeerName ?? 'Dispositivo remoto',
              style: TextStyle(color: sub, fontSize: 14),
            ),
            const SizedBox(height: 24),
            // Mode toggle
            GlassContainer(
              theme: theme,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: SwitchListTile(
                contentPadding: EdgeInsets.zero,
                activeThumbColor: accent,
                title: Text('Modo "Escuchar juntos"', style: TextStyle(color: text, fontSize: 14)),
                subtitle: Text(
                  'Si está activo, este dispositivo reproducirá el audio al mismo tiempo.',
                  style: TextStyle(color: sub, fontSize: 12),
                ),
                value: sync.isListenAlong,
                onChanged: (val) => sync.isListenAlong = val,
              ),
            ),
            const SizedBox(height: 14),
            // Library Sync Card
            GlassContainer(
              theme: theme,
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(LucideIcons.sparkles, color: accent, size: 18),
                      const SizedBox(width: 8),
                      Text(
                        'Sincronizar biblioteca y recomendaciones',
                        style: TextStyle(color: text, fontWeight: FontWeight.w600, fontSize: 13.5),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Trae tus escuchados, favoritos, playlists y afinidades desde el anfitrión.',
                    style: TextStyle(color: sub, fontSize: 12),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: (widget.player?.isSyncingLibrary ?? false)
                          ? null
                          : () async {
                              await widget.player?.syncLibraryNow();
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text('¡Biblioteca y recomendaciones sincronizadas con éxito!'),
                                    duration: Duration(seconds: 2),
                                  ),
                                );
                              }
                            },
                      icon: (widget.player?.isSyncingLibrary ?? false)
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(LucideIcons.refreshCw, size: 15),
                      label: Text(
                        (widget.player?.isSyncingLibrary ?? false)
                            ? 'Sincronizando...'
                            : 'Sincronizar mi música ahora',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: accent,
                        foregroundColor: Colors.black,
                        padding: const EdgeInsets.symmetric(vertical: 11),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            ElevatedButton.icon(
              onPressed: () => sync.disconnect(),
              icon: const Icon(LucideIcons.logOut, size: 16),
              label: const Text('Desconectar'),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFEF4444).withValues(alpha: 0.8),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ],
        ),
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Dispositivos detectados:', style: TextStyle(color: text, fontSize: 13.5, fontWeight: FontWeight.w600)),
              IconButton(
                icon: const Icon(LucideIcons.refreshCw, size: 16),
                color: accent,
                onPressed: () => sync.startDiscovery(),
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (hosts.isEmpty)
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: text.withValues(alpha: 0.04),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Buscando anfitriones en la red Wi-Fi...',
                      style: TextStyle(color: sub, fontSize: 12.5),
                    ),
                  ),
                ],
              ),
            )
          else
            ...hosts.map((h) {
              final isSel = _selectedHostIp == h.ip;
              return GestureDetector(
                onTap: () => setState(() => _selectedHostIp = h.ip),
                child: Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: isSel ? accent.withValues(alpha: 0.15) : text.withValues(alpha: 0.04),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: isSel ? accent : Colors.transparent,
                      width: 1.5,
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        h.platform.toLowerCase().contains('win') ? LucideIcons.monitor : LucideIcons.smartphone,
                        color: isSel ? accent : sub,
                        size: 20,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(h.deviceName, style: TextStyle(color: text, fontWeight: FontWeight.w600, fontSize: 13.5)),
                            Text('${h.ip}:${h.port}', style: TextStyle(color: sub, fontSize: 11.5)),
                          ],
                        ),
                      ),
                      if (isSel) Icon(LucideIcons.check, color: accent, size: 18),
                    ],
                  ),
                ),
              );
            }),

          const SizedBox(height: 16),
          Text('Código PIN (6 dígitos):', style: TextStyle(color: text, fontSize: 13.5, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          TextField(
            controller: _pinController,
            keyboardType: TextInputType.number,
            maxLength: 6,
            style: TextStyle(
              color: text,
              fontSize: 22,
              fontWeight: FontWeight.w700,
              letterSpacing: 4,
              fontFamily: 'monospace',
            ),
            decoration: InputDecoration(
              counterText: '',
              hintText: '123456',
              hintStyle: TextStyle(color: sub.withValues(alpha: 0.4), letterSpacing: 4),
              filled: true,
              fillColor: text.withValues(alpha: 0.06),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: accent),
              ),
              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            ),
          ),

          const SizedBox(height: 12),
          // Manual IP input fallback
          ExpansionTile(
            title: Text('Ingresar IP manualmente', style: TextStyle(color: sub, fontSize: 12.5)),
            tilePadding: EdgeInsets.zero,
            children: [
              TextField(
                controller: _manualIpController,
                style: TextStyle(color: text, fontSize: 13),
                decoration: InputDecoration(
                  hintText: '192.168.1.50',
                  hintStyle: TextStyle(color: sub.withValues(alpha: 0.4)),
                  filled: true,
                  fillColor: text.withValues(alpha: 0.06),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                ),
              ),
            ],
          ),

          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _connecting ? null : _connectToSelectedHost,
              icon: _connecting
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(LucideIcons.link, size: 18),
              label: Text(_connecting ? 'Emparejando...' : 'Conectar dispositivo'),
              style: ElevatedButton.styleFrom(
                backgroundColor: accent,
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
