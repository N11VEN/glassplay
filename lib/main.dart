import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';

import 'core/rust/rust_bridge.dart';
import 'core/services/platform_service.dart';
import 'core/services/player_engine.dart';
import 'core/theme/glass_theme.dart';
import 'ui/screens/home_screen.dart';
import 'ui/widgets/liquid_glass.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  PaintingBinding.instance.imageCache.maximumSize = 150;
  PaintingBinding.instance.imageCache.maximumSizeBytes = 80 << 20;
  MediaKit.ensureInitialized();

  final settingsController = SettingsController();
  await settingsController.load();
  final caps = await PlatformService.instance.getDeviceCapabilities();
  if (caps != null && settingsController.settings.autoCacheSizing) {
    final rec = computeRecommendedCache(caps);
    if (rec.ramBufferMb != settingsController.settings.ramBufferMb ||
        rec.diskCacheLimitMb != settingsController.settings.diskCacheLimitMb) {
      await settingsController.update(
        settingsController.settings.copyWith(
          ramBufferMb: rec.ramBufferMb,
          diskCacheLimitMb: rec.diskCacheLimitMb,
        ),
        syncRust: false,
      );
    }
  }
  await PlayerEngine.prepareShaders();
  final hardwareIsTv = caps?.isTv ?? await PlatformService.instance.isAndroidTv();

  int? httpPort;
  String? initError;
  try {
    final cacheDir = await getTemporaryDirectory();
    httpPort = await RustBridge.instance.init(
      '${cacheDir.path}/glassplay',
      policy: settingsController.settings.toCachePolicy(),
    );
    await RustBridge.instance
        .torrServerConfigure(settingsController.settings.torrServer);
    if (!hardwareIsTv) {
      await PlatformService.instance.requestNotificationPermission();
    }
    await PlatformService.instance.startTorrentService(
      title: 'GlassPlay',
      subtitle: 'Потоковый движок готов (127.0.0.1:$httpPort)',
    );
  } catch (e) {
    initError = e.toString();
    debugPrint('GlassPlay core init error: $e');
  }

  runApp(
    GlassPlayApp(
      settings: settingsController,
      httpPort: httpPort,
      initError: initError,
      hardwareIsTv: hardwareIsTv,
    ),
  );
}

class GlassPlayApp extends StatelessWidget {
  final SettingsController settings;
  final int? httpPort;
  final String? initError;
  final bool hardwareIsTv;

  const GlassPlayApp({
    super.key,
    required this.settings,
    this.httpPort,
    this.initError,
    this.hardwareIsTv = false,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: settings,
      builder: (context, _) {
        final s = settings.settings;
        LiquidGlassSurfaceStyle.activeTheme = s.designTheme;
        LiquidGlassSurfaceStyle.activeM3Accent = s.m3Accent;
        return MaterialApp(
          title: 'GlassPlay',
          debugShowCheckedModeBanner: false,
          theme: GlassColors.buildTheme(
            designTheme: s.designTheme,
            m3Accent: s.m3Accent,
          ),
          home: HomeScreen(
            settings: settings,
            httpPort: httpPort,
            initError: initError,
            hardwareIsTv: hardwareIsTv,
          ),
        );
      },
    );
  }
}
