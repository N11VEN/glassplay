import 'package:flutter/services.dart';

class DeviceCapabilities {
  final int totalRamMb;
  final int availRamMb;
  final bool isLowRam;
  final int totalStorageMb;
  final int freeStorageMb;
  final bool isTv;

  const DeviceCapabilities({
    required this.totalRamMb,
    required this.availRamMb,
    required this.isLowRam,
    required this.totalStorageMb,
    required this.freeStorageMb,
    required this.isTv,
  });
}

class DeviceCacheRecommendation {
  final int ramBufferMb;
  final int diskCacheLimitMb;
  final String summary;

  const DeviceCacheRecommendation({
    required this.ramBufferMb,
    required this.diskCacheLimitMb,
    required this.summary,
  });
}

DeviceCacheRecommendation computeRecommendedCache(DeviceCapabilities caps) {
  int ram;
  if (caps.isLowRam || caps.totalRamMb <= 2048) {
    ram = 32;
  } else if (caps.totalRamMb <= 3500) {
    ram = 64;
  } else if (caps.totalRamMb <= 5500) {
    ram = caps.isTv ? 64 : 96;
  } else if (caps.totalRamMb <= 7500) {
    ram = 128;
  } else if (caps.totalRamMb <= 10500) {
    ram = 192;
  } else {
    ram = 256;
  }

  if (caps.availRamMb > 0) {
    final safeMax = (caps.availRamMb ~/ 4).clamp(32, 512);
    if (ram > safeMax) ram = safeMax;
  }
  ram = ram.clamp(32, 512);

  int disk;
  if (caps.freeStorageMb < 2048) {
    disk = 512;
  } else if (caps.freeStorageMb < 6144) {
    disk = 1024;
  } else if (caps.freeStorageMb < 16384) {
    disk = 2048;
  } else if (caps.freeStorageMb < 40960) {
    disk = 4096;
  } else if (caps.freeStorageMb < 102400) {
    disk = 6144;
  } else {
    disk = 8192;
  }
  if (caps.isTv && caps.freeStorageMb < 8192 && disk > 1024) {
    disk = 1024;
  }

  final ramGb = (caps.totalRamMb / 1024).toStringAsFixed(1);
  final freeGb = (caps.freeStorageMb / 1024).toStringAsFixed(1);
  final prefix = caps.isTv ? 'ТВ • ' : '';
  return DeviceCacheRecommendation(
    ramBufferMb: ram,
    diskCacheLimitMb: disk,
    summary: '${prefix}RAM $ramGb ГБ • свободно $freeGb ГБ',
  );
}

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

  DeviceCapabilities? _cachedCapabilities;
  DeviceCapabilities? get cachedCapabilities => _cachedCapabilities;

  Future<DeviceCapabilities?> getDeviceCapabilities({
    bool forceRefresh = false,
  }) async {
    if (!forceRefresh && _cachedCapabilities != null) {
      return _cachedCapabilities;
    }
    try {
      final res = await _method
          .invokeMapMethod<String, dynamic>('getDeviceCapabilities');
      if (res == null) return null;
      _cachedCapabilities = DeviceCapabilities(
        totalRamMb: (res['totalRamMb'] as num?)?.toInt() ?? 4096,
        availRamMb: (res['availRamMb'] as num?)?.toInt() ?? 2048,
        isLowRam: res['isLowRam'] as bool? ?? false,
        totalStorageMb: (res['totalStorageMb'] as num?)?.toInt() ?? 32768,
        freeStorageMb: (res['freeStorageMb'] as num?)?.toInt() ?? 8192,
        isTv: res['isTv'] as bool? ?? false,
      );
      return _cachedCapabilities;
    } catch (_) {
      return null;
    }
  }
}
