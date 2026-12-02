import 'package:flutter/services.dart';

class PlatformService {
  PlatformService._();
  static final PlatformService instance = PlatformService._();

  static const _method = MethodChannel('com.glassplay/platform');
  static const _events = EventChannel('com.glassplay/intents');

  Stream<String> get intentUriStream => _events
      .receiveBroadcastStream()
      .where((event) => event is String && event.isNotEmpty)
      .cast<String>();

  Future<String?> getInitialIntent() async {
    return _method.invokeMethod<String>('getInitialIntent');
  }

  Future<Uint8List?> readContentUriBytes(String uri) async {
    return _method.invokeMethod<Uint8List>('readContentUriBytes', {'uri': uri});
  }

  Future<void> startTorrentService({
    String title = 'GlassPlay',
    String subtitle = 'Торрент-движок активен',
  }) async {
    await _method.invokeMethod('startTorrentService', {
      'title': title,
      'subtitle': subtitle,
    });
  }

  Future<void> updateTorrentService({
    required String title,
    required String subtitle,
  }) async {
    await _method.invokeMethod('updateTorrentService', {
      'title': title,
      'subtitle': subtitle,
    });
  }

  Future<void> stopTorrentService() async {
    await _method.invokeMethod('stopTorrentService');
  }

  Future<void> requestNotificationPermission() async {
    await _method.invokeMethod('requestNotificationPermission');
  }

  bool? _cachedIsTv;

  Future<bool> isAndroidTv() async {
    if (_cachedIsTv != null) return _cachedIsTv!;
    try {
      final res = await _method.invokeMethod<bool>('isAndroidTv');
      _cachedIsTv = res ?? false;
    } catch (_) {
      _cachedIsTv = false;
    }
    return _cachedIsTv!;
  }

  Future<bool> launchTorrServeApp() async {
    try {
      final res = await _method.invokeMethod<bool>('launchTorrServeApp');
      return res ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<double?> setPreferredRefreshRate(double fps) async {
    try {
      return await _method.invokeMethod<double>(
        'setPreferredRefreshRate',
        {'fps': fps},
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> setImmersiveMode(bool enabled) async {
    await _method.invokeMethod('setImmersiveMode', {'enabled': enabled});
  }

  Future<void> setScreenBrightness(double value) async {
    await _method.invokeMethod('setScreenBrightness', {'value': value});
  }

  Future<double> getScreenBrightness() async {
    final val = await _method.invokeMethod<double>('getScreenBrightness');
    return val ?? 0.5;
  }

  Future<({String versionName, int versionCode})> getAppVersion() async {
    try {
      final res =
          await _method.invokeMapMethod<String, dynamic>('getAppVersion');
      final name = res?['versionName']?.toString() ?? '1.0.0';
      final code = (res?['versionCode'] as num?)?.toInt() ?? 1;
      return (versionName: name, versionCode: code);
    } catch (_) {
      return (versionName: '1.0.0', versionCode: 1);
    }
  }

  Future<bool> canInstallPackages() async {
    try {
      return await _method.invokeMethod<bool>('canInstallPackages') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> openInstallPermissionSettings() async {
    try {
      await _method.invokeMethod('openInstallPermissionSettings');
    } catch (_) {}
  }

  Future<String> installApk(String filePath) async {
    final res = await _method.invokeMethod<String>(
      'installApk',
      {'path': filePath},
    );
    return res ?? 'OK';
  }
}
