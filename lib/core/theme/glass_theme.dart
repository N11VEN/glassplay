import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../rust/rust_bridge.dart';
import '../rust/rust_models.dart';
import '../services/stremio_service.dart';

enum AppDesignTheme {
  liquidGlass('Liquid Glass', 'Полупрозрачное стекло, блики и глубина'),
  material3('Material 3', 'Expressive Material You без тяжёлого размытия');

  final String label;
  final String description;
  const AppDesignTheme(this.label, this.description);

  static AppDesignTheme fromKey(String? key) {
    return AppDesignTheme.values.firstWhere(
      (e) => e.name == key,
      orElse: () => AppDesignTheme.liquidGlass,
    );
  }
}

enum M3AccentPreset {
  ocean('Океан', Color(0xFF4FD8EB)),
  amethyst('Аметист', Color(0xFFD0BCFF)),
  emerald('Изумруд', Color(0xFF6DD58C)),
  sunset('Закат', Color(0xFFFFB59D));

  final String label;
  final Color seed;
  const M3AccentPreset(this.label, this.seed);

  static M3AccentPreset fromKey(String? key) {
    return M3AccentPreset.values.firstWhere(
      (e) => e.name == key,
      orElse: () => M3AccentPreset.ocean,
    );
  }
}

enum GlassQualityMode {
  full('Full Glass', 'Шейдер преломления и глубокое размытие'),
  light('Лёгкий', 'Облегчённое размытие для высокой плавности'),
  oled('Pure OLED', 'Без размытия, чисто чёрный контраст для HDR');

  final String label;
  final String description;
  const GlassQualityMode(this.label, this.description);

  static GlassQualityMode fromKey(String? key) {
    return GlassQualityMode.values.firstWhere(
      (e) => e.name == key,
      orElse: () => GlassQualityMode.full,
    );
  }
}

enum UiFormFactor {
  auto('Авто'),
  phone('Телефон'),
  tv('ТВ');

  final String label;
  const UiFormFactor(this.label);

  static UiFormFactor fromKey(String? key) {
    return UiFormFactor.values.firstWhere(
      (e) => e.name == key,
      orElse: () => UiFormFactor.auto,
    );
  }
}

enum UpscalerMode {
  off('Выкл'),
  cinemaCas('Кино HD→4K (CAS)'),
  cinemaMax('Кино Макс (Lanczos+CAS)'),
  anime4k('Аниме 4K (2×+CAS)');

  final String label;
  const UpscalerMode(this.label);

  static UpscalerMode fromKey(String? key) {
    return UpscalerMode.values.firstWhere(
      (e) => e.name == key,
      orElse: () => UpscalerMode.off,
    );
  }
}

class GlassColors {
  static const obsidian = Color(0xFF05070B);
  static const deepSurface = Color(0xFF0B0E14);
  static const cyanAccent = Color(0xFF5CE1FF);
  static const cobaltAccent = Color(0xFF3E7BFA);
  static const violetAccent = Color(0xFF9E7BFF);
  static const emerald = Color(0xFF42E695);
  static const amber = Color(0xFFFFC15E);
  static const coral = Color(0xFFFF6B7D);
  static const textPrimary = Color(0xFFF5F8FF);
  static const textSecondary = Color(0xFFA6B4CC);
  static const textMuted = Color(0xFF6B778E);

