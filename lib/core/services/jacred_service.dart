import 'dart:convert';
import 'dart:io';

import 'stremio_service.dart';

class JacRedTorrent {
  final String tracker;
  final String title;
  final String magnet;
  final String? infoHash;
  final int sizeBytes;
  final String sizeName;
  final int seeders;
  final int peers;
  final int? year;
  final int? quality;
  final String videoType;
  final List<String> voices;
  final List<int> seasons;
  final List<String> types;

  const JacRedTorrent({
    required this.tracker,
    required this.title,
    required this.magnet,
    this.infoHash,
    required this.sizeBytes,
    required this.sizeName,
    required this.seeders,
    required this.peers,
    this.year,
    this.quality,
    this.videoType = '',
    this.voices = const [],
    this.seasons = const [],
    this.types = const [],
  });

  static final _btihRegex =
      RegExp(r'btih:([0-9a-fA-F]{32,40})', caseSensitive: false);

  factory JacRedTorrent.fromJson(Map<String, dynamic> json) {
    final magnet = json['magnet']?.toString().trim() ?? '';
    final hashMatch = _btihRegex.firstMatch(magnet);
    final infoHash = hashMatch?.group(1);

    final rawYear = (json['relased'] as num?)?.toInt();
    final year = (rawYear != null && rawYear > 1900) ? rawYear : null;

    final rawQuality = (json['quality'] as num?)?.toInt();
    final quality = (rawQuality != null && rawQuality > 0) ? rawQuality : null;

    return JacRedTorrent(
      tracker: json['tracker']?.toString() ?? 'jacred',
      title: json['title']?.toString() ?? 'Без названия',
      magnet: magnet,
      infoHash: infoHash,
      sizeBytes: (json['size'] as num?)?.toInt() ?? 0,
      sizeName: json['sizeName']?.toString() ?? '',
      seeders: (json['sid'] as num?)?.toInt() ?? 0,
      peers: (json['pir'] as num?)?.toInt() ?? 0,
      year: year,
      quality: quality,
      videoType: json['videotype']?.toString().toLowerCase() ?? '',
      voices: (json['voices'] as List<dynamic>? ?? [])
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toList(),
      seasons: (json['seasons'] as List<dynamic>? ?? [])
          .map((e) => (e as num?)?.toInt())
          .whereType<int>()
          .toList(),
      types: (json['types'] as List<dynamic>? ?? [])
          .map((e) => e.toString().toLowerCase())
          .toList(),
    );
  }

  StremioStream toStremioStream() {
    final parts = <String>[];
    if (quality != null && quality! > 0) {
      final hdr = (videoType.isNotEmpty && videoType != 'sdr')
          ? ' ${videoType.toUpperCase()}'
          : '';
      parts.add('${quality}p$hdr');
    } else if (videoType.isNotEmpty && videoType != 'sdr') {
      parts.add(videoType.toUpperCase());
    }
    parts.add('$seeders сид.');
    if (sizeName.isNotEmpty) parts.add(sizeName);
    parts.add(tracker);

    final streamTitle = voices.isNotEmpty
        ? 'Озвучка: ${voices.take(3).join(', ')}\n$title'
        : title;

    return StremioStream(
      addonName: 'JacRed',
      name: parts.join(' • '),
      title: streamTitle,
      infoHash: infoHash,
      magnetUri: magnet,
      seeders: seeders,
    );
  }
}

class JacRedService {
  JacRedService._();
  static final JacRedService instance = JacRedService._();

  static const String defaultBaseUrl = 'https://jr.maxvol.pro';

  static String normalizeBaseUrl(String raw) {
    var u = raw.trim();
    if (u.isEmpty) return '';
    if (!u.startsWith('http://') && !u.startsWith('https://')) {
      u = 'https://$u';
    }
    return u.replaceAll(RegExp(r'/+$'), '');
  }

  static bool matchesSeason(JacRedTorrent t, int? season) {
    if (season == null) return false;
    if (t.seasons.contains(season)) return true;
    final rx = RegExp(
      '(s0?$season\\b|сезон\\s*$season|тв-$season)',
      caseSensitive: false,
    );
    return rx.hasMatch(t.title);
  }

