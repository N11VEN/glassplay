import 'package:flutter_test/flutter_test.dart';
import 'package:glassplay/core/db/playback_db.dart';
import 'package:glassplay/core/rust/rust_models.dart';
import 'package:glassplay/core/services/jacred_service.dart';
import 'package:glassplay/core/services/ota_update_service.dart';
import 'package:glassplay/core/services/platform_service.dart';
import 'package:glassplay/core/services/stremio_service.dart';
import 'package:glassplay/core/services/subtitles_aniskip_service.dart';
import 'package:glassplay/core/theme/glass_theme.dart';
import 'package:media_kit/media_kit.dart';

void main() {
  test('TorrentInfo parses JSON payload', () {
    final info = TorrentInfo.fromJson({
      'id': 1,
      'info_hash': 'abcdef',
      'name': 'Test Series',
      'state': 'live',
      'progress_bytes': 1024,
      'total_bytes': 2048,
      'download_speed_bps': 500000,
      'upload_speed_bps': 10000,
      'peers_connected': 5,
      'peers_total': 12,
      'finished': false,
      'is_pinned': false,
      'files': [
        {
          'index': 0,
          'path': 'Season 1/Show.S01E01.1080p.mkv',
          'size_bytes': 2048,
          'downloaded_bytes': 1024,
          'meta': {
            'is_video': true,
            'series_key': 'test_series',
            'display_title': 'Test Series',
            'season': 1,
            'episode': 1,
            'resolution': '1080p',
            'hdr_tags': <String>[],
          },
        },
      ],
    });
    expect(info.videoFiles.length, 1);
    expect(info.videoFiles.first.meta.season, 1);
    expect(info.videoFiles.first.meta.episode, 1);
  });

  test('AppSettings serializes player prefs and auto-migrates tmdbRuAddon', () {
    const initial = AppSettings(
      glassMode: GlassQualityMode.oled,
      ramBufferMb: 256,
      hudOpacity: 0.55,
      hudAutoHideSec: 5,
      doubleTapSeekSec: 15,
      subtitleScale: 1.3,
      useExternalTorrServerForCatalog: true,
      addons: [StremioService.cinemetaAddon],
    );
    final restored = AppSettings.fromJson(initial.toJson());
    expect(restored.glassMode, GlassQualityMode.oled);
    expect(restored.hudOpacity, 0.55);
    expect(restored.hudAutoHideSec, 5);
    expect(restored.doubleTapSeekSec, 15);
    expect(restored.subtitleScale, 1.3);
    expect(restored.useExternalTorrServerForCatalog, true);
    expect(restored.addons.first.id, StremioService.tmdbRuAddon.id);
    expect(restored.addons.length, 2);
  });

  test('CatalogMeta extracts imdbId and Russian episode name', () {
    final meta = CatalogMeta.fromJson({
      'id': 'tmdb:79744',
      'imdb_id': 'tt7587890',
      'type': 'series',
      'name': 'Новичок',
      'videos': [
        {
          'id': 'tt7587890:1:1',
          'season': 1,
          'episode': 1,
          'title': '',
          'name': 'Пилот',
        },
      ],
    });
    expect(meta.effectiveStreamId, 'tt7587890');
    expect(meta.episodes.first.title, 'Пилот');
  });

  test('StremioService normalizes URLs and builds magnet links', () {
    expect(
      StremioService.normalizeManifestUrl('stremio://example.com/addon/'),
      'https://example.com/addon/manifest.json',
    );
    const stream = StremioStream(
      addonName: 'Test',
      name: '4K DV',
      title: 'Movie.2160p.mkv',
      infoHash: '0123456789abcdef0123456789abcdef01234567',
      sources: ['tracker:udp://custom.tracker:80/announce'],
    );
    final magnet = StremioService.buildMagnetUri(stream, displayName: 'Movie');
    expect(magnet, startsWith('magnet:?xt=urn:btih:0123456789abcdef'));
    expect(magnet, contains('dn=Movie'));
    expect(magnet, contains('custom.tracker'));
  });

  test('matchPreferredAudioTrack prioritizes Russian voiceover studio title', () {
    final tracks = [
      AudioTrack('1', 'Дубляж (Red Head Sound)', 'rus'),
      AudioTrack('2', 'LostFilm', 'rus'),
      AudioTrack('3', 'Original', 'eng'),
    ];
    const pref = SeriesPreference(
      seriesKey: 'severance',
      audioLang: 'rus',
      audioTitlePattern: 'LostFilm',
      subsEnabled: true,
      subLang: 'rus',
      subTitlePattern: 'Forced',
      updatedAt: 1,
    );
    expect(matchPreferredAudioTrack(tracks, pref)?.id, '2');

    final subs = [
      SubtitleTrack('1', 'Full', 'rus'),
      SubtitleTrack('2', 'Forced', 'rus'),
    ];
    expect(matchPreferredSubtitleTrack(subs, pref)?.id, '2');
  });

  test('UiFormFactor and WatchlistEntry serialize cleanly', () {
    const s = AppSettings(uiFormFactor: UiFormFactor.tv);
    final restored = AppSettings.fromJson(s.toJson());
    expect(restored.uiFormFactor, UiFormFactor.tv);

    const w = WatchlistEntry(
      itemKey: 'movie:tt123',
      id: 'tt123',
      type: 'movie',
      name: 'Дюна',
      imdbRating: '8.2',
      addedAt: 1000,
    );
    final w2 = WatchlistEntry.fromMap(w.toMap());
    expect(w2.itemKey, 'movie:tt123');
    expect(w2.name, 'Дюна');
    expect(w2.imdbRating, '8.2');
  });

  test('Material 3, UpscalerMode, JacRed settings and SkipInterval work', () {
    const s = AppSettings(
      designTheme: AppDesignTheme.material3,
      m3Accent: M3AccentPreset.amethyst,
      autoFrameRate: true,
      upscalerMode: UpscalerMode.anime4k,
      jacRedEnabled: false,
      jacRedUrl: 'https://custom.jacred.example',
      jacRedApiKey: 'jr_key',
    );
    final restored = AppSettings.fromJson({
      ...s.toJson(),
      'debrid_provider': 'realDebrid',
      'debrid_api_key': 'legacy',
    });
    expect(restored.designTheme, AppDesignTheme.material3);
    expect(restored.m3Accent, M3AccentPreset.amethyst);
    expect(restored.autoFrameRate, true);
    expect(restored.upscalerMode, UpscalerMode.anime4k);
    expect(restored.jacRedEnabled, false);
    expect(restored.jacRedUrl, 'https://custom.jacred.example');
    expect(restored.jacRedApiKey, 'jr_key');

    const op = SkipInterval(type: 'op', startSec: 12.0, endSec: 102.0);
    expect(op.contains(const Duration(seconds: 30)), true);
    expect(op.contains(const Duration(seconds: 5)), false);
    expect(op.contains(const Duration(seconds: 102)), false);
  });

  test('JacRedService ranks, deduplicates and converts to StremioStream', () {
    final raw = [
      {
        'tracker': 'rutor',
        'title': 'Дюна (2021) 1080p',
        'magnet': 'magnet:?xt=urn:btih:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
        'size': 5000000000,
        'sizeName': '4.66 GB',
        'sid': 45,
        'pir': 2,
        'relased': 2021,
        'quality': 1080,
        'videotype': 'hdr',
        'voices': ['Дубляж'],
        'seasons': <int>[],
        'types': ['movie'],
      },
      {
        'tracker': 'rutracker',
        'title': 'Дюна (2021) 2160p',
        'magnet': 'magnet:?xt=urn:btih:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
        'size': 20000000000,
        'sizeName': '18.6 GB',
        'sid': 120,
        'pir': 5,
        'relased': 2021,
        'quality': 2160,
        'videotype': 'dolbyvision',
        'voices': ['Дубляж', 'Red Head Sound'],
        'seasons': <int>[],
        'types': ['movie'],
      },
      {
        'tracker': 'kinozal',
        'title': 'Дюна сериал (2000)',
        'magnet': 'magnet:?xt=urn:btih:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
        'size': 3000000000,
        'sizeName': '2.8 GB',
        'sid': 300,
        'pir': 1,
        'relased': 2000,
        'quality': 720,
        'types': ['serial'],
      },
    ];

    final list = JacRedService.parseAndRank(raw, year: 2021, type: 'movie');
    expect(list.length, 1);
    expect(list.first.seeders, 120);
    expect(list.first.tracker, 'rutracker');

    final stream = list.first.toStremioStream();
    expect(stream.addonName, 'JacRed');
    expect(stream.isTorrent, true);
    expect(stream.name, contains('2160p DOLBYVISION'));
    expect(stream.title, startsWith('Озвучка: Дубляж, Red Head Sound'));
    expect(
      StremioService.buildMagnetUri(stream),
      contains('btih:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'),
    );
  });

  test('OtaUpdateService compares versions and parses GitHub release JSON', () {
    expect(OtaUpdateService.isNewerVersion('v1.0.2', '1.0.1'), true);
    expect(OtaUpdateService.isNewerVersion('1.10.0', '1.2.0'), true);
    expect(OtaUpdateService.isNewerVersion('1.0.1', '1.0.1'), false);
    expect(OtaUpdateService.isNewerVersion('1.0.0', '1.0.1'), false);

    final rel = OtaReleaseInfo.fromGitHubJson({
      'tag_name': 'v1.0.2',
      'name': 'GlassPlay v1.0.2',
      'body': '- Исправлен баг',
      'assets': [
        {
          'name': 'glassplay-v1.0.2-universal.apk',
          'size': 90000000,
          'browser_download_url': 'https://example.com/uni.apk',
        },
        {
          'name': 'glassplay-v1.0.2-arm64.apk',
          'size': 68400000,
          'browser_download_url': 'https://example.com/arm64.apk',
        },
      ],
    });
    expect(rel, isNotNull);
    expect(rel!.versionName, '1.0.2');
    expect(rel.apkName, 'glassplay-v1.0.2-arm64.apk');
    expect(rel.apkUrl, 'https://example.com/arm64.apk');
    expect(rel.apkSizeBytes, 68400000);

    const s = AppSettings(autoCheckUpdates: false, updateRepo: 'user/repo');
    final s2 = AppSettings.fromJson(s.toJson());
    expect(s2.autoCheckUpdates, false);
    expect(s2.updateRepo, 'user/repo');
  });

  test('computeRecommendedCache adapts to low-end TV, mid-range phone and flagship', () {
    const lowTv = DeviceCapabilities(
      totalRamMb: 2048,
      availRamMb: 600,
      isLowRam: true,
      totalStorageMb: 8192,
      freeStorageMb: 1500,
      isTv: true,
    );
    final lowRec = computeRecommendedCache(lowTv);
    expect(lowRec.ramBufferMb, 32);
    expect(lowRec.diskCacheLimitMb, 512);

    const midPhone = DeviceCapabilities(
      totalRamMb: 6144,
      availRamMb: 2400,
      isLowRam: false,
      totalStorageMb: 131072,
      freeStorageMb: 25600,
      isTv: false,
    );
    final midRec = computeRecommendedCache(midPhone);
    expect(midRec.ramBufferMb, 128);
    expect(midRec.diskCacheLimitMb, 4096);

    const flagship = DeviceCapabilities(
      totalRamMb: 12288,
      availRamMb: 5500,
      isLowRam: false,
      totalStorageMb: 524288,
      freeStorageMb: 184320,
      isTv: false,
    );
    final flagRec = computeRecommendedCache(flagship);
    expect(flagRec.ramBufferMb, 256);
    expect(flagRec.diskCacheLimitMb, 8192);

    const s = AppSettings(autoCacheSizing: false);
    final s2 = AppSettings.fromJson(s.toJson());
    expect(s2.autoCacheSizing, false);

    const item = CatalogItem(
      id: 'tt15239678',
      type: 'movie',
      name: 'Дюна: Часть вторая',
      poster: 'https://example.com/p.jpg',
      releaseInfo: '2024',
      imdbRating: '8.5',
      genres: ['фантастика', 'боевик'],
    );
    final item2 = CatalogItem.fromJson(item.toJson());
    expect(item2.id, item.id);
    expect(item2.name, item.name);
    expect(item2.yearInt, 2024);
    expect(item2.genres, ['фантастика', 'боевик']);
  });
}
