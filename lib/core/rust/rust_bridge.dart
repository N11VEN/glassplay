import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'rust_models.dart';

typedef _InvokeNative = Pointer<Utf8> Function(Pointer<Utf8> reqPtr);
typedef _InvokeDart = Pointer<Utf8> Function(Pointer<Utf8> reqPtr);
typedef _FreeNative = Void Function(Pointer<Utf8> ptr);
typedef _FreeDart = void Function(Pointer<Utf8> ptr);

void _rustWorkerEntry(SendPort mainSendPort) {
  final lib = Platform.isAndroid
      ? DynamicLibrary.open('libglassplay_core.so')
      : DynamicLibrary.process();
  final invokeFn = lib.lookupFunction<_InvokeNative, _InvokeDart>(
    'glassplay_invoke',
  );
  final freeFn = lib.lookupFunction<_FreeNative, _FreeDart>(
    'glassplay_free_string',
  );

  final workerReceive = ReceivePort();
  mainSendPort.send(workerReceive.sendPort);

  workerReceive.listen((message) {
    if (message is! List || message.length != 2) return;
    final id = message[0] as int;
    final payloadJson = message[1] as String;

    final reqPtr = payloadJson.toNativeUtf8();
    try {
      final resPtr = invokeFn(reqPtr);
      try {
        mainSendPort.send([id, resPtr.toDartString()]);
      } finally {
        freeFn(resPtr);
      }
    } finally {
      malloc.free(reqPtr);
    }
  });
}

class RustBridge {
  RustBridge._();
  static final RustBridge instance = RustBridge._();

  int? _httpPort;
  int? get httpPort => _httpPort;

  SendPort? _workerPort;
  Completer<SendPort>? _workerInit;
  int _nextReqId = 1;
  final Map<int, Completer<String>> _pending = {};

  Future<SendPort> _ensureWorker() async {
    if (_workerPort != null) return _workerPort!;
    if (_workerInit != null) return _workerInit!.future;

    final initCompleter = Completer<SendPort>();
    _workerInit = initCompleter;

    final receivePort = ReceivePort();
    receivePort.listen((msg) {
      if (msg is SendPort) {
        _workerPort = msg;
        if (!initCompleter.isCompleted) {
          initCompleter.complete(msg);
        }
      } else if (msg is List && msg.length == 2) {
        final id = msg[0] as int;
        final raw = msg[1] as String;
        _pending.remove(id)?.complete(raw);
      }
    });

    await Isolate.spawn(_rustWorkerEntry, receivePort.sendPort);
    return initCompleter.future;
  }

  Future<dynamic> _call(String cmd, [Map<String, dynamic>? args]) async {
    final payload = jsonEncode({
      'cmd': cmd,
      'args': ?args,
    });
    final port = await _ensureWorker();
    final id = _nextReqId++;
    final completer = Completer<String>();
    _pending[id] = completer;
    port.send([id, payload]);

    final raw = await completer.future;
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    if (decoded['ok'] != true) {
      throw Exception(decoded['error'] ?? 'Unknown Rust core error');
    }
    return decoded['data'];
  }

  Future<int> init(
    String cacheDir, {
    CachePolicy policy = const CachePolicy(),
  }) async {
    final data = await _call('Init', {
      'cache_dir': cacheDir,
      'policy': policy.toJson(),
    }) as Map<String, dynamic>;
    _httpPort = data['http_port'] as int;
    return _httpPort!;
  }

  Future<TorrentInfo> addMagnet(String uri) async {
    final data = await _call('AddMagnet', {'uri': uri}) as Map<String, dynamic>;
    return TorrentInfo.fromJson(data);
  }

  Future<TorrentInfo> addTorrentBytes(Uint8List bytes) async {
    final data = await _call('AddTorrentBytes', {
      'bytes_b64': base64Encode(bytes),
    }) as Map<String, dynamic>;
    return TorrentInfo.fromJson(data);
  }

  Future<List<TorrentInfo>> listTorrents() async {
    final data = await _call('ListTorrents') as List<dynamic>;
    return data
        .map((e) => TorrentInfo.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<TorrentInfo?> getTorrent(int id) async {
    final data = await _call('GetTorrent', {'id': id});
    if (data == null) return null;
    return TorrentInfo.fromJson(data as Map<String, dynamic>);
  }

  Future<void> removeTorrent(int id, {bool deleteFiles = false}) async {
    await _call('RemoveTorrent', {
      'id': id,
      'delete_files': deleteFiles,
    });
  }

  Future<String> getStreamUrl(int torrentId, int fileIdx) async {
    final data = await _call('GetStreamUrl', {
      'torrent_id': torrentId,
      'file_idx': fileIdx,
    }) as Map<String, dynamic>;
    return data['url'] as String;
  }

  Future<void> prebufferFile(
    int torrentId,
    int fileIdx, {
    int headMb = 16,
    int tailMb = 2,
  }) async {
    await _call('PrebufferFile', {
      'torrent_id': torrentId,
      'file_idx': fileIdx,
      'head_mb': headMb,
      'tail_mb': tailMb,
    });
  }

  Future<void> setKeepOffline(String infoHash, bool keep) async {
    await _call('SetKeepOffline', {
      'info_hash': infoHash,
      'keep': keep,
    });
  }

  Future<int> updateCachePolicy(CachePolicy policy) async {
    final data = await _call('UpdateCachePolicy', {
      'policy': policy.toJson(),
    }) as Map<String, dynamic>;
    return data['freed_bytes'] as int? ?? 0;
  }

  Future<CacheStats> getCacheStats() async {
    final data = await _call('GetCacheStats') as Map<String, dynamic>;
    return CacheStats.fromJson(data);
  }

  Future<int> clearCache() async {
    final data = await _call('ClearCache') as Map<String, dynamic>;
    return data['freed_bytes'] as int? ?? 0;
  }

  Future<void> torrServerConfigure(TorrServerConfig config) async {
    await _call('TorrServerConfigure', {'config': config.toJson()});
  }

  Future<String> torrServerPing() async {
    final data = await _call('TorrServerPing') as Map<String, dynamic>;
    return data['echo'] as String? ?? 'ok';
  }

  Future<List<TorrServerTorrent>> torrServerList() async {
    final data = await _call('TorrServerList') as List<dynamic>;
    return data
        .map((e) => TorrServerTorrent.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<String> torrServerAdd(String link, {String? title}) async {
    final data = await _call('TorrServerAdd', {
      'link': link,
      'title': ?title,
    }) as Map<String, dynamic>;
    return data['hash'] as String? ?? '';
  }

  Future<String> torrServerStreamUrl(
    String hash,
    int fileId,
    String filename,
  ) async {
    final data = await _call('TorrServerStreamUrl', {
      'hash': hash,
      'file_id': fileId,
      'filename': filename,
    }) as Map<String, dynamic>;
    return data['url'] as String;
  }
}
