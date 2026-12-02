import 'package:media_kit/media_kit.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

class PlaybackEntry {
  final String mediaKey;
  final String title;
  final String? subtitle;
  final String? posterUrl;
  final String sourceType; // torrent | torrserver | local | stremio
  final String sourceUri;
  final int? torrentId;
  final int? fileIdx;
  final String? seriesKey;
  final int? season;
  final int? episode;
  final int positionMs;
  final int durationMs;
  final bool completed;
  final int updatedAt;

  const PlaybackEntry({
    required this.mediaKey,
    required this.title,
    this.subtitle,
    this.posterUrl,
    required this.sourceType,
    required this.sourceUri,
    this.torrentId,
    this.fileIdx,
    this.seriesKey,
    this.season,
    this.episode,
    this.positionMs = 0,
    this.durationMs = 0,
    this.completed = false,
    required this.updatedAt,
  });

  double get progress =>
      durationMs > 0 ? (positionMs / durationMs).clamp(0.0, 1.0) : 0.0;

  Map<String, dynamic> toMap() => {
        'media_key': mediaKey,
        'title': title,
        'subtitle': subtitle,
        'poster_url': posterUrl,
        'source_type': sourceType,
        'source_uri': sourceUri,
        'torrent_id': torrentId,
        'file_idx': fileIdx,
        'series_key': seriesKey,
        'season': season,
        'episode': episode,
        'position_ms': positionMs,
        'duration_ms': durationMs,
        'completed': completed ? 1 : 0,
        'updated_at': updatedAt,
      };

  factory PlaybackEntry.fromMap(Map<String, dynamic> m) => PlaybackEntry(
        mediaKey: m['media_key'] as String,
        title: m['title'] as String,
        subtitle: m['subtitle'] as String?,
        posterUrl: m['poster_url'] as String?,
        sourceType: m['source_type'] as String,
        sourceUri: m['source_uri'] as String,
        torrentId: m['torrent_id'] as int?,
        fileIdx: m['file_idx'] as int?,
        seriesKey: m['series_key'] as String?,
        season: m['season'] as int?,
        episode: m['episode'] as int?,
        positionMs: m['position_ms'] as int? ?? 0,
        durationMs: m['duration_ms'] as int? ?? 0,
        completed: (m['completed'] as int? ?? 0) == 1,
        updatedAt: m['updated_at'] as int? ?? 0,
      );
}

class SeriesPreference {
  final String seriesKey;
  final String? audioLang;
  final String? audioTitlePattern;
  final String? subLang;
  final String? subTitlePattern;
  final bool subsEnabled;
  final int updatedAt;

  const SeriesPreference({
    required this.seriesKey,
    this.audioLang,
    this.audioTitlePattern,
    this.subLang,
    this.subTitlePattern,
    this.subsEnabled = false,
    required this.updatedAt,
  });

  Map<String, dynamic> toMap() => {
        'series_key': seriesKey,
        'audio_lang': audioLang,
        'audio_title_pattern': audioTitlePattern,
        'sub_lang': subLang,
        'sub_title_pattern': subTitlePattern,
        'subs_enabled': subsEnabled ? 1 : 0,
        'updated_at': updatedAt,
      };

  factory SeriesPreference.fromMap(Map<String, dynamic> m) => SeriesPreference(
        seriesKey: m['series_key'] as String,
        audioLang: m['audio_lang'] as String?,
        audioTitlePattern: m['audio_title_pattern'] as String?,
        subLang: m['sub_lang'] as String?,
        subTitlePattern: m['sub_title_pattern'] as String?,
        subsEnabled: (m['subs_enabled'] as int? ?? 0) == 1,
        updatedAt: m['updated_at'] as int? ?? 0,
      );
}

AudioTrack? matchPreferredAudioTrack(
  List<AudioTrack> tracks,
  SeriesPreference pref,
) {
  final real = tracks.where((t) => t.id != 'auto' && t.id != 'no').toList();
  if (real.isEmpty) return null;

  final pat = pref.audioTitlePattern?.trim().toLowerCase();
  if (pat != null && pat.isNotEmpty) {
    for (final t in real) {
      final title = (t.title ?? '').toLowerCase();
      if (title.isNotEmpty && (title == pat || title.contains(pat) || pat.contains(title))) {
        return t;
      }
    }
  }

  final lang = pref.audioLang?.trim().toLowerCase();
  if (lang != null && lang.isNotEmpty) {
    for (final t in real) {
      if ((t.language ?? '').toLowerCase() == lang) {
        return t;
      }
    }
  }
  return null;
}

SubtitleTrack? matchPreferredSubtitleTrack(
  List<SubtitleTrack> tracks,
  SeriesPreference pref,
) {
  if (!pref.subsEnabled) {
    return SubtitleTrack.no();
  }
  final real = tracks.where((t) => t.id != 'auto' && t.id != 'no').toList();
  if (real.isEmpty) return null;

  final pat = pref.subTitlePattern?.trim().toLowerCase();
  if (pat != null && pat.isNotEmpty) {
    for (final t in real) {
      final title = (t.title ?? '').toLowerCase();
      if (title.isNotEmpty && (title == pat || title.contains(pat) || pat.contains(title))) {
        return t;
      }
    }
  }

  final lang = pref.subLang?.trim().toLowerCase();
  if (lang != null && lang.isNotEmpty) {
    for (final t in real) {
      if ((t.language ?? '').toLowerCase() == lang) {
        return t;
      }
    }
  }
  return null;
}

