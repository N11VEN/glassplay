import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'platform_service.dart';

class OtaReleaseInfo {
  final String tagName;
  final String versionName;
  final String title;
  final String changelog;
  final String apkUrl;
  final String apkName;
  final int apkSizeBytes;
  final String? publishedAt;

  const OtaReleaseInfo({
    required this.tagName,
    required this.versionName,
    required this.title,
    required this.changelog,
    required this.apkUrl,
    required this.apkName,
    required this.apkSizeBytes,
    this.publishedAt,
  });

  static OtaReleaseInfo? fromGitHubJson(Map<String, dynamic> json) {
    final tag = json['tag_name']?.toString().trim() ?? '';
    if (tag.isEmpty) return null;
    final versionName = tag.replaceFirst(RegExp(r'^[vV]'), '');

    final assets = (json['assets'] as List<dynamic>? ?? [])
        .whereType<Map<String, dynamic>>()
        .where((a) {
          final name = a['name']?.toString().toLowerCase() ?? '';
          return name.endsWith('.apk');
        })
        .toList();
    if (assets.isEmpty) return null;

    Map<String, dynamic> picked = assets.first;
    final arm64 = assets.where((a) {
      final n = a['name']?.toString().toLowerCase() ?? '';
      return n.contains('arm64');
    });
    if (arm64.isNotEmpty) {
      picked = arm64.first;
    } else {
      final rel = assets.where((a) {
        final n = a['name']?.toString().toLowerCase() ?? '';
        return n.contains('release');
      });
      if (rel.isNotEmpty) picked = rel.first;
    }

    final url = picked['browser_download_url']?.toString().trim() ?? '';
    if (url.isEmpty) return null;

    return OtaReleaseInfo(
      tagName: tag,
      versionName: versionName,
      title: json['name']?.toString().trim().isNotEmpty == true
          ? json['name'].toString().trim()
          : tag,
      changelog: json['body']?.toString().trim() ?? '',
      apkUrl: url,
      apkName: picked['name']?.toString() ?? 'glassplay.apk',
      apkSizeBytes: (picked['size'] as num?)?.toInt() ?? 0,
      publishedAt: json['published_at']?.toString(),
    );
  }
}

class OtaCheckResult {
  final String currentVersion;
  final int currentBuild;
  final OtaReleaseInfo? release;
  final bool hasUpdate;

  const OtaCheckResult({
    required this.currentVersion,
    required this.currentBuild,
    this.release,
    required this.hasUpdate,
  });
}

class OtaUpdateService {
  OtaUpdateService._();
  static final OtaUpdateService instance = OtaUpdateService._();

  static const String defaultRepo = 'N11VEN/glassplay';

  static String normalizeRepo(String raw) {
    var s = raw.trim();
    s = s.replaceFirst(RegExp(r'^https?://github\.com/'), '');
    s = s.replaceAll(RegExp(r'^/+|/+$'), '');
    if (s.endsWith('.git')) s = s.substring(0, s.length - 4);
    return s;
  }