  static List<JacRedTorrent> parseAndRank(
    List<dynamic> rawList, {
    int? year,
    String? type,
    int? season,
  }) {
    final parsed = <JacRedTorrent>[];
    for (final item in rawList) {
      if (item is! Map<String, dynamic>) continue;
      final t = JacRedTorrent.fromJson(item);
      if (!t.magnet.startsWith('magnet:')) continue;
      if (type == 'movie' && t.types.isNotEmpty) {
        final hasSeriesTag =
            t.types.contains('serial') || t.types.contains('multserial');
        final hasMovieTag = t.types.contains('movie') ||
            t.types.contains('multfilm') ||
            t.types.contains('anime');
        if (hasSeriesTag && !hasMovieTag) continue;
      }
      parsed.add(t);
    }

    var filtered = parsed;
    if (year != null) {
      final yearMatched = parsed
          .where((t) => t.year == null || (t.year! - year).abs() <= 1)
          .toList();
      if (yearMatched.length >= 3) {
        filtered = yearMatched;
      }
    }

    final deduped = <String, JacRedTorrent>{};
    for (final t in filtered) {
      final key = (t.infoHash != null && t.infoHash!.isNotEmpty)
          ? t.infoHash!.toLowerCase()
          : t.magnet;
      final prev = deduped[key];
      if (prev == null || t.seeders > prev.seeders) {
        deduped[key] = t;
      }
    }

    final result = deduped.values.toList()
      ..sort((a, b) {
        if (season != null) {
          final am = matchesSeason(a, season);
          final bm = matchesSeason(b, season);
          if (am != bm) return am ? -1 : 1;
        }
        final aHasSeeds = a.seeders > 0;
        final bHasSeeds = b.seeders > 0;
        if (aHasSeeds != bHasSeeds) return aHasSeeds ? -1 : 1;
        final sCmp = b.seeders.compareTo(a.seeders);
        if (sCmp != 0) return sCmp;
        return (b.quality ?? 0).compareTo(a.quality ?? 0);
      });

    return result.take(50).toList();
  }

  Future<List<dynamic>> _fetchRaw(
    String base, {
    required String query,
    String apiKey = '',
    String? altName,
    int? year,
    bool exact = true,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final params = <String, String>{
      'search': query,
      if (exact) 'exact': 'true',
      if (altName != null && altName.trim().isNotEmpty) 'altname': altName.trim(),
      if (year != null) 'year': '$year',
      if (apiKey.trim().isNotEmpty) 'apikey': apiKey.trim(),
    };
    final uri = Uri.parse('$base/api/v1.0/torrents').replace(queryParameters: params);
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final req = await client.getUrl(uri).timeout(timeout);
      req.headers.set(HttpHeaders.userAgentHeader, 'GlassPlay/1.0');
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final resp = await req.close().timeout(timeout);
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw HttpException('HTTP ${resp.statusCode}', uri: uri);
      }
      final body = await resp.transform(utf8.decoder).join().timeout(timeout);
      final decoded = jsonDecode(body);
      if (decoded is List<dynamic>) return decoded;
      return const [];
    } finally {
      client.close(force: true);
    }
  }

  Future<List<JacRedTorrent>> searchTorrents({
    required String baseUrl,
    String apiKey = '',
    required String query,
    String? altName,
    int? year,
    String? type,
    int? season,
  }) async {
    final base = normalizeBaseUrl(baseUrl);
    final q = query.trim();
    if (base.isEmpty || q.isEmpty) return const [];

    var raw = await _fetchRaw(
      base,
      query: q,
      apiKey: apiKey,
      altName: altName,
      year: year,
      exact: true,
    );
    if (raw.isEmpty) {
      raw = await _fetchRaw(
        base,
        query: q,
        apiKey: apiKey,
        altName: altName,
        year: year,
        exact: false,
      );
    }
    return parseAndRank(raw, year: year, type: type, season: season);
  }

  Future<List<StremioStream>> searchAsStreams({
    required String baseUrl,
    String apiKey = '',
    required String query,
    String? altName,
    int? year,
    String? type,
    int? season,
  }) async {
    final items = await searchTorrents(
      baseUrl: baseUrl,
      apiKey: apiKey,
      query: query,
      altName: altName,
      year: year,
      type: type,
      season: season,
    );
    return items.map((t) => t.toStremioStream()).toList();
  }

  Future<String> ping(String baseUrl, {String apiKey = ''}) async {
    final base = normalizeBaseUrl(baseUrl);
    if (base.isEmpty) throw Exception('Укажите URL JacRed');
    final list = await _fetchRaw(
      base,
      query: 'Matrix',
      apiKey: apiKey,
      exact: true,
      timeout: const Duration(seconds: 7),
    );
    return 'OK: найдено ${list.length} раздач';
  }
}
