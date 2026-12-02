import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/db/playback_db.dart';
import '../../core/rust/rust_bridge.dart';
import '../../core/rust/rust_models.dart';
import '../../core/services/ota_update_service.dart';
import '../../core/services/platform_service.dart';
import '../../core/services/player_engine.dart';
import '../../core/services/stremio_service.dart';
import '../../core/theme/glass_theme.dart';
import '../widgets/liquid_glass.dart';
import '../widgets/ota_update_dialog.dart';
import 'catalog_screen.dart';
import 'media_detail_screen.dart';
import 'player_screen.dart';
import 'settings_screen.dart';
import 'torrent_detail_screen.dart';

class HomeScreen extends StatefulWidget {
  final SettingsController settings;
  final int? httpPort;
  final String? initError;
  final bool hardwareIsTv;

  const HomeScreen({
    super.key,
    required this.settings,
    this.httpPort,
    this.initError,
    this.hardwareIsTv = false,
  });

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  int _tabIndex = 0;
  final Set<int> _visitedTabs = {0};
  int? _httpPort;
  String? _initError;
  bool _hardwareIsTv = false;
  bool _coreReady = false;
  List<TorrentInfo> _torrents = const [];
  List<PlaybackEntry> _history = const [];
  List<WatchlistEntry> _watchlist = const [];
  CacheStats? _cacheStats;
  List<TorrServerTorrent> _tsTorrents = const [];
  String? _tsError;
  bool _busy = false;
  bool _updateChecked = false;
  Timer? _pollTimer;
  StreamSubscription<String>? _intentSub;

  @override
  void initState() {
    super.initState();
    _httpPort = widget.httpPort;
    _initError = widget.initError;
    _hardwareIsTv = widget.hardwareIsTv;
    _coreReady = widget.httpPort != null || widget.initError != null;
    WidgetsBinding.instance.addObserver(this);
    _refresh();
    _startPolling();
    _checkInitialIntent();
    _intentSub = PlatformService.instance.intentUriStream.listen(_handleUri);
    _bootCoreAsync();
    Future.delayed(const Duration(seconds: 3), _checkUpdatesSilently);
  }

  Future<void> _bootCoreAsync() async {
    if (_coreReady) return;
    try {
      final caps = await PlatformService.instance.getDeviceCapabilities();
      final isTv = caps?.isTv ?? await PlatformService.instance.isAndroidTv();
      if (mounted) setState(() => _hardwareIsTv = isTv);

      if (caps != null && widget.settings.settings.autoCacheSizing) {
        final rec = computeRecommendedCache(caps);
        if (rec.ramBufferMb != widget.settings.settings.ramBufferMb ||
            rec.diskCacheLimitMb != widget.settings.settings.diskCacheLimitMb) {
          await widget.settings.update(
            widget.settings.settings.copyWith(
              ramBufferMb: rec.ramBufferMb,
              diskCacheLimitMb: rec.diskCacheLimitMb,
            ),
            syncRust: false,
          );
        }
      }

      final cacheDir = await getTemporaryDirectory();
      final results = await Future.wait<dynamic>([
        PlayerEngine.prepareShaders(),
        RustBridge.instance.init(
          '${cacheDir.path}/glassplay',
          policy: widget.settings.settings.toCachePolicy(),
        ),
        OtaUpdateService.instance.cleanupDownloadedApks(),
      ]);
      final port = results[1] as int;
      await RustBridge.instance
          .torrServerConfigure(widget.settings.settings.torrServer);
      if (!mounted) return;
      setState(() {
        _httpPort = port;
        _coreReady = true;
      });
      _refresh();
    } catch (e) {
      if (mounted) {
        setState(() {
          _initError = e.toString();
          _coreReady = true;
        });
      }
    }
  }

  Future<void> _ensureTorrentForegroundService({String subtitle = 'Торрент-движок активен'}) async {
    if (!_hardwareIsTv) {
      await PlatformService.instance.requestNotificationPermission();
    }
    await PlatformService.instance.startTorrentService(
      title: 'GlassPlay',
      subtitle: subtitle,
    );
  }

