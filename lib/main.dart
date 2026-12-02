import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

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

  runApp(
    GlassPlayApp(
      settings: settingsController,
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
