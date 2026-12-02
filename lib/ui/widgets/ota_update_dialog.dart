import 'package:flutter/material.dart';

import '../../core/services/ota_update_service.dart';
import '../../core/services/platform_service.dart';
import '../../core/theme/glass_theme.dart';

Future<void> showOtaUpdateDialog(
  BuildContext context, {
  required OtaReleaseInfo release,
  required String currentVersion,
  required GlassQualityMode mode,
}) async {
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => _OtaUpdateDialog(
      release: release,
      currentVersion: currentVersion,
    ),
  );
}

class _OtaUpdateDialog extends StatefulWidget {
  final OtaReleaseInfo release;
  final String currentVersion;

  const _OtaUpdateDialog({
    required this.release,
    required this.currentVersion,
  });

  @override
  State<_OtaUpdateDialog> createState() => _OtaUpdateDialogState();
}

class _OtaUpdateDialogState extends State<_OtaUpdateDialog> {
  bool _downloading = false;
  bool _needPermission = false;
  int _received = 0;
  int _total = 0;
  String? _downloadedPath;
  String? _error;

  String _formatMb(int bytes) => (bytes / (1024 * 1024)).toStringAsFixed(1);

  Future<void> _startDownloadAndInstall() async {
    setState(() {
      _downloading = true;
      _needPermission = false;
      _error = null;
      _received = 0;
      _total = widget.release.apkSizeBytes;
    });
    try {
      final path = await OtaUpdateService.instance.downloadApk(
        widget.release,
        onProgress: (r, t) {
          if (!mounted) return;
          setState(() {
            _received = r;
            _total = t;
          });
        },
      );
      _downloadedPath = path;
      if (!mounted) return;
      await _triggerInstall(path);
    } catch (e) {
      if (mounted) {
        setState(() {
          _downloading = false;
          _error = 'Ошибка загрузки: $e';
        });
      }
    }
  }

  Future<void> _triggerInstall(String path) async {
    try {
      final res = await PlatformService.instance.installApk(path);
      if (!mounted) return;
      if (res == 'NEED_PERMISSION') {
        setState(() {
          _downloading = false;
          _needPermission = true;
        });
      } else {
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _downloading = false;
          _error = 'Ошибка установки: $e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final sizeLabel = widget.release.apkSizeBytes > 0
        ? '${_formatMb(widget.release.apkSizeBytes)} МБ'
        : '';
    final progress = (_total > 0) ? (_received / _total).clamp(0.0, 1.0) : null;

    return AlertDialog(
      backgroundColor: GlassColors.deepSurface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      title: Row(
        children: [
          const Icon(Icons.system_update_rounded, color: GlassColors.cyanAccent),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Доступно обновление ${widget.release.tagName}',
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'v${widget.currentVersion}  →  v${widget.release.versionName}'
              '${sizeLabel.isNotEmpty ? '  •  $sizeLabel' : ''}',
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: GlassColors.cyanAccent,
              ),
            ),
            if (widget.release.changelog.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                widget.release.changelog,
                style: const TextStyle(
                  fontSize: 12.5,
                  height: 1.4,
                  color: GlassColors.textSecondary,
                ),
              ),
            ],
            if (_downloading) ...[
              const SizedBox(height: 16),
              LinearProgressIndicator(
                value: progress,
                color: GlassColors.cyanAccent,
                backgroundColor: Colors.white12,
              ),
              const SizedBox(height: 8),
              Text(
                _total > 0
                    ? 'Загрузка: ${_formatMb(_received)} / ${_formatMb(_total)} МБ (${((progress ?? 0) * 100).round()}%)'
                    : 'Загрузка: ${_formatMb(_received)} МБ...',
                style: const TextStyle(
                    fontSize: 12, color: GlassColors.textSecondary),
              ),
            ],
            if (_needPermission) ...[
              const SizedBox(height: 14),
              const Text(
                'Разрешите установку приложений из GlassPlay в настройках Android, затем нажмите «Установить APK».',
                style: TextStyle(fontSize: 12.5, color: GlassColors.amber),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: const TextStyle(fontSize: 12, color: GlassColors.coral),
              ),
            ],
          ],
        ),
      ),
      actions: [
        if (!_downloading)
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Позже'),
          ),
        if (_needPermission && _downloadedPath != null) ...[
          TextButton(
            onPressed: () =>
                PlatformService.instance.openInstallPermissionSettings(),
            child: const Text('Открыть разрешения'),
          ),
          FilledButton(
            onPressed: () => _triggerInstall(_downloadedPath!),
            child: const Text('Установить APK'),
          ),
        ] else if (!_downloading)
          FilledButton(
            autofocus: true,
            onPressed: _startDownloadAndInstall,
            child: const Text('Скачать и установить'),
          ),
      ],
    );
  }
}
