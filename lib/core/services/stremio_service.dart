import 'dart:convert';
import 'dart:io';

class StremioAddon {
  final String id;
  final String name;
  final String description;
  final String manifestUrl;
  final String baseUrl;
  final List<String> resources;
  final List<String> types;
  final bool enabled;
  final bool isBuiltIn;

  const StremioAddon({
    required this.id,
    required this.name,
    this.description = '',
    required this.manifestUrl,
    required this.baseUrl,
    required this.resources,
    required this.types,
    this.enabled = true,
    this.isBuiltIn = false,
  });

  bool supportsResource(String res) => resources.contains(res);
  bool supportsType(String t) => types.isEmpty || types.contains(t);

  StremioAddon copyWith({bool? enabled}) => StremioAddon(
        id: id,
        name: name,
        description: description,
        manifestUrl: manifestUrl,
        baseUrl: baseUrl,
        resources: resources,
        types: types,
        enabled: enabled ?? this.enabled,
        isBuiltIn: isBuiltIn,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'description': description,
        'manifest_url': manifestUrl,
        'base_url': baseUrl,
        'resources': resources,
        'types': types,
        'enabled': enabled,
        'is_built_in': isBuiltIn,
      };

  factory StremioAddon.fromJson(Map<String, dynamic> json) => StremioAddon(
        id: json['id'] as String? ?? '',
        name: json['name'] as String? ?? 'Addon',
        description: json['description'] as String? ?? '',
        manifestUrl: json['manifest_url'] as String? ?? '',
        baseUrl: json['base_url'] as String? ?? '',
        resources: (json['resources'] as List<dynamic>? ?? [])
            .map((e) => e.toString())
            .toList(),
        types: (json['types'] as List<dynamic>? ?? [])
            .map((e) => e.toString())
            .toList(),
        enabled: json['enabled'] as bool? ?? true,
        isBuiltIn: json['is_built_in'] as bool? ?? false,
      );
}

class CatalogItem {
  final String id;
  final String type;
  final String name;
  final String? poster;
  final String? background;
  final String? releaseInfo;
  final String? imdbRating;
  final String? description;
  final List<String> genres;

  const CatalogItem({
    required this.id,
    required this.type,
    required this.name,
    this.poster,
    this.background,
    this.releaseInfo,
    this.imdbRating,
    this.description,
    this.genres = const [],
  });

  int? get yearInt {
    final raw = releaseInfo ?? '';
    final m = RegExp(r'(19\d{2}|20\d{2})').firstMatch(raw);
    return m != null ? int.tryParse(m.group(1)!) : null;
  }

  double? get ratingDouble =>
      imdbRating != null ? double.tryParse(imdbRating!) : null;

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type,
        'name': name,
        if (poster != null) 'poster': poster,
        if (background != null) 'background': background,
        if (releaseInfo != null) 'releaseInfo': releaseInfo,
        if (imdbRating != null) 'imdbRating': imdbRating,
        if (description != null) 'description': description,
        if (genres.isNotEmpty) 'genres': genres,
      };

  factory CatalogItem.fromJson(Map<String, dynamic> json) {
    return CatalogItem(
      id: json['id']?.toString() ?? '',
      type: json['type']?.toString() ?? 'movie',
      name: json['name']?.toString() ?? '',
      poster: json['poster']?.toString(),
      background: json['background']?.toString(),
      releaseInfo: json['releaseInfo']?.toString() ?? json['year']?.toString(),
      imdbRating: json['imdbRating']?.toString(),
      description: json['description']?.toString(),
      genres: (json['genres'] as List<dynamic>? ?? [])
          .map((e) => e.toString())
          .toList(),
    );
  }
}

class CatalogEpisode {
  final String id;
  final int season;
  final int episode;
  final String title;
  final String? overview;
  final String? thumbnail;
  final String? released;

  const CatalogEpisode({
    required this.id,
    required this.season,
    required this.episode,
    required this.title,
    this.overview,
    this.thumbnail,
    this.released,
  });

  factory CatalogEpisode.fromJson(Map<String, dynamic> json) {
    final epNum = (json['episode'] as num?)?.toInt() ??
        (json['number'] as num?)?.toInt() ??
        0;
    final rawTitle = json['title']?.toString().trim() ?? '';
    final rawName = json['name']?.toString().trim() ?? '';
    final resolvedTitle = rawTitle.isNotEmpty
        ? rawTitle
        : (rawName.isNotEmpty ? rawName : 'Серия $epNum');

    return CatalogEpisode(
      id: json['id']?.toString() ?? '',
      season: (json['season'] as num?)?.toInt() ?? 1,
      episode: epNum,
      title: resolvedTitle,
      overview: json['overview']?.toString(),
      thumbnail: json['thumbnail']?.toString(),
      released: json['released']?.toString(),
    );
  }
}

