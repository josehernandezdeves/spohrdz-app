import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/foundation.dart';
import '../models/models.dart';

class DiscoveredHost {
  final String ip;
  final int port;
  final String deviceName;
  final String platform;
  final DateTime lastSeen;

  DiscoveredHost({
    required this.ip,
    required this.port,
    required this.deviceName,
    required this.platform,
    required this.lastSeen,
  });
}

enum SyncRole { none, host, client }

class P2pSyncService extends ChangeNotifier {
  static final P2pSyncService instance = P2pSyncService._();
  P2pSyncService._();

  static const int udpPort = 45454;
  static const int defaultHttpPort = 45455;

  SyncRole _role = SyncRole.none;
  String? _currentPin;
  String? _sessionToken;
  String? _connectedPeerName;
  bool _isListenAlong = false; // If true, client also plays the audio locally

  SyncRole get role => _role;
  bool get isHosting => _role == SyncRole.host;
  bool get isClient => _role == SyncRole.client;
  bool get isConnected => _connectedSockets.isNotEmpty || _clientSocket != null;
  String? get currentPin => _currentPin;
  String? get connectedPeerName => _connectedPeerName;
  bool get isListenAlong => _isListenAlong;

  set isListenAlong(bool val) {
    _isListenAlong = val;
    notifyListeners();
  }

  // Host properties
  HttpServer? _httpServer;
  RawDatagramSocket? _udpHostSocket;
  Timer? _beaconTimer;
  final List<WebSocket> _connectedSockets = [];

  // Client properties
  RawDatagramSocket? _udpClientSocket;
  WebSocket? _clientSocket;
  final Map<String, DiscoveredHost> _discoveredHosts = {};
  List<DiscoveredHost> get discoveredHosts => _discoveredHosts.values.toList();

  // Callbacks hooked to PlayerController
  void Function(String action, dynamic data)? onRemoteActionReceived;
  void Function(Map<String, dynamic> state)? onRemoteStateReceived;
  Future<void> Function()? onRequestLibraryExport;
  Future<void> Function(Map<String, dynamic> libraryData)? onLibraryDataReceived;

  // -------------------------------------------------------------
  // HOST MODE: Create Room & Generate PIN
  // -------------------------------------------------------------
  Future<String> startHosting({required String deviceName}) async {
    await stopAll();

    // 1. Generate 6-digit random PIN
    final rng = Random();
    _currentPin = (100000 + rng.nextInt(900000)).toString();
    _sessionToken = (100000000 + rng.nextInt(900000000)).toString();
    _role = SyncRole.host;

    // 2. Start HTTP & WebSocket Server
    try {
      _httpServer = await HttpServer.bind(InternetAddress.anyIPv4, defaultHttpPort);
      _httpServer!.listen(_handleHttpRequest);
      debugPrint('[P2P Sync] Host server listening on port $defaultHttpPort with PIN $_currentPin');
    } catch (e) {
      debugPrint('[P2P Sync] Error starting host server: $e');
      _role = SyncRole.none;
      _currentPin = null;
      notifyListeners();
      rethrow;
    }

    // 3. Start UDP Broadcast Beacon
    try {
      _udpHostSocket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      _udpHostSocket!.broadcastEnabled = true;

      _beaconTimer = Timer.periodic(const Duration(seconds: 2), (_) {
        if (_role != SyncRole.host || _udpHostSocket == null) return;
        final beacon = jsonEncode({
          'app': 'spohrdz_p2p',
          'deviceName': deviceName,
          'platform': Platform.operatingSystem,
          'port': defaultHttpPort,
          'requiresPin': true,
        });
        final bytes = utf8.encode(beacon);
        try {
          _udpHostSocket!.send(bytes, InternetAddress('255.255.255.255'), udpPort);
        } catch (_) {}
      });
    } catch (e) {
      debugPrint('[P2P Sync] UDP beacon broadcast unavailable: $e');
    }

    notifyListeners();
    return _currentPin!;
  }

