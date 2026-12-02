import 'package:flutter/material.dart';

import '../../core/rust/rust_bridge.dart';
import '../../core/rust/rust_models.dart';
import '../../core/services/jacred_service.dart';
import '../../core/services/ota_update_service.dart';
import '../../core/services/platform_service.dart';
import '../../core/services/stremio_service.dart';
import '../../core/theme/glass_theme.dart';
import '../widgets/liquid_glass.dart';
import '../widgets/ota_update_dialog.dart';

class SettingsScreen extends StatefulWidget {
  final SettingsController controller;
  final CacheStats? cacheStats;
  final VoidCallback onCacheCleared;

  const SettingsScreen({
    super.key,
    required this.controller,
    this.cacheStats,
    required this.onCacheCleared,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late TextEditingController _tsUrlCtrl;
  late TextEditingController _tsUserCtrl;
  late TextEditingController _tsPassCtrl;
  late TextEditingController _jacRedUrlCtrl;
  late TextEditingController _jacRedKeyCtrl;
  late TextEditingController _updateRepoCtrl;
  String? _pingResult;
  bool _pingBusy = false;
  String? _jacRedStatus;
  bool _jacRedBusy = false;
  String _appVersionText = '...';
  String? _updateStatus;
  bool _updateBusy = false;
  DeviceCapabilities? _caps;

  @override
  void initState() {
    super.initState();
    final ts = widget.controller.settings.torrServer;
    _tsUrlCtrl = TextEditingController(text: ts.baseUrl);
    _tsUserCtrl = TextEditingController(text: ts.username ?? '');
    _tsPassCtrl = TextEditingController(text: ts.password ?? '');
    _jacRedUrlCtrl =
        TextEditingController(text: widget.controller.settings.jacRedUrl);
    _jacRedKeyCtrl =
        TextEditingController(text: widget.controller.settings.jacRedApiKey);
    _updateRepoCtrl =
        TextEditingController(text: widget.controller.settings.updateRepo);
    _caps = PlatformService.instance.cachedCapabilities;
    _loadAppVersion();
    _loadCaps();
  }

  Future<void> _loadCaps() async {
    final c = await PlatformService.instance.getDeviceCapabilities();
    if (mounted && c != null) setState(() => _caps = c);
  }

  Future<void> _loadAppVersion() async {
    final v = await PlatformService.instance.getAppVersion();
    if (mounted) {
      setState(() => _appVersionText = 'v${v.versionName} (build ${v.versionCode})');
    }
  }

  @override
  void dispose() {
    _tsUrlCtrl.dispose();
    _tsUserCtrl.dispose();
    _tsPassCtrl.dispose();
    _jacRedUrlCtrl.dispose();
    _jacRedKeyCtrl.dispose();
    _updateRepoCtrl.dispose();
    super.dispose();
  }

  Future<void> _saveAndPingTorrServer() async {
    final s = widget.controller.settings;
    final nextTs = TorrServerConfig(
      enabled: s.torrServer.enabled,
      baseUrl: _tsUrlCtrl.text.trim(),
      username: _tsUserCtrl.text.trim().isEmpty ? null : _tsUserCtrl.text.trim(),
      password: _tsPassCtrl.text.isEmpty ? null : _tsPassCtrl.text,
    );
    await widget.controller.update(s.copyWith(torrServer: nextTs));

    setState(() {
      _pingBusy = true;
      _pingResult = null;
    });
    try {
      final echo = await RustBridge.instance.torrServerPing();
      if (mounted) setState(() => _pingResult = 'OK: $echo');
    } catch (e) {
      if (mounted) setState(() => _pingResult = 'Ошибка: $e');
    } finally {
      if (mounted) setState(() => _pingBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.controller.settings;
    final mode = s.glassMode;
    final stats = widget.cacheStats;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 110),
      children: [
        const Text(
          'Настройки',
          style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 16),

        // Design Theme
        _SectionTitle('Тема и интерфейс'),
        LiquidGlassContainer(
          mode: mode,
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  for (final dt in AppDesignTheme.values) ...[
                    Expanded(
                      child: GestureDetector(
                        onTap: () => widget.controller
                            .update(s.copyWith(designTheme: dt)),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            color: s.designTheme == dt
                                ? GlassColors.cyanAccent.withValues(alpha: 0.20)
                                : Colors.white.withValues(alpha: 0.05),
                            border: Border.all(
                              color: s.designTheme == dt
                                  ? GlassColors.cyanAccent
                                  : Colors.white.withValues(alpha: 0.12),
                            ),
                          ),
                          child: Center(
                            child: Text(
                              dt.label,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: s.designTheme == dt
                                    ? GlassColors.cyanAccent
                                    : Colors.white,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (dt != AppDesignTheme.values.last)
                      const SizedBox(width: 8),
                  ],
                ],
              ),
              const SizedBox(height: 8),
              Text(
                s.designTheme.description,
                style: const TextStyle(
                    fontSize: 12, color: GlassColors.textSecondary),
              ),
              if (s.designTheme == AppDesignTheme.material3) ...[
                const SizedBox(height: 10),
                const Text('Акцент Material 3',
                    style: TextStyle(
                        fontSize: 12, color: GlassColors.textSecondary)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final acc in M3AccentPreset.values)
                      ChoiceChip(
                        avatar: CircleAvatar(
                          backgroundColor: acc.seed,
                          radius: 7,
                        ),
                        label: Text(acc.label),
                        selected: s.m3Accent == acc,
                        onSelected: (_) => widget.controller
                            .update(s.copyWith(m3Accent: acc)),
                      ),
                  ],
                ),
              ] else ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    for (final m in GlassQualityMode.values) ...[
                    Expanded(
                      child: GestureDetector(
                        onTap: () =>
                            widget.controller.update(s.copyWith(glassMode: m)),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            color: s.glassMode == m
                                ? GlassColors.cyanAccent.withValues(alpha: 0.20)
                                : Colors.white.withValues(alpha: 0.05),
                            border: Border.all(
                              color: s.glassMode == m
                                  ? GlassColors.cyanAccent
                                  : Colors.white.withValues(alpha: 0.12),
                            ),
                          ),
                          child: Center(
                            child: Text(
                              m.label,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: s.glassMode == m
                                    ? GlassColors.cyanAccent
                                    : Colors.white,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (m != GlassQualityMode.values.last)
                      const SizedBox(width: 8),
                  ],
                ],
              ),
              const SizedBox(height: 10),
              Text(
                s.glassMode.description,
                style: const TextStyle(
                    fontSize: 12, color: GlassColors.textSecondary),
              ),
              ],
              const SizedBox(height: 14),
              const Text(
                'Режим интерфейса (Авто определяет Android TV)',
                style: TextStyle(fontSize: 12.5, color: GlassColors.textSecondary),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  for (final ff in UiFormFactor.values) ...[
                    Expanded(
                      child: GestureDetector(
                        onTap: () => widget.controller
                            .update(s.copyWith(uiFormFactor: ff)),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 9),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            color: s.uiFormFactor == ff
                                ? GlassColors.violetAccent.withValues(alpha: 0.22)
                                : Colors.white.withValues(alpha: 0.05),
                            border: Border.all(
                              color: s.uiFormFactor == ff
                                  ? GlassColors.violetAccent
                                  : Colors.white.withValues(alpha: 0.12),
                            ),
                          ),
                          child: Center(
                            child: Text(
                              ff.label,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: s.uiFormFactor == ff
                                    ? GlassColors.violetAccent
                                    : Colors.white,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (ff != UiFormFactor.values.last)
                      const SizedBox(width: 8),
                  ],
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),

        // Cache & UFS protection
        _SectionTitle('Кэш и защита памяти'),
        LiquidGlassContainer(
          mode: mode,
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Автоподбор по устройству'),
                subtitle: Text(
                  _caps != null
                      ? '${computeRecommendedCache(_caps!).summary}\n'
                          'Рекомендация: RAM ${computeRecommendedCache(_caps!).ramBufferMb} МБ • '
                          'Диск ${(computeRecommendedCache(_caps!).diskCacheLimitMb / 1024).toStringAsFixed(1)} ГБ'
                      : 'Подбирает RAM-буфер и дисковый кэш под железо',
                  style: const TextStyle(fontSize: 12),
                ),
                value: s.autoCacheSizing,
                activeThumbColor: GlassColors.cyanAccent,
                onChanged: (v) async {
                  if (!v) {
                    await widget.controller
                        .update(s.copyWith(autoCacheSizing: false));
                    return;
                  }
                  final caps = await PlatformService.instance
                      .getDeviceCapabilities(forceRefresh: true);
                  if (caps != null) {
                    if (mounted) setState(() => _caps = caps);
                    final rec = computeRecommendedCache(caps);
                    await widget.controller.update(
                      s.copyWith(
                        autoCacheSizing: true,
                        ramBufferMb: rec.ramBufferMb,
                        diskCacheLimitMb: rec.diskCacheLimitMb,
                      ),
                    );
                  } else {
                    await widget.controller
                        .update(s.copyWith(autoCacheSizing: true));
                  }
                },
              ),
              if (stats != null) ...[
                Text(
                  'RAM: ${(stats.ramUsedBytes / (1024 * 1024)).toStringAsFixed(1)} / '
                  '${(stats.ramLimitBytes / (1024 * 1024)).toStringAsFixed(0)} МБ  •  '
                  'Диск: ${(stats.diskCacheBytes / (1024 * 1024)).toStringAsFixed(1)} МБ  •  '
                  'Офлайн: ${(stats.offlineBytes / (1024 * 1024)).toStringAsFixed(1)} МБ',
                  style: const TextStyle(
                      fontSize: 12, color: GlassColors.cyanAccent),
                ),
                const SizedBox(height: 12),
              ],
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('RAM-буфер чтения'),
                  Text('${s.ramBufferMb} МБ',
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                ],
              ),
              Slider(
                min: 32,
                max: 512,
                divisions: 15,
                value: s.ramBufferMb.toDouble().clamp(32, 512),
                activeColor: GlassColors.cyanAccent,
                onChanged: (v) => widget.controller.update(
                  s.copyWith(
                    autoCacheSizing: false,
                    ramBufferMb: v.round(),
                  ),
                ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Лимит дискового кэша'),
                  Text(
                    s.diskCacheLimitMb >= 1024
                        ? '${(s.diskCacheLimitMb / 1024).toStringAsFixed(1)} ГБ'
                        : '${s.diskCacheLimitMb} МБ',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ],
              ),
              Slider(
                min: 512,
                max: 16384,
                divisions: 31,
                value: s.diskCacheLimitMb.toDouble().clamp(512, 16384),
                activeColor: GlassColors.violetAccent,
                onChanged: (v) => widget.controller.update(
                  s.copyWith(
                    autoCacheSizing: false,
                    diskCacheLimitMb: v.round(),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerRight,
                child: LiquidGlassPill(
                  mode: mode,
                  tintColor: GlassColors.coral.withValues(alpha: 0.22),
                  onTap: () async {
                    final freed = await RustBridge.instance.clearCache();
                    widget.onCacheCleared();
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          'Очищено ${(freed / (1024 * 1024)).toStringAsFixed(1)} МБ временного кэша',
                        ),
                      ),
                    );
                  },
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.cleaning_services_rounded,
                          size: 15, color: GlassColors.coral),
                      SizedBox(width: 6),
                      Text('Очистить кэш',
                          style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: GlassColors.coral)),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),

        // Video & Audio
        _SectionTitle('Видео и звук (libmpv)'),
        LiquidGlassContainer(
          mode: mode,
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Аппаратное декодирование (hwdec)',
                  style: TextStyle(fontSize: 13)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  for (final hw in const ['mediacodec-copy', 'mediacodec', 'no'])
                    ChoiceChip(
                      label: Text(hw),
                      selected: s.hwdecMode == hw,
                      onSelected: (_) =>
                          widget.controller.update(s.copyWith(hwdecMode: hw)),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Ночной режим по умолчанию'),
                subtitle: const Text(
                  'Выравнивание громкости диалогов и взрывов (dynaudnorm)',
                  style: TextStyle(fontSize: 12),
                ),
                value: s.nightModeDefault,
                activeThumbColor: GlassColors.cyanAccent,
                onChanged: (v) =>
                    widget.controller.update(s.copyWith(nightModeDefault: v)),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Auto Frame Rate (AFR)'),
                subtitle: const Text(
                  'Подстройка частоты экрана (24/60/120 Hz) под FPS видео',
                  style: TextStyle(fontSize: 12),
                ),
                value: s.autoFrameRate,
                activeThumbColor: GlassColors.cyanAccent,
                onChanged: (v) =>
                    widget.controller.update(s.copyWith(autoFrameRate: v)),
              ),
              const SizedBox(height: 6),
              const Text('Апскейлер 4K (GPU-шейдеры libmpv)',
                  style: TextStyle(fontSize: 13)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final up in UpscalerMode.values)
                    ChoiceChip(
                      label: Text(up.label),
                      selected: s.upscalerMode == up,
                      onSelected: (_) =>
                          widget.controller.update(s.copyWith(upscalerMode: up)),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),

        // JacRed Russian trackers search
        _SectionTitle('Поиск торрентов (JacRed — РФ трекеры)'),
        LiquidGlassContainer(
          mode: mode,
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Включить поиск по JacRed'),
                subtitle: const Text(
                  'RuTracker, Rutor, Kinozal, NNMClub — русская озвучка и много сидов',
                  style: TextStyle(fontSize: 12),
                ),
                value: s.jacRedEnabled,
                activeThumbColor: GlassColors.cyanAccent,
                onChanged: (v) =>
                    widget.controller.update(s.copyWith(jacRedEnabled: v)),
              ),
              if (s.jacRedEnabled) ...[
                const SizedBox(height: 10),
                TextField(
                  controller: _jacRedUrlCtrl,
                  decoration: InputDecoration(
                    labelText: 'URL сервера JacRed',
                    hintText: JacRedService.defaultBaseUrl,
                    border: const OutlineInputBorder(),
                    isDense: true,
                    suffixIcon: IconButton(
                      tooltip: 'Сбросить на jr.maxvol.pro',
                      icon: const Icon(Icons.restart_alt_rounded, size: 18),
                      onPressed: () {
                        _jacRedUrlCtrl.text = JacRedService.defaultBaseUrl;
                        widget.controller.update(
                          s.copyWith(jacRedUrl: JacRedService.defaultBaseUrl),
                        );
                      },
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _jacRedKeyCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'API-ключ (необязательно)',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    LiquidGlassPill(
                      mode: mode,
                      tintColor: GlassColors.cyanAccent.withValues(alpha: 0.22),
                      onTap: _jacRedBusy
                          ? null
                          : () async {
                              final rawUrl = _jacRedUrlCtrl.text.trim();
                              final url = rawUrl.isEmpty
                                  ? JacRedService.defaultBaseUrl
                                  : JacRedService.normalizeBaseUrl(rawUrl);
                              if (_jacRedUrlCtrl.text.trim().isEmpty) {
                                _jacRedUrlCtrl.text = url;
                              }
                              final key = _jacRedKeyCtrl.text.trim();
                              await widget.controller.update(
                                s.copyWith(jacRedUrl: url, jacRedApiKey: key),
                              );
                              setState(() {
                                _jacRedBusy = true;
                                _jacRedStatus = null;
                              });
                              try {
                                final msg = await JacRedService.instance
                                    .ping(url, apiKey: key);
                                if (mounted) {
                                  setState(() => _jacRedStatus = msg);
                                }
                              } catch (e) {
                                if (mounted) {
                                  setState(() => _jacRedStatus = 'Ошибка: $e');
                                }
                              } finally {
                                if (mounted) {
                                  setState(() => _jacRedBusy = false);
                                }
                              }
                            },
                      child: Text(
                        _jacRedBusy ? 'Проверка...' : 'Сохранить и проверить',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          color: GlassColors.cyanAccent,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    if (_jacRedStatus != null)
                      Expanded(
                        child: Text(
                          _jacRedStatus!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: _jacRedStatus!.startsWith('OK')
                                ? GlassColors.emerald
                                : GlassColors.coral,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 18),

        // Player HUD & Controls
        _SectionTitle('Настройки плеера'),
        LiquidGlassContainer(
          mode: mode,
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Прозрачность меню плеера'),
                  Text('${(s.hudOpacity * 100).round()}%',
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                ],
              ),
              Slider(
                min: 0.35,
                max: 1.0,
                divisions: 13,
                value: s.hudOpacity.clamp(0.35, 1.0),
                activeColor: GlassColors.cyanAccent,
                onChanged: (v) =>
                    widget.controller.update(s.copyWith(hudOpacity: v)),
              ),
              const Text('Автоскрытие меню (сек)',
                  style: TextStyle(fontSize: 13)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                children: [
                  for (final sec in const [2, 3, 5, 0])
                    ChoiceChip(
                      label: Text(sec == 0 ? 'Выкл' : '$secс'),
                      selected: s.hudAutoHideSec == sec,
                      onSelected: (_) => widget.controller
                          .update(s.copyWith(hudAutoHideSec: sec)),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              const Text('Шаг двойного тапа (перемотка)',
                  style: TextStyle(fontSize: 13)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                children: [
                  for (final step in const [5, 10, 15, 30])
                    ChoiceChip(
                      label: Text('$stepс'),
                      selected: s.doubleTapSeekSec == step,
                      onSelected: (_) => widget.controller
                          .update(s.copyWith(doubleTapSeekSec: step)),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Размер субтитров'),
                  Text('${s.subtitleScale.toStringAsFixed(1)}×',
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                ],
              ),
              Slider(
                min: 0.6,
                max: 1.8,
                divisions: 12,
                value: s.subtitleScale.clamp(0.6, 1.8),
                activeColor: GlassColors.violetAccent,
                onChanged: (v) =>
                    widget.controller.update(s.copyWith(subtitleScale: v)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),

        // Stremio Addons
        _SectionTitle('Каталог и Stremio-аддоны'),
        LiquidGlassContainer(
          mode: mode,
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final addon in s.addons)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(addon.name,
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(
                    addon.resources.join(' • '),
                    style: const TextStyle(
                        fontSize: 11.5, color: GlassColors.textSecondary),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Switch(
                        value: addon.enabled,
                        activeThumbColor: GlassColors.cyanAccent,
                        onChanged: (val) {
                          final nextList = s.addons
                              .map((a) => a.id == addon.id
                                  ? a.copyWith(enabled: val)
                                  : a)
                              .toList();
                          widget.controller.update(s.copyWith(addons: nextList));
                        },
                      ),
                      if (!addon.isBuiltIn)
                        IconButton(
                          icon: const Icon(Icons.delete_outline_rounded,
                              size: 19, color: GlassColors.coral),
                          onPressed: () {
                            final nextList = s.addons
                                .where((a) => a.id != addon.id)
                                .toList();
                            widget.controller
                                .update(s.copyWith(addons: nextList));
                          },
                        ),
                    ],
                  ),
                ),
              const SizedBox(height: 8),
              LiquidGlassPill(
                mode: mode,
                tintColor: GlassColors.cyanAccent.withValues(alpha: 0.22),
                onTap: () => _showAddAddonDialog(context, s),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.add_rounded,
                        size: 16, color: GlassColors.cyanAccent),
                    SizedBox(width: 6),
                    Text(
                      'Добавить Stremio аддон (manifest.json)',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: GlassColors.cyanAccent,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),

        // TorrServer
        _SectionTitle('TorrServer (опционально)'),
        LiquidGlassContainer(
          mode: mode,
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Включить вкладку TorrServer'),
                value: s.torrServer.enabled,
                activeThumbColor: GlassColors.cyanAccent,
                onChanged: (v) {
                  widget.controller.update(
                    s.copyWith(
                      torrServer: TorrServerConfig(
                        enabled: v,
                        baseUrl: _tsUrlCtrl.text.trim(),
                        username: _tsUserCtrl.text.trim().isEmpty
                            ? null
                            : _tsUserCtrl.text.trim(),
                        password:
                            _tsPassCtrl.text.isEmpty ? null : _tsPassCtrl.text,
                      ),
                    ),
                  );
                },
              ),
              TextField(
                controller: _tsUrlCtrl,
                decoration: const InputDecoration(
                  labelText: 'URL сервера',
                  hintText: 'http://192.168.1.100:8090',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  ActionChip(
                    label: const Text('Локальный (127.0.0.1:8090)'),
                    onPressed: () {
                      _tsUrlCtrl.text = 'http://127.0.0.1:8090';
                    },
                  ),
                ],
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Стримить каталог через TorrServer'),
                subtitle: const Text(
                  'Иначе используется встроенный Rust-движок',
                  style: TextStyle(fontSize: 11.5),
                ),
                value: s.useExternalTorrServerForCatalog,
                activeThumbColor: GlassColors.cyanAccent,
                onChanged: (v) => widget.controller.update(
                  s.copyWith(useExternalTorrServerForCatalog: v),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _tsUserCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Логин',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _tsPassCtrl,
                      obscureText: true,
                      decoration: const InputDecoration(
                        labelText: 'Пароль',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  LiquidGlassPill(
                    mode: mode,
                    tintColor: GlassColors.cyanAccent.withValues(alpha: 0.22),
                    onTap: _pingBusy ? null : _saveAndPingTorrServer,
                    child: Text(
                      _pingBusy ? 'Проверка...' : 'Сохранить и проверить',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        color: GlassColors.cyanAccent,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  if (_pingResult != null)
                    Expanded(
                      child: Text(
                        _pingResult!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: _pingResult!.startsWith('OK')
                              ? GlassColors.emerald
                              : GlassColors.coral,
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),

        // OTA Updates (GitHub Releases)
        _SectionTitle('Обновления по воздуху (GitHub)'),
        LiquidGlassContainer(
          mode: mode,
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Текущая версия: $_appVersionText',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: GlassColors.cyanAccent,
                ),
              ),
              const SizedBox(height: 6),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Проверять обновления при запуске'),
                value: s.autoCheckUpdates,
                activeThumbColor: GlassColors.cyanAccent,
                onChanged: (v) =>
                    widget.controller.update(s.copyWith(autoCheckUpdates: v)),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _updateRepoCtrl,
                decoration: const InputDecoration(
                  labelText: 'GitHub репозиторий (owner/repo)',
                  hintText: OtaUpdateService.defaultRepo,
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  LiquidGlassPill(
                    mode: mode,
                    tintColor: GlassColors.cyanAccent.withValues(alpha: 0.22),
                    onTap: _updateBusy
                        ? null
                        : () async {
                            final rawRepo = _updateRepoCtrl.text.trim();
                            final repo = rawRepo.isEmpty
                                ? OtaUpdateService.defaultRepo
                                : OtaUpdateService.normalizeRepo(rawRepo);
                            if (_updateRepoCtrl.text.trim().isEmpty) {
                              _updateRepoCtrl.text = repo;
                            }
                            await widget.controller
                                .update(s.copyWith(updateRepo: repo));
                            setState(() {
                              _updateBusy = true;
                              _updateStatus = null;
                            });
                            try {
                              final res = await OtaUpdateService.instance
                                  .checkForUpdate(repo: repo);
                              if (!context.mounted) return;
                              if (res.hasUpdate && res.release != null) {
                                setState(() {
                                  _updateStatus =
                                      'OK: найдена ${res.release!.tagName}';
                                });
                                await showOtaUpdateDialog(
                                  context,
                                  release: res.release!,
                                  currentVersion: res.currentVersion,
                                  mode: mode,
                                );
                              } else {
                                setState(() {
                                  _updateStatus =
                                      'OK: установлена последняя версия';
                                });
                              }
                            } catch (e) {
                              if (mounted) {
                                setState(() => _updateStatus = 'Ошибка: $e');
                              }
                            } finally {
                              if (mounted) {
                                setState(() => _updateBusy = false);
                              }
                            }
                          },
                    child: Text(
                      _updateBusy ? 'Проверка...' : 'Проверить обновления',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        color: GlassColors.cyanAccent,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  if (_updateStatus != null)
                    Expanded(
                      child: Text(
                        _updateStatus!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: _updateStatus!.startsWith('OK')
                              ? GlassColors.emerald
                              : GlassColors.coral,
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _showAddAddonDialog(BuildContext context, AppSettings s) async {
    final ctrl = TextEditingController();
    await showDialog<void>(
      context: context,
      builder: (dCtx) => AlertDialog(
        backgroundColor: GlassColors.deepSurface,
        title: const Text('Добавить Stremio аддон'),
        content: TextField(
          controller: ctrl,
          decoration: const InputDecoration(
            hintText: 'https://.../manifest.json',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dCtx).pop(),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () async {
              final raw = ctrl.text.trim();
              if (raw.isEmpty) return;
              try {
                final addon = await StremioService.instance.fetchManifest(raw);
                final list = [
                  ...s.addons.where((a) => a.id != addon.id),
                  addon,
                ];
                await widget.controller.update(s.copyWith(addons: list));
                if (dCtx.mounted) Navigator.of(dCtx).pop();
              } catch (e) {
                if (dCtx.mounted) {
                  ScaffoldMessenger.of(dCtx)
                      .showSnackBar(SnackBar(content: Text('Ошибка: $e')));
                }
              }
            },
            child: const Text('Добавить'),
          ),
        ],
      ),
    );
    ctrl.dispose();
  }
}

class _SectionTitle extends StatelessWidget {
  final String text;
  const _SectionTitle(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w700,
          color: GlassColors.textSecondary,
          letterSpacing: 0.3,
        ),
      ),
    );
  }
}