class CatalogMeta {
  final String id;
  final String? imdbId;
  final String type;
  final String name;
  final String? poster;
  final String? background;
  final String? releaseInfo;
  final String? imdbRating;
  final String? description;
  final List<String> genres;
  final String? runtime;
  final List<CatalogEpisode> episodes;

  const CatalogMeta({
    required this.id,
    this.imdbId,
    required this.type,
    required this.name,
    this.poster,
    this.background,
    this.releaseInfo,
    this.imdbRating,
    this.description,
    this.genres = const [],
    this.runtime,
    this.episodes = const [],
  });

  String get effectiveStreamId =>
      (imdbId != null && imdbId!.isNotEmpty) ? imdbId! : id;

  factory CatalogMeta.fromJson(Map<String, dynamic> json) {
    final id = json['id']?.toString() ?? '';
    final rawImdb = json['imdb_id']?.toString().trim() ?? '';
    final imdbId =
        rawImdb.isNotEmpty ? rawImdb : (id.startsWith('tt') ? id : null);

    final videos = (json['videos'] as List<dynamic>? ?? [])
        .map((e) => CatalogEpisode.fromJson(e as Map<String, dynamic>))
        .where((e) => e.episode > 0)
        .toList()
      ..sort((a, b) {
        final sCmp = a.season.compareTo(b.season);
        return sCmp != 0 ? sCmp : a.episode.compareTo(b.episode);
      });

    return CatalogMeta(
      id: id,
      imdbId: imdbId,
      type: json['type']?.toString() ?? 'movie',
      name: json['name']?.toString() ?? '',
      poster: json['poster']?.toString(),
      background: json['background']?.toString(),
      releaseInfo: json['releaseInfo']?.toString() ?? json['year']?.toString(),
      imdbRating: json['imdbRating']?.toString(),
      description: json['description']?.toString(),
      genres: (json['genres'] as List<dynamic>? ?? [])
          .map((e) => e.toString())
          .toList(),
      runtime: json['runtime']?.toString(),
      episodes: videos,
    );
  }
}

class StremioStream {
  final String addonName;
  final String name;
  final String title;
  final String? description;
  final String? url;
  final String? infoHash;
  final String? magnetUri;
  final int? seeders;
  final int? fileIdx;
  final List<String> sources;

  const StremioStream({
    required this.addonName,
    required this.name,
    required this.title,
    this.description,
    this.url,
    this.infoHash,
    this.magnetUri,
    this.seeders,
    this.fileIdx,
    this.sources = const [],
  });

  bool get isTorrent =>
      (infoHash != null && infoHash!.isNotEmpty) ||
      (magnetUri != null && magnetUri!.startsWith('magnet:'));
  bool get isDirect => url != null && url!.isNotEmpty;

  factory StremioStream.fromJson(Map<String, dynamic> json, String addonName) {
    return StremioStream(
      addonName: addonName,
      name: json['name']?.toString() ?? addonName,
      title: json['title']?.toString() ??
          json['description']?.toString() ??
          'Поток',
      description: json['description']?.toString(),
      url: json['url']?.toString(),
      infoHash: json['infoHash']?.toString(),
      fileIdx: (json['fileIdx'] as num?)?.toInt(),
      sources: (json['sources'] as List<dynamic>? ?? [])
          .map((e) => e.toString())
          .toList(),
    );
  }
}

class StremioService {
  StremioService._();
  static final StremioService instance = StremioService._();

  static const String _tmdbRuBase =
      'https://tmdb.elfhosted.com/%7B%22language%22%3A%22ru-RU%22%2C%22provideImdbId%22%3A%22true%22%7D';

  static const StremioAddon tmdbRuAddon = StremioAddon(
    id: 'tmdb-addon-ru',
    name: 'TMDB (Русский)',
    description: 'Каталог фильмов и сериалов на русском языке',
    manifestUrl: '$_tmdbRuBase/manifest.json',
    baseUrl: _tmdbRuBase,
    resources: ['catalog', 'meta'],
    types: ['movie', 'series'],
    enabled: true,
    isBuiltIn: true,
  );

