import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Win32 FFI typedefs
typedef _CreateFileWNative = IntPtr Function(
  Pointer<Utf16> lpFileName,
  Uint32 dwDesiredAccess,
  Uint32 dwShareMode,
  Pointer<Void> lpSecurityAttributes,
  Uint32 dwCreationDisposition,
  Uint32 dwFlagsAndAttributes,
  IntPtr hTemplateFile,
);
typedef _CreateFileWDart = int Function(
  Pointer<Utf16> lpFileName,
  int dwDesiredAccess,
  int dwShareMode,
  Pointer<Void> lpSecurityAttributes,
  int dwCreationDisposition,
  int dwFlagsAndAttributes,
  int hTemplateFile,
);

typedef _WriteFileNative = Int32 Function(
  IntPtr hFile,
  Pointer<Void> lpBuffer,
  Uint32 nNumberOfBytesToWrite,
  Pointer<Uint32> lpNumberOfBytesWritten,
  Pointer<Void> lpOverlapped,
);
typedef _WriteFileDart = int Function(
  int hFile,
  Pointer<Void> lpBuffer,
  int nNumberOfBytesToWrite,
  Pointer<Uint32> lpNumberOfBytesWritten,
  Pointer<Void> lpOverlapped,
);

typedef _CloseHandleNative = Int32 Function(IntPtr hObject);
typedef _CloseHandleDart = int Function(int hObject);

class DiscordRpcService extends ChangeNotifier {
  static final DiscordRpcService instance = DiscordRpcService._();
  DiscordRpcService._();

  static const String defaultAppId = '123456789012345678';
  static const String prefEnabledKey = 'discord_rpc_enabled';
  static const String prefAppIdKey = 'discord_rpc_app_id';

  bool _enabled = true;
  String _appId = defaultAppId;
  bool _connected = false;
  int _handle = -1;
  int _nonce = 0;

  bool get isSupported => Platform.isWindows;
  bool get isEnabled => _enabled;
  bool get isConnected => _connected;
  String get appId => _appId;

  // Win32 FFI handles
  DynamicLibrary? _kernel32;
  _CreateFileWDart? _createFileW;
  _WriteFileDart? _writeFile;
  _CloseHandleDart? _closeHandle;

  Future<void> init() async {
    if (!isSupported) return;

    final prefs = await SharedPreferences.getInstance();
    // Default to false so it does not probe pipes with dummy app ID unless enabled
    final hasUserConfigured = prefs.containsKey(prefEnabledKey);
    _enabled = hasUserConfigured ? (prefs.getBool(prefEnabledKey) ?? false) : false;
    _appId = prefs.getString(prefAppIdKey) ?? defaultAppId;

    _initFfi();

    if (_enabled && _appId != defaultAppId) {
      connect();
    }
  }

  void _initFfi() {
    try {
      _kernel32 = DynamicLibrary.open('kernel32.dll');
      _createFileW = _kernel32!.lookupFunction<_CreateFileWNative, _CreateFileWDart>('CreateFileW');
      _writeFile = _kernel32!.lookupFunction<_WriteFileNative, _WriteFileDart>('WriteFile');
      _closeHandle = _kernel32!.lookupFunction<_CloseHandleNative, _CloseHandleDart>('CloseHandle');
    } catch (e) {
      debugPrint('[DiscordRPC] Error loading kernel32: $e');
    }
  }

  Future<void> setEnabled(bool enabled) async {
    _enabled = enabled;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(prefEnabledKey, enabled);

    if (enabled) {
      connect();
    } else {
      disconnect();
    }
    notifyListeners();
  }

  Future<void> setAppId(String id) async {
    final cleanId = id.trim();
    if (cleanId.isEmpty) return;
    _appId = cleanId;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(prefAppIdKey, cleanId);

    if (_connected) {
      disconnect();
      if (_enabled) {
        connect();
      }
    }
    notifyListeners();
  }

  bool connect() {
    if (!isSupported || !_enabled || _connected || _createFileW == null) return false;

    // Search pipes \\.\pipe\discord-ipc-0 through 9
    for (int i = 0; i < 10; i++) {
      final pipeName = '\\\\.\\pipe\\discord-ipc-$i';
      final pPipeName = pipeName.toNativeUtf16();

      // GENERIC_READ (0x80000000) | GENERIC_WRITE (0x40000000) = 0xC0000000
      final handle = _createFileW!(
        pPipeName,
        0xC0000000,
        0,
        nullptr,
        3, // OPEN_EXISTING
        0,
        0,
      );
      malloc.free(pPipeName);

      if (handle != -1 && handle != 0) {
        _handle = handle;
        _connected = true;
        _sendHandshake();
        debugPrint('[DiscordRPC] Connected to pipe: $pipeName');
        notifyListeners();
        return true;
      }
    }

    _connected = false;
    notifyListeners();
    return false;
  }