  static ThemeData buildTheme({
    AppDesignTheme designTheme = AppDesignTheme.liquidGlass,
    M3AccentPreset m3Accent = M3AccentPreset.ocean,
  }) {
    if (designTheme == AppDesignTheme.material3) {
      final scheme = ColorScheme.fromSeed(
        seedColor: m3Accent.seed,
        brightness: Brightness.dark,
        surface: const Color(0xFF10131A),
      );
      return ThemeData(
        brightness: Brightness.dark,
        useMaterial3: true,
        colorScheme: scheme,
        scaffoldBackgroundColor: const Color(0xFF0C0F14),
        cardTheme: CardThemeData(
          color: scheme.surfaceContainerHigh,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
        ),
        chipTheme: ChipThemeData(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      );
    }

    return ThemeData(
      brightness: Brightness.dark,
      useMaterial3: true,
      scaffoldBackgroundColor: obsidian,
      colorScheme: const ColorScheme.dark(
        primary: cyanAccent,
        secondary: violetAccent,
        surface: deepSurface,
        onPrimary: obsidian,
        onSurface: textPrimary,
      ),
      fontFamily: 'Roboto',
      textTheme: const TextTheme(
        headlineMedium: TextStyle(
          fontSize: 24,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.5,
          color: textPrimary,
        ),
        titleLarge: TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w600,
          color: textPrimary,
        ),
        titleMedium: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w600,
          color: textPrimary,
        ),
        bodyMedium: TextStyle(
          fontSize: 13.5,
          color: textSecondary,
        ),
        labelSmall: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.3,
          color: textSecondary,
        ),
      ),
    );
  }
}

class AppSettings {
  final AppDesignTheme designTheme;
  final M3AccentPreset m3Accent;
  final GlassQualityMode glassMode;
  final UiFormFactor uiFormFactor;
  final int ramBufferMb;
  final int diskCacheLimitMb;
  final bool autoCacheSizing;
  final bool autoClearOnExit;
  final String hwdecMode;
  final bool nightModeDefault;
  final bool autoFrameRate;
  final UpscalerMode upscalerMode;
  final double hudOpacity;
  final int hudAutoHideSec;
  final int doubleTapSeekSec;
  final double subtitleScale;
  final bool useExternalTorrServerForCatalog;
  final bool jacRedEnabled;
  final String jacRedUrl;
  final String jacRedApiKey;
  final bool autoCheckUpdates;
  final String updateRepo;
  final TorrServerConfig torrServer;
  final List<StremioAddon> addons;

  const AppSettings({
    this.designTheme = AppDesignTheme.liquidGlass,
    this.m3Accent = M3AccentPreset.ocean,
    this.glassMode = GlassQualityMode.full,
    this.uiFormFactor = UiFormFactor.auto,
    this.ramBufferMb = 128,
    this.diskCacheLimitMb = 4096,
    this.autoCacheSizing = true,
    this.autoClearOnExit = false,
    this.hwdecMode = 'mediacodec-copy',
    this.nightModeDefault = false,
    this.autoFrameRate = true,
    this.upscalerMode = UpscalerMode.off,
    this.hudOpacity = 0.78,
    this.hudAutoHideSec = 3,
    this.doubleTapSeekSec = 10,
    this.subtitleScale = 1.0,
    this.useExternalTorrServerForCatalog = false,
    this.jacRedEnabled = true,
    this.jacRedUrl = 'https://jr.maxvol.pro',
    this.jacRedApiKey = '',
    this.autoCheckUpdates = true,
    this.updateRepo = 'N11VEN/glassplay',
    this.torrServer = const TorrServerConfig(),
    this.addons = const [
      StremioService.tmdbRuAddon,
      StremioService.cinemetaAddon,
    ],
  });

  bool resolveIsTv(BuildContext context, bool hardwareIsTv) {
    switch (uiFormFactor) {
      case UiFormFactor.tv:
        return true;
      case UiFormFactor.phone:
        return false;
      case UiFormFactor.auto:
        if (hardwareIsTv) return true;
        final sz = MediaQuery.of(context).size;
        return sz.width >= 900 && sz.aspectRatio > 1.35;
    }
  }

  CachePolicy toCachePolicy() => CachePolicy(
        ramBufferMb: ramBufferMb,
        diskCacheLimitMb: diskCacheLimitMb,
        autoClearOnExit: autoClearOnExit,
      );