  static bool isNewerVersion(String remote, String current) {
    (List<int>, int?) parse(String v) {
      final cleaned = v.trim().replaceFirst(RegExp(r'^[vV]'), '');
      final plusIdx = cleaned.indexOf('+');
      final base = plusIdx >= 0 ? cleaned.substring(0, plusIdx) : cleaned;
      final build = plusIdx >= 0
          ? int.tryParse(cleaned.substring(plusIdx + 1).replaceAll(RegExp(r'[^0-9]'), ''))
          : null;
      final nums = base
          .split('.')
          .map((part) => int.tryParse(part.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0)
          .toList();
      while (nums.length < 3) {
        nums.add(0);
      }
      return (nums, build);
    }

    final (rNums, rBuild) = parse(remote);
    final (cNums, cBuild) = parse(current);
    final len = rNums.length > cNums.length ? rNums.length : cNums.length;
    for (var i = 0; i < len; i++) {
      final rv = i < rNums.length ? rNums[i] : 0;
      final cv = i < cNums.length ? cNums[i] : 0;
      if (rv != cv) return rv > cv;
    }
    if (rBuild != null && cBuild != null && rBuild != cBuild) {
      return rBuild > cBuild;
    }
    return false;
  }

  Future<OtaCheckResult> checkForUpdate({required String repo}) async {
    final current = await PlatformService.instance.getAppVersion();
    final cleanRepo = normalizeRepo(repo);
    if (cleanRepo.isEmpty || !cleanRepo.contains('/')) {
      throw Exception('Укажите репозиторий в формате owner/repo');
    }

    final uri = Uri.parse('https://api.github.com/repos/$cleanRepo/releases/latest');
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 10));
      req.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
      req.headers.set(HttpHeaders.userAgentHeader, 'GlassPlay-OTA/1.0');
      final resp = await req.close().timeout(const Duration(seconds: 10));
      if (resp.statusCode == 404) {
        return OtaCheckResult(
          currentVersion: current.versionName,
          currentBuild: current.versionCode,
          hasUpdate: false,
        );
      }
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw HttpException('GitHub HTTP ${resp.statusCode}', uri: uri);
      }
      final body = await resp.transform(utf8.decoder).join().timeout(const Duration(seconds: 10));
      final json = jsonDecode(body);
      if (json is! Map<String, dynamic>) {
        return OtaCheckResult(
          currentVersion: current.versionName,
          currentBuild: current.versionCode,
          hasUpdate: false,
        );
      }
      final release = OtaReleaseInfo.fromGitHubJson(json);
      final hasUpdate =
          release != null && isNewerVersion(release.versionName, current.versionName);
      return OtaCheckResult(
        currentVersion: current.versionName,
        currentBuild: current.versionCode,
        release: release,
        hasUpdate: hasUpdate,
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<int> cleanupDownloadedApks() async {
    var freedBytes = 0;
    try {
      final tmpDir = await getTemporaryDirectory();
      final updatesDir = Directory('${tmpDir.path}/updates');
      if (!await updatesDir.exists()) return 0;
      await for (final entity in updatesDir.list()) {
        if (entity is File && entity.path.toLowerCase().endsWith('.apk')) {
          try {
            freedBytes += await entity.length();
            await entity.delete();
          } catch (_) {}
        }
      }
    } catch (_) {}
    return freedBytes;
  }

  Future<String> downloadApk(
    OtaReleaseInfo release, {
    void Function(int received, int total)? onProgress,
  }) async {
    await cleanupDownloadedApks();
    final tmpDir = await getTemporaryDirectory();
    final updatesDir = Directory('${tmpDir.path}/updates');
    if (!await updatesDir.exists()) {
      await updatesDir.create(recursive: true);
    }

    final safeTag = release.tagName.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final outFile = File('${updatesDir.path}/glassplay-$safeTag.apk');
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final req = await client
          .getUrl(Uri.parse(release.apkUrl))
          .timeout(const Duration(seconds: 15));
      req.headers.set(HttpHeaders.userAgentHeader, 'GlassPlay-OTA/1.0');
      final resp = await req.close().timeout(const Duration(seconds: 15));
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw HttpException('Ошибка загрузки APK: HTTP ${resp.statusCode}');
      }

      final total =
          resp.contentLength > 0 ? resp.contentLength : release.apkSizeBytes;
      final sink = outFile.openWrite();
      var received = 0;
      var lastEmit = DateTime.now();
      try {
        await for (final chunk in resp) {
          sink.add(chunk);
          received += chunk.length;
          final now = DateTime.now();
          if (onProgress != null &&
              now.difference(lastEmit).inMilliseconds >= 100) {
            lastEmit = now;
            onProgress(received, total);
          }
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      onProgress?.call(received, total);
      return outFile.path;
    } finally {
      client.close(force: true);
    }
  }
}