  void _handleHttpRequest(HttpRequest request) async {
    request.response.headers.add('Access-Control-Allow-Origin', '*');
    request.response.headers.add('Access-Control-Allow-Headers', '*');
    request.response.headers.add('Access-Control-Allow-Methods', 'GET, POST, OPTIONS');

    if (request.method == 'OPTIONS') {
      request.response.statusCode = HttpStatus.ok;
      await request.response.close();
      return;
    }

    final path = request.uri.path;

    if (path == '/pair' && request.method == 'POST') {
      try {
        final content = await utf8.decoder.bind(request).join();
        final data = jsonDecode(content) as Map<String, dynamic>;
        final enteredPin = data['pin']?.toString().trim();
        final clientName = data['clientName']?.toString() ?? 'Dispositivo remoto';

        if (enteredPin == _currentPin) {
          _connectedPeerName = clientName;
          request.response.statusCode = HttpStatus.ok;
          request.response.headers.contentType = ContentType.json;
          request.response.write(jsonEncode({
            'ok': true,
            'token': _sessionToken,
            'hostName': Platform.localHostname,
          }));
          await request.response.close();
          notifyListeners();
        } else {
          request.response.statusCode = HttpStatus.unauthorized;
          request.response.headers.contentType = ContentType.json;
          request.response.write(jsonEncode({
            'ok': false,
            'error': 'Código de emparejamiento incorrecto.',
          }));
          await request.response.close();
        }
      } catch (e) {
        request.response.statusCode = HttpStatus.badRequest;
        await request.response.close();
      }
      return;
    }

    if (path == '/ws') {
      final token = request.uri.queryParameters['token'];
      if (token == _sessionToken) {
        final socket = await WebSocketTransformer.upgrade(request);
        _connectedSockets.add(socket);
        debugPrint('[P2P Sync] Client connected via WebSocket');
        notifyListeners();

        // Auto trigger library sync to share library with newly connected peer
        Future.delayed(const Duration(milliseconds: 350), () {
          onRequestLibraryExport?.call();
        });

        socket.listen(
          (message) => _handleSocketMessage(message, isFromHost: false),
          onDone: () {
            _connectedSockets.remove(socket);
            if (_connectedSockets.isEmpty) {
              _connectedPeerName = null;
            }
            notifyListeners();
          },
          onError: (e) {
            _connectedSockets.remove(socket);
            notifyListeners();
          },
        );
      } else {
        request.response.statusCode = HttpStatus.forbidden;
        await request.response.close();
      }
      return;
    }

    request.response.statusCode = HttpStatus.notFound;
    await request.response.close();
  }