  AppSettings copyWith({
    AppDesignTheme? designTheme,
    M3AccentPreset? m3Accent,
    GlassQualityMode? glassMode,
    UiFormFactor? uiFormFactor,
    int? ramBufferMb,
    int? diskCacheLimitMb,
    bool? autoCacheSizing,
    bool? autoClearOnExit,
    String? hwdecMode,
    bool? nightModeDefault,
    bool? autoFrameRate,
    UpscalerMode? upscalerMode,
    double? hudOpacity,
    int? hudAutoHideSec,
    int? doubleTapSeekSec,
    double? subtitleScale,
    bool? useExternalTorrServerForCatalog,
    bool? jacRedEnabled,
    String? jacRedUrl,
    String? jacRedApiKey,
    bool? autoCheckUpdates,
    String? updateRepo,
    TorrServerConfig? torrServer,
    List<StremioAddon>? addons,
  }) {
    return AppSettings(
      designTheme: designTheme ?? this.designTheme,
      m3Accent: m3Accent ?? this.m3Accent,
      glassMode: glassMode ?? this.glassMode,
      uiFormFactor: uiFormFactor ?? this.uiFormFactor,
      ramBufferMb: ramBufferMb ?? this.ramBufferMb,
      diskCacheLimitMb: diskCacheLimitMb ?? this.diskCacheLimitMb,
      autoCacheSizing: autoCacheSizing ?? this.autoCacheSizing,
      autoClearOnExit: autoClearOnExit ?? this.autoClearOnExit,
      hwdecMode: hwdecMode ?? this.hwdecMode,
      nightModeDefault: nightModeDefault ?? this.nightModeDefault,
      autoFrameRate: autoFrameRate ?? this.autoFrameRate,
      upscalerMode: upscalerMode ?? this.upscalerMode,
      hudOpacity: hudOpacity ?? this.hudOpacity,
      hudAutoHideSec: hudAutoHideSec ?? this.hudAutoHideSec,
      doubleTapSeekSec: doubleTapSeekSec ?? this.doubleTapSeekSec,
      subtitleScale: subtitleScale ?? this.subtitleScale,
      useExternalTorrServerForCatalog:
          useExternalTorrServerForCatalog ?? this.useExternalTorrServerForCatalog,
      jacRedEnabled: jacRedEnabled ?? this.jacRedEnabled,
      jacRedUrl: jacRedUrl ?? this.jacRedUrl,
      jacRedApiKey: jacRedApiKey ?? this.jacRedApiKey,
      autoCheckUpdates: autoCheckUpdates ?? this.autoCheckUpdates,
      updateRepo: updateRepo ?? this.updateRepo,
      torrServer: torrServer ?? this.torrServer,
      addons: addons ?? this.addons,
    );
  }

  Map<String, dynamic> toJson() => {
        'design_theme': designTheme.name,
        'm3_accent': m3Accent.name,
        'glass_mode': glassMode.name,
        'ui_form_factor': uiFormFactor.name,
        'ram_buffer_mb': ramBufferMb,
        'disk_cache_limit_mb': diskCacheLimitMb,
        'auto_cache_sizing': autoCacheSizing,
        'auto_clear_on_exit': autoClearOnExit,
        'hwdec_mode': hwdecMode,
        'night_mode_default': nightModeDefault,
        'auto_frame_rate': autoFrameRate,
        'upscaler_mode': upscalerMode.name,
        'hud_opacity': hudOpacity,
        'hud_auto_hide_sec': hudAutoHideSec,
        'double_tap_seek_sec': doubleTapSeekSec,
        'subtitle_scale': subtitleScale,
        'use_external_torrserver_catalog': useExternalTorrServerForCatalog,
        'jacred_enabled': jacRedEnabled,
        'jacred_url': jacRedUrl,
        'jacred_api_key': jacRedApiKey,
        'auto_check_updates': autoCheckUpdates,
        'update_repo': updateRepo,
        'torrserver': torrServer.toJson(),
        'addons': addons.map((a) => a.toJson()).toList(),
      };