  static const StremioAddon cinemetaAddon = StremioAddon(
    id: 'com.linvo.cinemeta',
    name: 'Cinemeta (Резерв)',
    description: 'Официальный каталог Stremio (EN fallback)',
    manifestUrl: 'https://v3-cinemeta.strem.io/manifest.json',
    baseUrl: 'https://v3-cinemeta.strem.io',
    resources: ['catalog', 'meta'],
    types: ['movie', 'series'],
    enabled: true,
    isBuiltIn: true,
  );

  static const List<(String value, String label)> movieGenresRu = [
    ('боевик', 'Боевик'),
    ('приключения', 'Приключения'),
    ('фантастика', 'Фантастика'),
    ('фэнтези', 'Фэнтези'),
    ('триллер', 'Триллер'),
    ('драма', 'Драма'),
    ('комедия', 'Комедия'),
    ('криминал', 'Криминал'),
    ('детектив', 'Детектив'),
    ('ужасы', 'Ужасы'),
    ('мультфильм', 'Мультфильм'),
    ('семейный', 'Семейный'),
    ('мелодрама', 'Мелодрама'),
    ('история', 'История'),
    ('военный', 'Военный'),
    ('вестерн', 'Вестерн'),
    ('документальный', 'Документальный'),
  ];

  static const List<(String value, String label)> seriesGenresRu = [
    ('Боевик и Приключения', 'Боевик и Приключения'),
    ('НФ и Фэнтези', 'Фантастика и Фэнтези'),
    ('драма', 'Драма'),
    ('комедия', 'Комедия'),
    ('криминал', 'Криминал'),
    ('детектив', 'Детектив'),
    ('мультфильм', 'Мультфильм'),
    ('семейный', 'Семейный'),
    ('документальный', 'Документальный'),
    ('Война и Политика', 'Война и Политика'),
    ('вестерн', 'Вестерн'),
  ];

  static const List<int> filterYears = [
    2026,
    2025,
    2024,
    2023,
    2022,
    2021,
    2020,
    2019,
    2018,
    2015,
    2010,
  ];

  static const _fallbackTrackers = [
    'udp://tracker.opentrackr.org:1337/announce',
    'udp://open.stealth.si:80/announce',
    'udp://tracker.torrent.eu.org:451/announce',
    'udp://exodus.desync.com:6969/announce',
  ];

  static String normalizeManifestUrl(String raw) {
    var u = raw.trim();
    if (u.startsWith('stremio://')) {
      u = 'https://${u.substring('stremio://'.length)}';
    }
    if (!u.startsWith('http://') && !u.startsWith('https://')) {
      u = 'https://$u';
    }
    u = u.replaceAll(RegExp(r'/+$'), '');
    if (!u.endsWith('/manifest.json')) {
      u = '$u/manifest.json';
    }
    return u;
  }

  static String buildMagnetUri(StremioStream stream, {String? displayName}) {
    final directMagnet = stream.magnetUri?.trim();
    if (directMagnet != null && directMagnet.startsWith('magnet:')) {
      if (directMagnet.contains('tr=')) {
        return directMagnet;
      }
      final buf = StringBuffer(directMagnet);
      for (final tr in _fallbackTrackers) {
        buf.write('&tr=${Uri.encodeComponent(tr)}');
      }
      return buf.toString();
    }
    final hash = (stream.infoHash ?? '').trim();
    final buf = StringBuffer('magnet:?xt=urn:btih:$hash');
    if (displayName != null && displayName.isNotEmpty) {
      buf.write('&dn=${Uri.encodeComponent(displayName)}');
    }
    final trackers = <String>{..._fallbackTrackers};
    for (final src in stream.sources) {
      if (src.startsWith('tracker:')) {
        trackers.add(src.substring('tracker:'.length));
      }
    }
    for (final tr in trackers) {
      buf.write('&tr=${Uri.encodeComponent(tr)}');
    }
    return buf.toString();
  }

  bool isTmdbAddon(StremioAddon addon) =>
      addon.id.startsWith('tmdb-addon') ||
      addon.baseUrl.contains('tmdb.elfhosted.com') ||
      addon.baseUrl.contains('tmdb-addon');