  // -------------------------------------------------------------
  // CLIENT MODE: Discover & Connect with PIN
  // -------------------------------------------------------------
  Future<void> startDiscovery() async {
    _discoveredHosts.clear();
    try {
      _udpClientSocket?.close();
      _udpClientSocket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        udpPort,
        reuseAddress: true,
      );
      _udpClientSocket!.listen((RawSocketEvent event) {
        if (event == RawSocketEvent.read) {
          final dg = _udpClientSocket!.receive();
          if (dg != null) {
            _parseBeacon(dg.data, dg.address.address);
          }
        }
      });
      notifyListeners();
    } catch (e) {
      debugPrint('[P2P Sync] Error starting discovery: $e');
    }
  }

  void stopDiscovery() {
    _udpClientSocket?.close();
    _udpClientSocket = null;
  }

  void _parseBeacon(Uint8List data, String hostIp) {
    try {
      final str = utf8.decode(data);
      final json = jsonDecode(str) as Map<String, dynamic>;
      if (json['app'] == 'spohrdz_p2p') {
        final host = DiscoveredHost(
          ip: hostIp,
          port: json['port'] ?? defaultHttpPort,
          deviceName: json['deviceName'] ?? 'Spohrdz Host',
          platform: json['platform'] ?? 'device',
          lastSeen: DateTime.now(),
        );
        _discoveredHosts[hostIp] = host;
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<bool> connectToHost({
    required String hostIp,
    required int port,
    required String pin,
    required String myDeviceName,
  }) async {
    await stopAll();

    final client = HttpClient();
    client.connectionTimeout = const Duration(seconds: 4);

    try {
      final uri = Uri.parse('http://$hostIp:$port/pair');
      final request = await client.postUrl(uri);
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode({
        'pin': pin.trim(),
        'clientName': myDeviceName,
      }));

      final response = await request.close();
      final body = await utf8.decoder.bind(response).join();
      final resJson = jsonDecode(body) as Map<String, dynamic>;

      if (response.statusCode == 200 && resJson['ok'] == true) {
        final token = resJson['token'] as String;
        _sessionToken = token;
        _connectedPeerName = resJson['hostName'] ?? 'Anfitrión';

        // Connect WebSocket
        final wsUri = Uri.parse('ws://$hostIp:$port/ws?token=$token');
        _clientSocket = await WebSocket.connect(wsUri.toString());
        _role = SyncRole.client;

        _clientSocket!.listen(
          (message) => _handleSocketMessage(message, isFromHost: true),
          onDone: () {
            disconnect();
          },
          onError: (e) {
            disconnect();
          },
        );

        notifyListeners();

        // Auto request library from host
        Future.delayed(const Duration(milliseconds: 350), () {
          requestLibrarySync();
        });

        return true;
      } else {
        throw Exception(resJson['error'] ?? 'No se pudo autorizar el emparejamiento.');
      }
    } finally {
      client.close();
    }
  }

  // -------------------------------------------------------------
  // COMMUNICATION & STATE BROADCAST
  // -------------------------------------------------------------
  void broadcastState({
    required Track? currentTrack,
    required bool isPlaying,
    required Duration position,
    required Duration duration,
    required List<Track> queue,
    required int currentIndex,
  }) {
    if (!isConnected) return;

    final msg = jsonEncode({
      'type': 'state_update',
      'currentTrack': currentTrack != null
          ? {
              'id': currentTrack.id,
              'title': currentTrack.title,
              'artist': currentTrack.artist,
              'coverUrl': currentTrack.coverUrl,
              'durationSec': currentTrack.durationSec,
            }
          : null,
      'isPlaying': isPlaying,
      'positionMs': position.inMilliseconds,
      'durationMs': duration.inMilliseconds,
      'currentIndex': currentIndex,
      'queue': queue
          .map((t) => {
                'id': t.id,
                'title': t.title,
                'artist': t.artist,
                'coverUrl': t.coverUrl,
                'durationSec': t.durationSec,
              })
          .toList(),
      'timestamp': DateTime.now().millisecondsSinceEpoch,
    });

    _sendRawMessage(msg);
  }

  void sendAction(String action, [dynamic data]) {
    if (!isConnected) return;
    final msg = jsonEncode({
      'type': 'action',
      'action': action,
      'data': data,
      'timestamp': DateTime.now().millisecondsSinceEpoch,
    });
    _sendRawMessage(msg);
  }

  void _sendRawMessage(String raw) {
    if (_role == SyncRole.host) {
      for (final s in _connectedSockets) {
        try {
          s.add(raw);
        } catch (_) {}
      }
    } else if (_role == SyncRole.client && _clientSocket != null) {
      try {
        _clientSocket!.add(raw);
      } catch (_) {}
    }
  }

  void _handleSocketMessage(dynamic raw, {required bool isFromHost}) {
    try {
      final json = jsonDecode(raw.toString()) as Map<String, dynamic>;
      final type = json['type'];

      if (type == 'action') {
        final action = json['action'] as String;
        final data = json['data'];
        onRemoteActionReceived?.call(action, data);
      } else if (type == 'state_update') {
        onRemoteStateReceived?.call(json);
      } else if (type == 'library_sync') {
        final data = json['data'] as Map<String, dynamic>?;
        if (data != null) {
          onLibraryDataReceived?.call(data);
        }
      } else if (type == 'request_library') {
        onRequestLibraryExport?.call();
      }
    } catch (e) {
      debugPrint('[P2P Sync] Error processing message: $e');
    }
  }

  void sendLibraryData(Map<String, dynamic> libraryData) {
    if (!isConnected) return;
    final msg = jsonEncode({
      'type': 'library_sync',
      'data': libraryData,
      'timestamp': DateTime.now().millisecondsSinceEpoch,
    });
    _sendRawMessage(msg);
  }

  void requestLibrarySync() {
    if (!isConnected) return;
    final msg = jsonEncode({
      'type': 'request_library',
      'timestamp': DateTime.now().millisecondsSinceEpoch,
    });
    _sendRawMessage(msg);
  }

  // -------------------------------------------------------------
  // CLEANUP & DISCONNECT
  // -------------------------------------------------------------
  Future<void> disconnect() async {
    _clientSocket?.close();
    _clientSocket = null;
    for (final s in _connectedSockets) {
      try {
        s.close();
      } catch (_) {}
    }
    _connectedSockets.clear();
    _role = SyncRole.none;
    _currentPin = null;
    _sessionToken = null;
    _connectedPeerName = null;
    notifyListeners();
  }

  Future<void> stopAll() async {
    await disconnect();
    _beaconTimer?.cancel();
    _beaconTimer = null;
    _udpHostSocket?.close();
    _udpHostSocket = null;
    _udpClientSocket?.close();
    _udpClientSocket = null;
    await _httpServer?.close(force: true);
    _httpServer = null;
  }
}