  factory AppSettings.fromJson(Map<String, dynamic> json) {
    final ts = json['torrserver'] as Map<String, dynamic>?;
    final rawAddons = json['addons'] as List<dynamic>?;
    var parsedAddons = rawAddons == null || rawAddons.isEmpty
        ? <StremioAddon>[
            StremioService.tmdbRuAddon,
            StremioService.cinemetaAddon,
          ]
        : rawAddons
            .map((e) => StremioAddon.fromJson(e as Map<String, dynamic>))
            .toList();
    if (!parsedAddons.any((a) => a.id == StremioService.tmdbRuAddon.id)) {
      parsedAddons = [StremioService.tmdbRuAddon, ...parsedAddons];
    }
    return AppSettings(
      designTheme: AppDesignTheme.fromKey(json['design_theme'] as String?),
      m3Accent: M3AccentPreset.fromKey(json['m3_accent'] as String?),
      glassMode: GlassQualityMode.fromKey(json['glass_mode'] as String?),
      uiFormFactor: UiFormFactor.fromKey(json['ui_form_factor'] as String?),
      ramBufferMb: json['ram_buffer_mb'] as int? ?? 128,
      diskCacheLimitMb: json['disk_cache_limit_mb'] as int? ?? 4096,
      autoCacheSizing: json['auto_cache_sizing'] as bool? ?? true,
      autoClearOnExit: json['auto_clear_on_exit'] as bool? ?? false,
      hwdecMode: json['hwdec_mode'] as String? ?? 'mediacodec-copy',
      nightModeDefault: json['night_mode_default'] as bool? ?? false,
      autoFrameRate: json['auto_frame_rate'] as bool? ?? true,
      upscalerMode: UpscalerMode.fromKey(json['upscaler_mode'] as String?),
      hudOpacity: (json['hud_opacity'] as num?)?.toDouble() ?? 0.78,
      hudAutoHideSec: json['hud_auto_hide_sec'] as int? ?? 3,
      doubleTapSeekSec: json['double_tap_seek_sec'] as int? ?? 10,
      subtitleScale: (json['subtitle_scale'] as num?)?.toDouble() ?? 1.0,
      useExternalTorrServerForCatalog:
          json['use_external_torrserver_catalog'] as bool? ?? false,
      jacRedEnabled: json['jacred_enabled'] as bool? ?? true,
      jacRedUrl: json['jacred_url'] as String? ?? 'https://jr.maxvol.pro',
      jacRedApiKey: json['jacred_api_key'] as String? ?? '',
      autoCheckUpdates: json['auto_check_updates'] as bool? ?? true,
      updateRepo: json['update_repo'] as String? ?? 'N11VEN/glassplay',
      torrServer: ts == null
          ? const TorrServerConfig()
          : TorrServerConfig(
              enabled: ts['enabled'] as bool? ?? false,
              baseUrl: ts['base_url'] as String? ?? '',
              username: ts['username'] as String?,
              password: ts['password'] as String?,
            ),
      addons: parsedAddons,
    );
  }
}

class SettingsController extends ChangeNotifier {
  static const _prefsKey = 'glassplay_settings_v1';

  AppSettings _settings = const AppSettings();
  AppSettings get settings => _settings;

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw != null && raw.isNotEmpty) {
        _settings = AppSettings.fromJson(
          jsonDecode(raw) as Map<String, dynamic>,
        );
      }
    } catch (_) {}
    notifyListeners();
  }

  Future<void> update(AppSettings next, {bool syncRust = true}) async {
    _settings = next;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey, jsonEncode(next.toJson()));
    } catch (_) {}

    if (syncRust && RustBridge.instance.httpPort != null) {
      try {
        await RustBridge.instance.updateCachePolicy(next.toCachePolicy());
        await RustBridge.instance.torrServerConfigure(next.torrServer);
      } catch (_) {}
    }
  }
}