class WatchlistEntry {
  final String itemKey;
  final String id;
  final String type;
  final String name;
  final String? poster;
  final String? background;
  final String? releaseInfo;
  final String? imdbRating;
  final String? description;
  final int addedAt;

  const WatchlistEntry({
    required this.itemKey,
    required this.id,
    required this.type,
    required this.name,
    this.poster,
    this.background,
    this.releaseInfo,
    this.imdbRating,
    this.description,
    required this.addedAt,
  });

  Map<String, dynamic> toMap() => {
        'item_key': itemKey,
        'id': id,
        'type': type,
        'name': name,
        'poster': poster,
        'background': background,
        'release_info': releaseInfo,
        'imdb_rating': imdbRating,
        'description': description,
        'added_at': addedAt,
      };

  factory WatchlistEntry.fromMap(Map<String, dynamic> m) => WatchlistEntry(
        itemKey: m['item_key'] as String,
        id: m['id'] as String,
        type: m['type'] as String,
        name: m['name'] as String,
        poster: m['poster'] as String?,
        background: m['background'] as String?,
        releaseInfo: m['release_info'] as String?,
        imdbRating: m['imdb_rating'] as String?,
        description: m['description'] as String?,
        addedAt: m['added_at'] as int? ?? 0,
      );
}

class PlaybackDb {
  PlaybackDb._();
  static final PlaybackDb instance = PlaybackDb._();

  Database? _db;

  Future<Database> _open() async {
    if (_db != null) return _db!;
    final dbDir = await getDatabasesPath();
    final dbPath = p.join(dbDir, 'glassplay_v1.db');
    _db = await openDatabase(
      dbPath,
      version: 2,
      onCreate: (db, _) async {
        await db.execute('''
          CREATE TABLE playback_history (
            media_key TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            subtitle TEXT,
            poster_url TEXT,
            source_type TEXT NOT NULL,
            source_uri TEXT NOT NULL,
            torrent_id INTEGER,
            file_idx INTEGER,
            series_key TEXT,
            season INTEGER,
            episode INTEGER,
            position_ms INTEGER NOT NULL DEFAULT 0,
            duration_ms INTEGER NOT NULL DEFAULT 0,
            completed INTEGER NOT NULL DEFAULT 0,
            updated_at INTEGER NOT NULL
          )
        ''');
        await db.execute(
          'CREATE INDEX idx_history_updated ON playback_history(updated_at DESC)',
        );
        await db.execute('''
          CREATE TABLE series_preferences (
            series_key TEXT PRIMARY KEY,
            audio_lang TEXT,
            audio_title_pattern TEXT,
            sub_lang TEXT,
            sub_title_pattern TEXT,
            subs_enabled INTEGER NOT NULL DEFAULT 0,
            updated_at INTEGER NOT NULL
          )
        ''');
        await _createWatchlistTable(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await _createWatchlistTable(db);
        }
      },
    );
    return _db!;
  }

  Future<void> _createWatchlistTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS watchlist (
        item_key TEXT PRIMARY KEY,
        id TEXT NOT NULL,
        type TEXT NOT NULL,
        name TEXT NOT NULL,
        poster TEXT,
        background TEXT,
        release_info TEXT,
        imdb_rating TEXT,
        description TEXT,
        added_at INTEGER NOT NULL
      )
    ''');
  }

  Future<void> upsertHistory(PlaybackEntry entry) async {
    final db = await _open();
    await db.insert(
      'playback_history',
      entry.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<PlaybackEntry?> getHistory(String mediaKey) async {
    final db = await _open();
    final rows = await db.query(
      'playback_history',
      where: 'media_key = ?',
      whereArgs: [mediaKey],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return PlaybackEntry.fromMap(rows.first);
  }

  Future<List<PlaybackEntry>> getRecentHistory({int limit = 15}) async {
    final db = await _open();
    final rows = await db.query(
      'playback_history',
      orderBy: 'updated_at DESC',
      limit: limit,
    );
    return rows.map(PlaybackEntry.fromMap).toList();
  }

  Future<void> deleteHistory(String mediaKey) async {
    final db = await _open();
    await db.delete(
      'playback_history',
      where: 'media_key = ?',
      whereArgs: [mediaKey],
    );
  }

  Future<void> upsertSeriesPref(SeriesPreference pref) async {
    final db = await _open();
    await db.insert(
      'series_preferences',
      pref.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<SeriesPreference?> getSeriesPref(String seriesKey) async {
    final db = await _open();
    final rows = await db.query(
      'series_preferences',
      where: 'series_key = ?',
      whereArgs: [seriesKey],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return SeriesPreference.fromMap(rows.first);
  }

  Future<bool> isInWatchlist(String itemKey) async {
    final db = await _open();
    final rows = await db.query(
      'watchlist',
      columns: ['item_key'],
      where: 'item_key = ?',
      whereArgs: [itemKey],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  Future<bool> toggleWatchlist(WatchlistEntry entry) async {
    final db = await _open();
    final exists = await isInWatchlist(entry.itemKey);
    if (exists) {
      await db.delete(
        'watchlist',
        where: 'item_key = ?',
        whereArgs: [entry.itemKey],
      );
      return false;
    } else {
      await db.insert(
        'watchlist',
        entry.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      return true;
    }
  }

  Future<List<WatchlistEntry>> getWatchlist({int limit = 40}) async {
    final db = await _open();
    final rows = await db.query(
      'watchlist',
      orderBy: 'added_at DESC',
      limit: limit,
    );
    return rows.map(WatchlistEntry.fromMap).toList();
  }
}
