import 'dart:convert';
import 'dart:io';

import 'stremio_service.dart';

class OnlineSubtitle {
  final String id;
  final String lang;
  final String label;
  final String url;

  const OnlineSubtitle({
    required this.id,
    required this.lang,
    required this.label,
    required this.url,
  });
}

class SkipInterval {
  final String type; // 'op' | 'ed'
  final double startSec;
  final double endSec;

  const SkipInterval({
    required this.type,
    required this.startSec,
    required this.endSec,
  });

  bool contains(Duration pos) {
    final s = pos.inMilliseconds / 1000.0;
    return s >= startSec && s < endSec - 1.5;
  }

  String get label =>
      type == 'op' ? 'Пропустить опенинг (AniSkip)' : 'Пропустить эндинг (AniSkip)';
}

class SubtitlesAniSkipService {
  SubtitlesAniSkipService._();
  static final SubtitlesAniSkipService instance = SubtitlesAniSkipService._();

  final Map<String, int?> _malIdCache = {};

  Future<Map<String, dynamic>> _getJson(
    String url, {
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final req = await client.getUrl(Uri.parse(url)).timeout(timeout);
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final resp = await req.close().timeout(timeout);
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw HttpException('HTTP ${resp.statusCode}');
      }
      final body = await resp.transform(utf8.decoder).join().timeout(timeout);
      return jsonDecode(body) as Map<String, dynamic>;
    } finally {
      client.close(force: true);
    }
  }

  Future<List<OnlineSubtitle>> fetchSubtitles({
    required String type,
    required String imdbId,
    List<StremioAddon> addons = const [],
  }) async {
    final endpoints = <String>[
      'https://opensubtitles-v3.strem.io',
      for (final a in addons)
        if (a.enabled && a.supportsResource('subtitles')) a.baseUrl,
    ];

    final out = <OnlineSubtitle>[];
    final seen = <String>{};

    for (final base in endpoints.toSet()) {
      try {
        final url = '$base/subtitles/$type/${Uri.encodeComponent(imdbId)}.json';
        final json = await _getJson(url);
        final subs = json['subtitles'] as List<dynamic>? ?? [];
        for (final s in subs) {
          if (s is! Map<String, dynamic>) continue;
          final subUrl = s['url']?.toString() ?? '';
          if (subUrl.isEmpty || !seen.add(subUrl)) continue;
          final lang = s['lang']?.toString() ?? 'und';
          final id = s['id']?.toString() ?? subUrl;
          out.add(
            OnlineSubtitle(
              id: id,
              lang: lang,
              label: _langName(lang),
              url: subUrl,
            ),
          );
        }
      } catch (_) {}
    }

    int priority(String lang) {
      final l = lang.toLowerCase();
      if (l == 'rus' || l == 'ru') return 0;
      if (l == 'eng' || l == 'en') return 1;
      if (l == 'ukr' || l == 'uk') return 2;
      return 3;
    }

    out.sort((a, b) => priority(a.lang).compareTo(priority(b.lang)));
    return out;
  }

  Future<List<SkipInterval>> fetchAniSkip({
    required String title,
    required int episode,
    int? episodeLengthSec,
  }) async {
    if (title.trim().isEmpty || episode <= 0) return const [];
    try {
      final malId = await _resolveMalId(title.trim());
      if (malId == null) return const [];

      final lenParam =
          (episodeLengthSec != null && episodeLengthSec > 0) ? '&episodeLength=$episodeLengthSec' : '';
      final url =
          'https://api.aniskip.com/v2/skip-times/$malId/$episode?types=op&types=ed$lenParam';
      final json = await _getJson(url);
      if (json['found'] != true) return const [];
      final results = json['results'] as List<dynamic>? ?? [];
      final out = <SkipInterval>[];
      for (final r in results) {
        if (r is! Map<String, dynamic>) continue;
        final skipType = r['skipType']?.toString() ?? '';
        final interval = r['interval'] as Map<String, dynamic>?;
        if (interval == null) continue;
        final start = (interval['startTime'] as num?)?.toDouble() ?? 0.0;
        final end = (interval['endTime'] as num?)?.toDouble() ?? 0.0;
        if (end > start) {
          out.add(SkipInterval(type: skipType, startSec: start, endSec: end));
        }
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  Future<int?> _resolveMalId(String title) async {
    final key = title.toLowerCase();
    if (_malIdCache.containsKey(key)) return _malIdCache[key];
    try {
      final url =
          'https://api.jikan.moe/v4/anime?q=${Uri.encodeComponent(title)}&limit=1';
      final json = await _getJson(url);
      final data = json['data'] as List<dynamic>? ?? [];
      final malId =
          data.isNotEmpty ? (data.first['mal_id'] as num?)?.toInt() : null;
      _malIdCache[key] = malId;
      return malId;
    } catch (_) {
      return null;
    }
  }

  static String _langName(String code) {
    switch (code.toLowerCase()) {
      case 'rus':
      case 'ru':
        return 'Русский ($code)';
      case 'eng':
      case 'en':
        return 'English ($code)';
      case 'ukr':
      case 'uk':
        return 'Українська ($code)';
      case 'jpn':
      case 'ja':
        return '日本語 ($code)';
      default:
        return code.toUpperCase();
    }
  }
}