  void _sendHandshake() {
    final payload = jsonEncode({
      'v': 1,
      'client_id': _appId,
    });
    _sendPacket(0, payload); // Opcode 0 = HANDSHAKE
  }

  void updateActivity({
    required String title,
    required String artist,
    required Duration position,
    required Duration duration,
    required bool isPlaying,
    String? artworkUrl,
  }) {
    if (!isSupported || !_enabled) return;
    if (!_connected && !connect()) return;

    _nonce++;
    final pid = pidInstance;

    final cleanTitle = title.trim().isEmpty ? 'Spohrdz' : title.trim();
    final cleanArtist = artist.trim().isEmpty ? 'Música' : artist.trim();

    final Map<String, dynamic> activity = {
      'type': 2, // 2 = Listening ("Escuchando" + music progress bar)
      'status_display_type': 2, // Show song title in status text
      'details': cleanTitle.length > 128 ? '${cleanTitle.substring(0, 125)}...' : cleanTitle,
      'state': cleanArtist.length > 128 ? '${cleanArtist.substring(0, 125)}...' : cleanArtist,
      'assets': {
        'large_image': (artworkUrl != null && artworkUrl.startsWith('http'))
            ? artworkUrl
            : 'spohrdz_logo',
        'large_text': '$cleanTitle · $cleanArtist',
        'small_image': isPlaying ? 'play' : 'pause',
        'small_text': isPlaying ? 'Reproduciendo en Spohrdz' : 'En pausa',
      },
    };

    if (isPlaying && duration.inSeconds > 0) {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final startMs = nowMs - position.inMilliseconds;
      final endMs = startMs + duration.inMilliseconds;
      activity['timestamps'] = {
        'start': (startMs / 1000).floor(),
        'end': (endMs / 1000).floor(),
      };
    }

    final frame = {
      'cmd': 'SET_ACTIVITY',
      'args': {
        'pid': pid,
        'activity': activity,
      },
      'nonce': _nonce.toString(),
    };

    _sendPacket(1, jsonEncode(frame)); // Opcode 1 = FRAME
  }

  void clearActivity() {
    if (!_connected) return;
    _nonce++;
    final frame = {
      'cmd': 'SET_ACTIVITY',
      'args': {
        'pid': pidInstance,
        'activity': null,
      },
      'nonce': _nonce.toString(),
    };
    _sendPacket(1, jsonEncode(frame));
  }

  void disconnect() {
    if (_connected && _handle != -1 && _closeHandle != null) {
      clearActivity();
      try {
        _closeHandle!(_handle);
      } catch (_) {}
      _handle = -1;
      _connected = false;
      notifyListeners();
    }
  }

  void _sendPacket(int opcode, String payload) {
    if (_handle == -1 || _writeFile == null) return;

    final bytes = utf8.encode(payload);
    final totalLength = 8 + bytes.length;
    final buffer = malloc<Uint8>(totalLength);

    final byteData = ByteData(8);
    byteData.setInt32(0, opcode, Endian.little);
    byteData.setInt32(4, bytes.length, Endian.little);

    for (int i = 0; i < 8; i++) {
      buffer[i] = byteData.getUint8(i);
    }
    for (int i = 0; i < bytes.length; i++) {
      buffer[8 + i] = bytes[i];
    }

    final bytesWritten = malloc<Uint32>();
    try {
      final success = _writeFile!(
        _handle,
        buffer.cast<Void>(),
        totalLength,
        bytesWritten,
        nullptr,
      );
      if (success == 0) {
        debugPrint('[DiscordRPC] WriteFile failed, pipe closed');
        _connected = false;
        _closeHandle?.call(_handle);
        _handle = -1;
        notifyListeners();
      }
    } catch (e) {
      debugPrint('[DiscordRPC] Error sending packet: $e');
      _connected = false;
      _handle = -1;
      notifyListeners();
    } finally {
      malloc.free(buffer);
      malloc.free(bytesWritten);
    }
  }

  int get pidInstance => pid;
}
