class ParsedMediaMeta {
  final bool isVideo;
  final String seriesKey;
  final String displayTitle;
  final int? season;
  final int? episode;
  final String? resolution;
  final List<String> hdrTags;
  final String? videoCodec;
  final String? releaseGroup;

  const ParsedMediaMeta({
    required this.isVideo,
    required this.seriesKey,
    required this.displayTitle,
    this.season,
    this.episode,
    this.resolution,
    this.hdrTags = const [],
    this.videoCodec,
    this.releaseGroup,
  });

  factory ParsedMediaMeta.fromJson(Map<String, dynamic> json) {
    return ParsedMediaMeta(
      isVideo: json['is_video'] as bool? ?? false,
      seriesKey: json['series_key'] as String? ?? '',
      displayTitle: json['display_title'] as String? ?? '',
      season: json['season'] as int?,
      episode: json['episode'] as int?,
      resolution: json['resolution'] as String?,
      hdrTags: (json['hdr_tags'] as List<dynamic>? ?? [])
          .map((e) => e.toString())
          .toList(),
      videoCodec: json['video_codec'] as String?,
      releaseGroup: json['release_group'] as String?,
    );
  }
}

class TorrentFileInfo {
  final int index;
  final String path;
  final int sizeBytes;
  final int downloadedBytes;
  final ParsedMediaMeta meta;

  const TorrentFileInfo({
    required this.index,
    required this.path,
    required this.sizeBytes,
    required this.downloadedBytes,
    required this.meta,
  });

  factory TorrentFileInfo.fromJson(Map<String, dynamic> json) {
    return TorrentFileInfo(
      index: json['index'] as int? ?? 0,
      path: json['path'] as String? ?? '',
      sizeBytes: json['size_bytes'] as int? ?? 0,
      downloadedBytes: json['downloaded_bytes'] as int? ?? 0,
      meta: ParsedMediaMeta.fromJson(
        (json['meta'] as Map<String, dynamic>?) ?? const {},
      ),
    );
  }

  String get fileName => path.split('/').last;
}

class TorrentInfo {
  final int id;
  final String infoHash;
  final String name;
  final String state;
  final int progressBytes;
  final int totalBytes;
  final int downloadSpeedBps;
  final int uploadSpeedBps;
  final int peersConnected;
  final int peersTotal;
  final bool finished;
  final bool isPinned;
  final String? error;
  final List<TorrentFileInfo> files;

  const TorrentInfo({
    required this.id,
    required this.infoHash,
    required this.name,
    required this.state,
    required this.progressBytes,
    required this.totalBytes,
    required this.downloadSpeedBps,
    required this.uploadSpeedBps,
    required this.peersConnected,
    required this.peersTotal,
    required this.finished,
    required this.isPinned,
    this.error,
    required this.files,
  });

  factory TorrentInfo.fromJson(Map<String, dynamic> json) {
    return TorrentInfo(
      id: json['id'] as int? ?? 0,
      infoHash: json['info_hash'] as String? ?? '',
      name: json['name'] as String? ?? '',
      state: json['state'] as String? ?? 'initializing',
      progressBytes: json['progress_bytes'] as int? ?? 0,
      totalBytes: json['total_bytes'] as int? ?? 0,
      downloadSpeedBps: json['download_speed_bps'] as int? ?? 0,
      uploadSpeedBps: json['upload_speed_bps'] as int? ?? 0,
      peersConnected: json['peers_connected'] as int? ?? 0,
      peersTotal: json['peers_total'] as int? ?? 0,
      finished: json['finished'] as bool? ?? false,
      isPinned: json['is_pinned'] as bool? ?? false,
      error: json['error'] as String?,
      files: (json['files'] as List<dynamic>? ?? [])
          .map((e) => TorrentFileInfo.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }

  List<TorrentFileInfo> get videoFiles =>
      files.where((f) => f.meta.isVideo).toList();
}

class CachePolicy {
  final int ramBufferMb;
  final int diskCacheLimitMb;
  final bool autoClearOnExit;

  const CachePolicy({
    this.ramBufferMb = 128,
    this.diskCacheLimitMb = 4096,
    this.autoClearOnExit = false,
  });

  Map<String, dynamic> toJson() => {
        'ram_buffer_mb': ramBufferMb,
        'disk_cache_limit_mb': diskCacheLimitMb,
        'auto_clear_on_exit': autoClearOnExit,
      };
}

class CacheStats {
  final int ramUsedBytes;
  final int ramLimitBytes;
  final int diskCacheBytes;
  final int diskLimitBytes;
  final int offlineBytes;
  final int pinnedCount;

  const CacheStats({
    required this.ramUsedBytes,
    required this.ramLimitBytes,
    required this.diskCacheBytes,
    required this.diskLimitBytes,
    required this.offlineBytes,
    required this.pinnedCount,
  });

  factory CacheStats.fromJson(Map<String, dynamic> json) {
    return CacheStats(
      ramUsedBytes: json['ram_used_bytes'] as int? ?? 0,
      ramLimitBytes: json['ram_limit_bytes'] as int? ?? 0,
      diskCacheBytes: json['disk_cache_bytes'] as int? ?? 0,
      diskLimitBytes: json['disk_limit_bytes'] as int? ?? 0,
      offlineBytes: json['offline_bytes'] as int? ?? 0,
      pinnedCount: json['pinned_count'] as int? ?? 0,
    );
  }
}

class TorrServerConfig {
  final bool enabled;
  final String baseUrl;
  final String? username;
  final String? password;

  const TorrServerConfig({
    this.enabled = false,
    this.baseUrl = '',
    this.username,
    this.password,
  });

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'base_url': baseUrl,
        'username': username,
        'password': password,
      };
}

class TorrServerFileStat {
  final int id;
  final String path;
  final int length;

  const TorrServerFileStat({
    required this.id,
    required this.path,
    required this.length,
  });

  factory TorrServerFileStat.fromJson(Map<String, dynamic> json) {
    return TorrServerFileStat(
      id: json['id'] as int? ?? 0,
      path: json['path'] as String? ?? '',
      length: json['length'] as int? ?? 0,
    );
  }
}

class TorrServerTorrent {
  final String hash;
  final String title;
  final String? poster;
  final int torrentSize;
  final List<TorrServerFileStat> fileStats;

  const TorrServerTorrent({
    required this.hash,
    required this.title,
    this.poster,
    required this.torrentSize,
    required this.fileStats,
  });

  factory TorrServerTorrent.fromJson(Map<String, dynamic> json) {
    return TorrServerTorrent(
      hash: json['hash'] as String? ?? '',
      title: json['title'] as String? ?? '',
      poster: json['poster'] as String?,
      torrentSize: json['torrent_size'] as int? ?? 0,
      fileStats: (json['file_stats'] as List<dynamic>? ?? [])
          .map((e) => TorrServerFileStat.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }
}