  Future<Map<String, dynamic>> _getJson(
    String url, {
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final req = await client.getUrl(Uri.parse(url)).timeout(timeout);
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final resp = await req.close().timeout(timeout);
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw HttpException('HTTP ${resp.statusCode}', uri: Uri.parse(url));
      }
      final body = await resp.transform(utf8.decoder).join().timeout(timeout);
      return jsonDecode(body) as Map<String, dynamic>;
    } finally {
      client.close(force: true);
    }
  }

  Future<StremioAddon> fetchManifest(String rawUrl) async {
    final manifestUrl = normalizeManifestUrl(rawUrl);
    final json = await _getJson(manifestUrl);
    final baseUrl = manifestUrl.replaceFirst(RegExp(r'/manifest\.json$'), '');

    final rawResources = json['resources'] as List<dynamic>? ?? [];
    final resources = <String>[];
    for (final r in rawResources) {
      if (r is String) {
        resources.add(r);
      } else if (r is Map<String, dynamic> && r['name'] != null) {
        resources.add(r['name'].toString());
      }
    }

    final types = (json['types'] as List<dynamic>? ?? [])
        .map((e) => e.toString())
        .toList();

    return StremioAddon(
      id: json['id']?.toString() ?? manifestUrl,
      name: json['name']?.toString() ?? 'Stremio Addon',
      description: json['description']?.toString() ?? '',
      manifestUrl: manifestUrl,
      baseUrl: baseUrl,
      resources: resources,
      types: types,
      enabled: true,
      isBuiltIn: false,
    );
  }

  Future<List<CatalogItem>> fetchCatalog(
    StremioAddon addon,
    String type,
    String catalogId, {
    String? search,
    String? genre,
    int? skip,
  }) async {
    final extras = <String>[];
    if (genre != null && genre.trim().isNotEmpty) {
      extras.add('genre=${Uri.encodeComponent(genre.trim())}');
    }
    if (search != null && search.trim().isNotEmpty) {
      extras.add('search=${Uri.encodeComponent(search.trim())}');
    }
    if (skip != null && skip > 0) {
      extras.add('skip=$skip');
    }
    final extraPath = extras.isEmpty ? '' : '/${extras.join('&')}';
    final url = '${addon.baseUrl}/catalog/$type/$catalogId$extraPath.json';
    final json = await _getJson(url);
    final metas = json['metas'] as List<dynamic>? ?? [];
    return metas
        .map((e) => CatalogItem.fromJson(e as Map<String, dynamic>))
        .where((item) => item.id.isNotEmpty && item.name.isNotEmpty)
        .toList();
  }

  Future<List<CatalogItem>> searchCatalogs(
    List<StremioAddon> addons,
    String query, {
    String? typeFilter,
  }) async {
    final active = addons
        .where((a) => a.enabled && a.supportsResource('catalog'))
        .toList();
    final futures = <Future<List<CatalogItem>>>[];
    final types = typeFilter != null ? [typeFilter] : ['movie', 'series'];

    for (final addon in active) {
      final searchCatId = isTmdbAddon(addon) ? 'tmdb.search' : 'top';
      for (final t in types) {
        if (!addon.supportsType(t)) continue;
        futures.add(
          fetchCatalog(addon, t, searchCatId, search: query)
              .catchError((_) => <CatalogItem>[]),
        );
      }
    }

    final lists = await Future.wait(futures);
    final seen = <String>{};
    final merged = <CatalogItem>[];
    for (final list in lists) {
      for (final item in list) {
        final key = '${item.type}:${item.id}';
        if (seen.add(key)) merged.add(item);
      }
    }
    return merged;
  }

  Future<CatalogMeta?> fetchMeta(
    List<StremioAddon> addons,
    String type,
    String id,
  ) async {
    final active = addons
        .where((a) =>
            a.enabled && a.supportsResource('meta') && a.supportsType(type))
        .toList();
    for (final addon in active) {
      try {
        final url =
            '${addon.baseUrl}/meta/$type/${Uri.encodeComponent(id)}.json';
        final json = await _getJson(url);
        final meta = json['meta'];
        if (meta is Map<String, dynamic>) {
          return CatalogMeta.fromJson(meta);
        }
      } catch (_) {}
    }
    return null;
  }

  Future<List<StremioStream>> fetchStreams(
    List<StremioAddon> addons,
    String type,
    String id,
  ) async {
    final active = addons
        .where((a) =>
            a.enabled && a.supportsResource('stream') && a.supportsType(type))
        .toList();
    if (active.isEmpty) return [];

    final futures = active.map((addon) async {
      try {
        final url =
            '${addon.baseUrl}/stream/$type/${Uri.encodeComponent(id)}.json';
        final json = await _getJson(url, timeout: const Duration(seconds: 8));
        final raw = json['streams'] as List<dynamic>? ?? [];
        return raw
            .map((e) => StremioStream.fromJson(
                  e as Map<String, dynamic>,
                  addon.name,
                ))
            .where((s) => s.isTorrent || s.isDirect)
            .toList();
      } catch (_) {
        return <StremioStream>[];
      }
    });

    final results = await Future.wait(futures);
    return results.expand((e) => e).toList();
  }
}