  Future<void> _checkUpdatesSilently() async {
    if (!mounted || _updateChecked) return;
    _updateChecked = true;
    final s = widget.settings.settings;
    if (!s.autoCheckUpdates || s.updateRepo.trim().isEmpty) return;
    try {
      final res =
          await OtaUpdateService.instance.checkForUpdate(repo: s.updateRepo);
      if (!mounted || !res.hasUpdate || res.release == null) return;
      await showOtaUpdateDialog(
        context,
        release: res.release!,
        currentVersion: res.currentVersion,
        mode: s.glassMode,
      );
    } catch (_) {}
  }

  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      if (_tabIndex == 1 || (_tabIndex == 3 && _torrents.isNotEmpty)) {
        _refresh();
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      Future.delayed(const Duration(milliseconds: 400), () {
        if (mounted) {
          if (_tabIndex == 1) _refresh();
          _startPolling();
        }
      });
    } else {
      _pollTimer?.cancel();
      _pollTimer = null;
    }
  }

  Future<void> _checkInitialIntent() async {
    final initial = await PlatformService.instance.getInitialIntent();
    if (initial != null && initial.isNotEmpty) {
      await _handleUri(initial);
    }
  }

  Future<void> _refresh() async {
    try {
      final hist = await PlaybackDb.instance.getRecentHistory(limit: 12);
      final watch = await PlaybackDb.instance.getWatchlist(limit: 30);
      if (RustBridge.instance.httpPort != null) {
        final hadTorrents = _torrents.isNotEmpty;
        final list = await RustBridge.instance.listTorrents();
        final stats = await RustBridge.instance.getCacheStats();
        if (hadTorrents && list.isEmpty) {
          PlatformService.instance.stopTorrentService();
        }
        if (!mounted) return;
        setState(() {
          _history = hist;
          _watchlist = watch;
          _torrents = list;
          _cacheStats = stats;
        });
      } else if (mounted) {
        setState(() {
          _history = hist;
          _watchlist = watch;
        });
      }
    } catch (_) {}
  }

  Future<void> _refreshTorrServer() async {
    final cfg = widget.settings.settings.torrServer;
    if (!cfg.enabled || cfg.baseUrl.isEmpty) return;
    try {
      final list = await RustBridge.instance.torrServerList();
      if (mounted) {
        setState(() {
          _tsTorrents = list;
          _tsError = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _tsError = e.toString());
    }
  }

  Future<void> _handleUri(String uri) async {
    if (uri.startsWith('magnet:')) {
      await _addMagnet(uri);
    } else if (uri.endsWith('.torrent') || uri.startsWith('content://')) {
      final bytes = await PlatformService.instance.readContentUriBytes(uri);
      if (bytes != null && bytes.isNotEmpty) {
        setState(() => _busy = true);
        try {
          await _ensureTorrentForegroundService();
          final info = await RustBridge.instance.addTorrentBytes(bytes);
          await _refresh();
          if (mounted) _openTorrentDetail(info);
        } finally {
          if (mounted) setState(() => _busy = false);
        }
      }
    }
  }

  Future<void> _addMagnet(String uri) async {
    final trimmed = uri.trim();
    if (trimmed.isEmpty) return;
    setState(() => _busy = true);
    try {
      await _ensureTorrentForegroundService();
      final info = await RustBridge.instance.addMagnet(trimmed);
      await _refresh();
      if (mounted) _openTorrentDetail(info);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Ошибка magnet: $e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickTorrentFile() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['torrent'],
    );
    if (files.isEmpty) return;
    final path = files.first.path;
    if (path == null) return;
    final bytes = await File(path).readAsBytes();
    setState(() => _busy = true);
    try {
      await _ensureTorrentForegroundService();
      final info = await RustBridge.instance.addTorrentBytes(bytes);
      await _refresh();
      if (mounted) _openTorrentDetail(info);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Ошибка .torrent: $e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickLocalVideo() async {
    final files = await FilePicker.pickFiles(type: FileType.video);
    if (files.isEmpty || !mounted) return;
    final path = files.first.path;
    if (path == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PlayerScreen(
          title: path.split('/').last,
          url: path,
          mediaKey: 'local:$path',
          sourceType: 'local',
          sourceUri: path,
          settings: widget.settings,
        ),
      ),
    );
    _refresh();
  }

  Future<void> _resumeHistory(PlaybackEntry entry) async {
    if (entry.sourceType == 'local' ||
        entry.sourceType == 'stremio' ||
        entry.sourceType == 'torrserver') {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => PlayerScreen(
            title: entry.title,
            url: entry.sourceUri,
            mediaKey: entry.mediaKey,
            seriesKey: entry.seriesKey,
            posterUrl: entry.posterUrl,
            sourceType: entry.sourceType,
            sourceUri: entry.sourceUri,
            settings: widget.settings,
          ),
        ),
      );
      _refresh();
      return;
    }

    if (entry.sourceType == 'torrent') {
      final matching = _torrents
          .where((t) =>
              t.infoHash.toLowerCase() == entry.sourceUri.toLowerCase() ||
              t.id == entry.torrentId)
          .toList();
      if (matching.isNotEmpty) {
        final t = matching.first;
        final videos = t.videoFiles;
        final idx = videos.indexWhere((f) => f.index == entry.fileIdx);
        if (idx >= 0) {
          final file = videos[idx];
          final url = await RustBridge.instance.getStreamUrl(t.id, file.index);
          if (!mounted) return;
          await Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => PlayerScreen(
                title: file.fileName,
                url: url,
                torrentId: t.id,
                fileIdx: file.index,
                playlist: videos,
                currentPlaylistIndex: idx,
                meta: file.meta,
                mediaKey: entry.mediaKey,
                seriesKey: entry.seriesKey ?? file.meta.seriesKey,
                posterUrl: entry.posterUrl,
                sourceType: 'torrent',
                sourceUri: t.infoHash,
                settings: widget.settings,
              ),
            ),
          );
          _refresh();
          return;
        }
      }

      if (entry.sourceUri.length == 40) {
        final magnet = 'magnet:?xt=urn:btih:${entry.sourceUri}';
        await _addMagnet(magnet);
      }
    }
  }

  void _openTorrentDetail(TorrentInfo info) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => TorrentDetailScreen(
          initialTorrent: info,
          settings: widget.settings,
        ),
      ),
    );
  }

  Future<void> _showMagnetDialog() async {
    final ctrl = TextEditingController();
    final mode = widget.settings.settings.glassMode;
    await showLiquidGlassSheet(
      context: context,
      mode: mode,
      builder: (ctx) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'Добавить Magnet-ссылку',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: ctrl,
            maxLines: 3,
            minLines: 1,
            decoration: const InputDecoration(
              hintText: 'magnet:?xt=urn:btih:...',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              LiquidGlassPill(
                mode: mode,
                onTap: () async {
                  final clip = await Clipboard.getData(Clipboard.kTextPlain);
                  if (clip?.text != null) {
                    ctrl.text = clip!.text!.trim();
                  }
                },
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.content_paste_rounded, size: 15),
                    SizedBox(width: 6),
                    Text('Вставить', style: TextStyle(fontSize: 12.5)),
                  ],
                ),
              ),
              const Spacer(),
              FilledButton(
                onPressed: () {
                  final val = ctrl.text;
                  Navigator.of(ctx).pop();
                  _addMagnet(val);
                },
                child: const Text('Открыть'),
              ),
            ],
          ),
        ],
      ),
    );
    ctrl.dispose();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pollTimer?.cancel();
    _intentSub?.cancel();
    super.dispose();
  }

  void _selectTab(int idx) {
    setState(() {
      _tabIndex = idx;
      _visitedTabs.add(idx);
    });
    if (idx == 2) _refreshTorrServer();
  }

  @override
  Widget build(BuildContext context) {
    final mode = widget.settings.settings.glassMode;
    final isTv = widget.settings.settings.resolveIsTv(context, _hardwareIsTv);

    final pageView = IndexedStack(
      index: _tabIndex,
      children: [
        RepaintBoundary(
          child: CatalogScreen(
            settings: widget.settings,
            isTv: isTv,
            onOpenSettings: () => _selectTab(3),
          ),
        ),
        _visitedTabs.contains(1)
            ? RepaintBoundary(child: _buildLibraryTab(mode, isTv))
            : const SizedBox.shrink(),
        _visitedTabs.contains(2)
            ? RepaintBoundary(child: _buildTorrServerTab(mode))
            : const SizedBox.shrink(),
        _visitedTabs.contains(3)
            ? RepaintBoundary(
                child: SettingsScreen(
                  controller: widget.settings,
                  cacheStats: _cacheStats,
                  onCacheCleared: _refresh,
                ),
              )
            : const SizedBox.shrink(),
      ],
    );

    if (isTv) {
      return Scaffold(
        body: AmbientGlassBackground(
          mode: mode,
          child: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  LiquidGlassContainer(
                    mode: mode,
                    borderRadius: 24,
                    useBlur: false,
                    padding: const EdgeInsets.symmetric(
                        vertical: 16, horizontal: 10),
                    tintColor: const Color(0xE60B1018),
                    child: Column(
                      mainAxisSize: MainAxisSize.max,
                      children: [
                        const Padding(
                          padding: EdgeInsets.only(bottom: 18),
                          child: Icon(Icons.play_circle_filled_rounded,
                              size: 32, color: GlassColors.cyanAccent),
                        ),
                        _TvRailItem(
                          icon: Icons.explore_rounded,
                          label: 'Каталог',
                          selected: _tabIndex == 0,
                          onTap: () => _selectTab(0),
                        ),
                        const SizedBox(height: 10),
                        _TvRailItem(
                          icon: Icons.movie_filter_rounded,
                          label: 'Библиотека',
                          selected: _tabIndex == 1,
                          onTap: () => _selectTab(1),
                        ),
                        const SizedBox(height: 10),
                        _TvRailItem(
                          icon: Icons.dns_rounded,
                          label: 'TorrServer',
                          selected: _tabIndex == 2,
                          onTap: () => _selectTab(2),
                        ),
                        const Spacer(),
                        _TvRailItem(
                          icon: Icons.tune_rounded,
                          label: 'Настройки',
                          selected: _tabIndex == 3,
                          onTap: () => _selectTab(3),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(child: pageView),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Scaffold(
      body: AmbientGlassBackground(
        mode: mode,
        child: SafeArea(
          bottom: false,
          child: Stack(
            children: [
              pageView,
              Positioned(
                left: 14,
                right: 14,
                bottom: 18,
                child: SafeArea(
                  top: false,
                  child: Center(
                    child: LiquidGlassContainer(
                      mode: mode,
                      borderRadius: 999,
                      useBlur: false,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 6),
                      tintColor: const Color(0xE60B1018),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _NavPill(
                            icon: Icons.explore_rounded,
                            label: 'Каталог',
                            selected: _tabIndex == 0,
                            onTap: () => _selectTab(0),
                          ),
                          const SizedBox(width: 2),
                          _NavPill(
                            icon: Icons.movie_filter_rounded,
                            label: 'Библиотека',
                            selected: _tabIndex == 1,
                            onTap: () => _selectTab(1),
                          ),
                          const SizedBox(width: 2),
                          _NavPill(
                            icon: Icons.dns_rounded,
                            label: 'TorrServer',
                            selected: _tabIndex == 2,
                            onTap: () => _selectTab(2),
                          ),
                          const SizedBox(width: 2),
                          _NavPill(
                            icon: Icons.tune_rounded,
                            label: 'Настройки',
                            selected: _tabIndex == 3,
                            onTap: () => _selectTab(3),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLibraryTab(GlassQualityMode mode, bool isTv) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 110),
      children: [
        Row(
          children: [
            const Text(
              'Библиотека',
              style: TextStyle(
                fontSize: 26,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.6,
              ),
            ),
            const Spacer(),
            if (_busy)
              const Padding(
                padding: EdgeInsets.only(right: 10),
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: GlassColors.cyanAccent,
                  ),
                ),
              ),
            LiquidGlassPill(
              mode: mode,
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
              onTap: () {
                showDialog<void>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    backgroundColor: GlassColors.deepSurface,
                    title: const Text('Статус ядра'),
                    content: Text(
                      _httpPort != null
                          ? 'HTTP-стример: 127.0.0.1:$_httpPort\n'
                              'RAM-кэш: ${((_cacheStats?.ramUsedBytes ?? 0) / (1024 * 1024)).toStringAsFixed(1)} МБ\n'
                              'Диск-кэш: ${((_cacheStats?.diskCacheBytes ?? 0) / (1024 * 1024)).toStringAsFixed(1)} МБ'
                          : (_initError != null
                              ? 'Ошибка инициализации:\n$_initError'
                              : 'Запуск потокового ядра...'),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.of(ctx).pop(),
                        child: const Text('OK'),
                      ),
                    ],
                  ),
                );
              },
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: _httpPort != null
                          ? GlassColors.emerald
                          : (_initError != null
                              ? GlassColors.coral
                              : GlassColors.amber),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    _cacheStats != null
                        ? 'RAM ${(_cacheStats!.ramUsedBytes / (1024 * 1024)).toStringAsFixed(0)} МБ'
                        : (_initError != null ? 'Ошибка ядра' : 'Старт...'),
                    style: const TextStyle(
                        fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),

        // Quick Action Row
        Row(
          children: [
            Expanded(
              child: _QuickActionCard(
                mode: mode,
                icon: Icons.link_rounded,
                label: 'Magnet',
                accent: GlassColors.cyanAccent,
                onTap: _showMagnetDialog,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _QuickActionCard(
                mode: mode,
                icon: Icons.file_open_rounded,
                label: '.torrent',
                accent: GlassColors.violetAccent,
                onTap: _pickTorrentFile,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _QuickActionCard(
                mode: mode,
                icon: Icons.video_library_rounded,
                label: 'Видео',
                accent: GlassColors.emerald,
                onTap: _pickLocalVideo,
              ),
            ),
          ],
        ),

        if (_watchlist.isNotEmpty) ...[
          const SizedBox(height: 22),
          const Text(
            'Избранное',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 175,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _watchlist.length,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: (_, i) {
                final w = _watchlist[i];
                final item = CatalogItem(
                  id: w.id,
                  type: w.type,
                  name: w.name,
                  poster: w.poster,
                  background: w.background,
                  releaseInfo: w.releaseInfo,
                  imdbRating: w.imdbRating,
                  description: w.description,
                );
                return SizedBox(
                  width: 98,
                  child: TvFocusableGlass(
                    borderRadius: 14,
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => MediaDetailScreen(
                          item: item,
                          settings: widget.settings,
                          isTv: isTv,
                          onOpenAddonsSettings: () =>
                              setState(() => _tabIndex = 3),
                        ),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(14),
                            child: w.poster != null && w.poster!.isNotEmpty
                                ? Image.network(
                                    w.poster!,
                                    fit: BoxFit.cover,
                                    width: double.infinity,
                                    errorBuilder: (_, _, _) => Container(
                                      color: const Color(0xFF121824),
                                    ),
                                  )
                                : Container(color: const Color(0xFF121824)),
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          w.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 11.5, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],

        if (_history.isNotEmpty) ...[
          const SizedBox(height: 22),
          const Text(
            'Продолжить просмотр',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 106,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _history.length,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: (_, i) {
                final h = _history[i];
                return GestureDetector(
                  onTap: () => _resumeHistory(h),
                  child: SizedBox(
                    width: 220,
                    child: LiquidGlassContainer(
                      mode: mode,
                      borderRadius: 18,
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            h.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 13.5, fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            h.subtitle ?? '',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: GlassColors.textSecondary,
                            ),
                          ),
                          const Spacer(),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: LinearProgressIndicator(
                              value: h.progress,
                              minHeight: 4,
                              backgroundColor:
                                  Colors.white.withValues(alpha: 0.12),
                              color: GlassColors.cyanAccent,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],

        const SizedBox(height: 22),
        const Text(
          'Активные раздачи',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 10),

        if (_torrents.isEmpty)
          LiquidGlassContainer(
            mode: mode,
            padding: const EdgeInsets.all(22),
            child: const Column(
              children: [
                Icon(Icons.play_circle_outline_rounded,
                    size: 40, color: GlassColors.textMuted),
                SizedBox(height: 10),
                Text(
                  'Нет активных торрентов',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
                ),
                SizedBox(height: 4),
                Text(
                  'Выберите фильм в Каталоге, добавьте magnet-ссылку, .torrent файл или видео с устройства.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      fontSize: 12.5, color: GlassColors.textSecondary),
                ),
              ],
            ),
          ),

        for (final t in _torrents) ...[
          _TorrentCard(
            mode: mode,
            torrent: t,
            onTap: () => _openTorrentDetail(t),
          ),
          const SizedBox(height: 12),
        ],
      ],
    );
  }

  Widget _buildTorrServerTab(GlassQualityMode mode) {
    final cfg = widget.settings.settings.torrServer;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 110),
      children: [
        Row(
          children: [
            const Text(
              'TorrServer',
              style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
            ),
            const Spacer(),
            LiquidGlassIconButton(
              mode: mode,
              icon: Icons.refresh_rounded,
              size: 40,
              iconSize: 20,
              onPressed: _refreshTorrServer,
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (!cfg.enabled || cfg.baseUrl.isEmpty)
          LiquidGlassContainer(
            mode: mode,
            padding: const EdgeInsets.all(20),
            child: Column(
              children: [
                const Text(
                  'Внешний TorrServer не подключён',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Встроенный Rust-движок уже работает автоматически без TorrServe. Если у вас запущен TorrServe на телефоне или в локальной сети, подключите его в 1 тап:',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      fontSize: 12.5, color: GlassColors.textSecondary),
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    LiquidGlassPill(
                      mode: mode,
                      tintColor: GlassColors.cyanAccent.withValues(alpha: 0.24),
                      onTap: () async {
                        final s = widget.settings.settings;
                        await widget.settings.update(
                          s.copyWith(
                            torrServer: const TorrServerConfig(
                              enabled: true,
                              baseUrl: 'http://127.0.0.1:8090',
                            ),
                          ),
                        );
                        await _refreshTorrServer();
                      },
                      child: const Text(
                        'Подключить 127.0.0.1:8090',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: GlassColors.cyanAccent,
                        ),
                      ),
                    ),
                    LiquidGlassPill(
                      mode: mode,
                      onTap: () => setState(() => _tabIndex = 3),
                      child: const Text('Настроить вручную'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        if (_tsError != null)
          LiquidGlassContainer(
            mode: mode,
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_tsError!,
                    style: const TextStyle(color: GlassColors.coral)),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    LiquidGlassPill(
                      mode: mode,
                      tintColor: GlassColors.cyanAccent.withValues(alpha: 0.24),
                      onTap: () async {
                        final ok =
                            await PlatformService.instance.launchTorrServeApp();
                        if (!ok && mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                                content: Text(
                                    'Приложение TorrServe не найдено на устройстве')),
                          );
                        }
                      },
                      child: const Text(
                        'Запустить TorrServe',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: GlassColors.cyanAccent,
                        ),
                      ),
                    ),
                    LiquidGlassPill(
                      mode: mode,
                      onTap: _refreshTorrServer,
                      child: const Text('Повторить'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        for (final ts in _tsTorrents) ...[
          LiquidGlassContainer(
            mode: mode,
            padding: const EdgeInsets.all(14),
            child: ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text(ts.title,
                  maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text('${ts.fileStats.length} файлов',
                  style: const TextStyle(fontSize: 12)),
              children: [
                for (final f in ts.fileStats)
                  ListTile(
                    dense: true,
                    title: Text(f.path,
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                    trailing: const Icon(Icons.play_arrow_rounded,
                        color: GlassColors.cyanAccent),
                    onTap: () async {
                      final url = await RustBridge.instance.torrServerStreamUrl(
                        ts.hash,
                        f.id,
                        f.path,
                      );
                      if (!mounted) return;
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => PlayerScreen(
                            title: f.path.split('/').last,
                            url: url,
                            mediaKey: 'torrserver:${ts.hash}:${f.id}',
                            posterUrl: ts.poster,
                            sourceType: 'torrserver',
                            sourceUri: url,
                            settings: widget.settings,
                          ),
                        ),
                      );
                    },
                  ),
              ],
            ),
          ),
          const SizedBox(height: 10),
        ],
      ],
    );
  }
}

class _QuickActionCard extends StatelessWidget {
  final GlassQualityMode mode;
  final IconData icon;
  final String label;
  final Color accent;
  final VoidCallback onTap;

  const _QuickActionCard({
    required this.mode,
    required this.icon,
    required this.label,
    required this.accent,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: LiquidGlassContainer(
        mode: mode,
        borderRadius: 20,
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 10),
        child: Column(
          children: [
            Icon(icon, color: accent, size: 24),
            const SizedBox(height: 6),
            Text(
              label,
              style:
                  const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    );
  }
}

class _TorrentCard extends StatelessWidget {
  final GlassQualityMode mode;
  final TorrentInfo torrent;
  final VoidCallback onTap;

  const _TorrentCard({
    required this.mode,
    required this.torrent,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final pct = torrent.totalBytes > 0
        ? (torrent.progressBytes / torrent.totalBytes).clamp(0.0, 1.0)
        : 0.0;
    final videos = torrent.videoFiles;
    final firstMeta = videos.isNotEmpty ? videos.first.meta : null;

    return GestureDetector(
      onTap: onTap,
      child: LiquidGlassContainer(
        mode: mode,
        borderRadius: 22,
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    torrent.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (torrent.isPinned)
                  const Padding(
                    padding: EdgeInsets.only(left: 8),
                    child: Icon(Icons.push_pin_rounded,
                        size: 16, color: GlassColors.emerald),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                _Badge('${videos.length} видео', GlassColors.cyanAccent),
                if (firstMeta?.resolution != null)
                  _Badge(firstMeta!.resolution!.toUpperCase(),
                      GlassColors.emerald),
                for (final hdr in firstMeta?.hdrTags ?? const [])
                  _Badge(hdr, GlassColors.violetAccent),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Text(
                  '${(torrent.downloadSpeedBps / (1024 * 1024)).toStringAsFixed(2)} МБ/с',
                  style: const TextStyle(
                      fontSize: 12, color: GlassColors.cyanAccent),
                ),
                const SizedBox(width: 12),
                Text(
                  'пиры ${torrent.peersConnected}/${torrent.peersTotal}',
                  style: const TextStyle(
                      fontSize: 12, color: GlassColors.textSecondary),
                ),
                const Spacer(),
                Text(
                  '${(pct * 100).toStringAsFixed(0)}%',
                  style: const TextStyle(
                      fontSize: 12, fontWeight: FontWeight.w700),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: pct,
                minHeight: 4,
                backgroundColor: Colors.white.withValues(alpha: 0.10),
                color: GlassColors.cyanAccent,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  final String text;
  final Color color;
  const _Badge(this.text, this.color);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        color: color.withValues(alpha: 0.15),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Text(
        text,
        style: TextStyle(
            fontSize: 10.5, fontWeight: FontWeight.w700, color: color),
      ),
    );
  }
}

class _NavPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _NavPill({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          color: selected
              ? GlassColors.cyanAccent.withValues(alpha: 0.20)
              : Colors.transparent,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 18,
              color:
                  selected ? GlassColors.cyanAccent : GlassColors.textSecondary,
            ),
            if (selected) ...[
              const SizedBox(width: 5),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: GlassColors.cyanAccent,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _TvRailItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _TvRailItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return TvFocusableGlass(
      borderRadius: 16,
      focusScale: 1.05,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        width: 112,
        padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          color: selected
              ? GlassColors.cyanAccent.withValues(alpha: 0.20)
              : Colors.transparent,
        ),
        child: Row(
          children: [
            Icon(
              icon,
              size: 20,
              color:
                  selected ? GlassColors.cyanAccent : GlassColors.textSecondary,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: selected
                      ? GlassColors.cyanAccent
                      : GlassColors.textSecondary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
