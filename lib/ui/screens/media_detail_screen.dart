import 'package:flutter/material.dart';

import '../../core/db/playback_db.dart';
import '../../core/rust/rust_bridge.dart';
import '../../core/services/jacred_service.dart';
import '../../core/services/platform_service.dart';
import '../../core/services/stremio_service.dart';
import '../../core/theme/glass_theme.dart';
import '../widgets/liquid_glass.dart';
import 'player_screen.dart';

class MediaDetailScreen extends StatefulWidget {
  final CatalogItem item;
  final SettingsController settings;
  final VoidCallback onOpenAddonsSettings;
  final bool isTv;

  const MediaDetailScreen({
    super.key,
    required this.item,
    required this.settings,
    required this.onOpenAddonsSettings,
    this.isTv = false,
  });

  @override
  State<MediaDetailScreen> createState() => _MediaDetailScreenState();
}

class _MediaDetailScreenState extends State<MediaDetailScreen> {
  CatalogMeta? _meta;
  bool _loading = true;
  bool _inWatchlist = false;
  int _selectedSeason = 1;
  bool _resolvingStream = false;

  String get _itemKey => '${widget.item.type}:${widget.item.id}';

  @override
  void initState() {
    super.initState();
    _loadMeta();
    _loadWatchlist();
  }

  Future<void> _loadWatchlist() async {
    final res = await PlaybackDb.instance.isInWatchlist(_itemKey);
    if (mounted) setState(() => _inWatchlist = res);
  }

  Future<void> _toggleWatchlist() async {
    final added = await PlaybackDb.instance.toggleWatchlist(
      WatchlistEntry(
        itemKey: _itemKey,
        id: widget.item.id,
        type: widget.item.type,
        name: _meta?.name ?? widget.item.name,
        poster: _meta?.poster ?? widget.item.poster,
        background: _meta?.background ?? widget.item.background,
        releaseInfo: _meta?.releaseInfo ?? widget.item.releaseInfo,
        imdbRating: _meta?.imdbRating ?? widget.item.imdbRating,
        description: _meta?.description ?? widget.item.description,
        addedAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    if (mounted) setState(() => _inWatchlist = added);
  }

  Future<void> _loadMeta() async {
    setState(() => _loading = true);
    final meta = await StremioService.instance.fetchMeta(
      widget.settings.settings.addons,
      widget.item.type,
      widget.item.id,
    );
    if (!mounted) return;
    setState(() {
      _meta = meta;
      _loading = false;
      if (meta != null && meta.episodes.isNotEmpty) {
        final seasons = meta.episodes.map((e) => e.season).toSet().toList()
          ..sort();
        _selectedSeason = seasons.firstWhere((s) => s > 0, orElse: () => seasons.first);
      }
    });
  }

  String _seriesKeyFor(String id, String name) {
    final norm = name
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-zа-я0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    return norm.isNotEmpty ? norm : id;
  }

  Future<List<StremioStream>> _fetchCombinedStreams(
    String streamId,
    String title, {
    CatalogEpisode? episode,
  }) async {
    final s = widget.settings.settings;
    final rawYear = _meta?.releaseInfo ?? widget.item.releaseInfo ?? '';
    final yearMatch = RegExp(r'(19\d{2}|20\d{2})').firstMatch(rawYear);
    final year = yearMatch != null ? int.tryParse(yearMatch.group(1)!) : null;

    Future<List<StremioStream>> jacRedFuture = Future.value(const []);
    if (s.jacRedEnabled && s.jacRedUrl.trim().isNotEmpty) {
      jacRedFuture = JacRedService.instance
          .searchAsStreams(
            baseUrl: s.jacRedUrl,
            apiKey: s.jacRedApiKey,
            query: _meta?.name ?? title,
            year: year,
            type: widget.item.type,
            season: episode?.season,
          )
          .catchError((_) => <StremioStream>[]);
    }

    final stremioFuture = StremioService.instance.fetchStreams(
      s.addons,
      widget.item.type,
      streamId,
    );

    Future<List<StremioStream>> tsFuture = Future.value(const []);
    if (s.torrServer.enabled && s.torrServer.baseUrl.isNotEmpty) {
      tsFuture = () async {
        try {
          final tsList = await RustBridge.instance.torrServerList();
          final words = title
              .toLowerCase()
              .split(RegExp(r'[^a-zа-я0-9]+'))
              .where((w) => w.length >= 3)
              .toList();
          final out = <StremioStream>[];
          for (final t in tsList) {
            final tName = t.title.toLowerCase();
            final matches = words.isEmpty || words.any((w) => tName.contains(w));
            if (!matches) continue;
            for (final f in t.fileStats) {
              final url = await RustBridge.instance
                  .torrServerStreamUrl(t.hash, f.id, f.path);
              out.add(
                StremioStream(
                  addonName: 'TorrServer',
                  name: 'TorrServer',
                  title: '${t.title}\n${f.path}',
                  url: url,
                ),
              );
            }
          }
          return out;
        } catch (_) {
          return <StremioStream>[];
        }
      }();
    }

    final res = await Future.wait([jacRedFuture, stremioFuture, tsFuture]);
    return [...res[0], ...res[1], ...res[2]];
  }

  Future<void> _openStreamPicker({
    required String streamId,
    required String displayTitle,
    CatalogEpisode? episode,
  }) async {
    final s = widget.settings.settings;
    final mode = s.glassMode;
    var selectedSource = 'Все';
    var backend = (s.useExternalTorrServerForCatalog && s.torrServer.enabled)
        ? 'torrserver'
        : 'rust';
    final future = _fetchCombinedStreams(
      streamId,
      widget.item.name,
      episode: episode,
    );

    await showLiquidGlassSheet(
      context: context,
      mode: mode,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            return FutureBuilder<List<StremioStream>>(
              future: future,
              builder: (ctx, snap) {
                if (snap.connectionState == ConnectionState.waiting) {
                  return const Padding(
                    padding: EdgeInsets.symmetric(vertical: 28),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircularProgressIndicator(color: GlassColors.cyanAccent),
                        SizedBox(height: 12),
                        Text('Поиск потоков (JacRed, аддоны, TorrServer)...'),
                      ],
                    ),
                  );
                }

                final streams = snap.data ?? const [];
                final hasStreamAddon = s.addons
                    .any((a) => a.enabled && a.supportsResource('stream'));

                if (streams.isEmpty) {
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        (hasStreamAddon || s.jacRedEnabled)
                            ? 'Потоки не найдены'
                            : 'Не подключён источник потоков',
                        style: const TextStyle(
                            fontSize: 16, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Включите JacRed в настройках, подключите Stremio stream-аддон (Torrentio, MediaFusion) или добавьте раздачу в TorrServer.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            fontSize: 12.5, color: GlassColors.textSecondary),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: LiquidGlassPill(
                              mode: mode,
                              tintColor:
                                  GlassColors.cyanAccent.withValues(alpha: 0.22),
                              onTap: () async {
                                final added = await _promptAddAddon(ctx, mode);
                                if (added) setSheetState(() {});
                              },
                              child: const Center(
                                child: Text(
                                  '+ Добавить аддон',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    color: GlassColors.cyanAccent,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          LiquidGlassPill(
                            mode: mode,
                            onTap: () {
                              Navigator.of(ctx).pop();
                              Navigator.of(context).pop();
                              widget.onOpenAddonsSettings();
                            },
                            child: const Text('Настройки'),
                          ),
                        ],
                      ),
                    ],
                  );
                }

                final sourceNames = <String>[
                  'Все',
                  ...{for (final st in streams) st.addonName},
                ];
                final filteredStreams = selectedSource == 'Все'
                    ? streams
                    : streams
                        .where((st) => st.addonName == selectedSource)
                        .toList();

                return ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 460),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            'Источники (${filteredStreams.length})',
                            style: const TextStyle(
                                fontSize: 16.5, fontWeight: FontWeight.w700),
                          ),
                          const Spacer(),
                          for (final b in [
                            ('rust', 'Rust P2P'),
                            if (s.torrServer.enabled &&
                                s.torrServer.baseUrl.isNotEmpty)
                              ('torrserver', 'TorrServer'),
                          ]) ...[
                            GestureDetector(
                              onTap: () => setSheetState(() => backend = b.$1),
                              child: Container(
                                margin: const EdgeInsets.only(left: 5),
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(8),
                                  color: backend == b.$1
                                      ? GlassColors.cyanAccent
                                          .withValues(alpha: 0.22)
                                      : Colors.white.withValues(alpha: 0.06),
                                  border: Border.all(
                                    color: backend == b.$1
                                        ? GlassColors.cyanAccent
                                        : Colors.white.withValues(alpha: 0.14),
                                  ),
                                ),
                                child: Text(
                                  b.$2,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    color: backend == b.$1
                                        ? GlassColors.cyanAccent
                                        : Colors.white70,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      if (sourceNames.length > 2) ...[
                        const SizedBox(height: 8),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              for (final src in sourceNames) ...[
                                ChoiceChip(
                                  label: Text(
                                    src == 'Все'
                                        ? 'Все (${streams.length})'
                                        : '$src (${streams.where((st) => st.addonName == src).length})',
                                    style: const TextStyle(fontSize: 11.5),
                                  ),
                                  selected: selectedSource == src,
                                  onSelected: (_) => setSheetState(
                                      () => selectedSource = src),
                                ),
                                const SizedBox(width: 6),
                              ],
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 10),
                      Flexible(
                        child: ListView.separated(
                          shrinkWrap: true,
                          itemCount: filteredStreams.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 8),
                          itemBuilder: (_, i) {
                            final st = filteredStreams[i];
                            return GestureDetector(
                              onTap: () {
                                Navigator.of(ctx).pop();
                                _launchStremioStream(
                                  st,
                                  displayTitle: displayTitle,
                                  streamId: streamId,
                                  backend: backend,
                                  episode: episode,
                                );
                              },
                              child: Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(16),
                                  color: Colors.white.withValues(alpha: 0.06),
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.14),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 8, vertical: 4),
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(8),
                                        color: st.addonName == 'JacRed'
                                            ? GlassColors.violetAccent
                                                .withValues(alpha: 0.22)
                                            : (st.addonName == 'TorrServer' ||
                                                    !st.isTorrent)
                                                ? GlassColors.emerald
                                                    .withValues(alpha: 0.18)
                                                : GlassColors.cyanAccent
                                                    .withValues(alpha: 0.18),
                                      ),
                                      child: Text(
                                        st.addonName == 'JacRed'
                                            ? 'RU'
                                            : (st.addonName == 'TorrServer'
                                                ? 'TS'
                                                : (st.isTorrent
                                                    ? 'P2P'
                                                    : 'HTTP')),
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w800,
                                          color: st.addonName == 'JacRed'
                                              ? GlassColors.violetAccent
                                              : (st.addonName == 'TorrServer' ||
                                                      !st.isTorrent)
                                                  ? GlassColors.emerald
                                                  : GlassColors.cyanAccent,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            st.name.replaceAll('\n', ' '),
                                            style: const TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                          const SizedBox(height: 3),
                                          Text(
                                            st.title,
                                            maxLines: 3,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 11.5,
                                              color: GlassColors.textSecondary,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const Icon(Icons.play_arrow_rounded,
                                        color: GlassColors.cyanAccent),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                );
              },
            );
          },
        );
      },
    );
  }

  Future<bool> _promptAddAddon(
      BuildContext ctx, GlassQualityMode mode) async {
    final ctrl = TextEditingController();
    var added = false;
    await showDialog<void>(
      context: ctx,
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
                final addon =
                    await StremioService.instance.fetchManifest(raw);
                final current = widget.settings.settings;
                final list = [
                  ...current.addons.where((a) => a.id != addon.id),
                  addon,
                ];
                await widget.settings.update(current.copyWith(addons: list));
                added = true;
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
    return added;
  }

  Future<void> _launchStremioStream(
    StremioStream stream, {
    required String displayTitle,
    required String streamId,
    String backend = 'rust',
    CatalogEpisode? episode,
  }) async {
    final seriesKey = _seriesKeyFor(widget.item.id, widget.item.name);
    final poster = _meta?.poster ?? widget.item.poster;
    final imdbId = _meta?.effectiveStreamId ?? widget.item.id;

    if (stream.isDirect) {
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => PlayerScreen(
            title: displayTitle,
            url: stream.url!,
            mediaKey: 'stremio:$streamId',
            seriesKey: widget.item.type == 'series' ? seriesKey : null,
            posterUrl: poster,
            sourceType: 'stremio',
            sourceUri: stream.url!,
            imdbId: imdbId,
            mediaType: widget.item.type,
            settings: widget.settings,
          ),
        ),
      );
      return;
    }

    if (!stream.isTorrent) return;
    setState(() => _resolvingStream = true);
    try {
      final magnet = StremioService.buildMagnetUri(
        stream,
        displayName: displayTitle,
      );

      final s = widget.settings.settings;
      if (backend == 'torrserver' &&
          s.torrServer.enabled &&
          s.torrServer.baseUrl.isNotEmpty) {
        final hash = await RustBridge.instance.torrServerAdd(
          magnet,
          title: displayTitle,
        );
        final list = await RustBridge.instance.torrServerList();
        final match = list.where((t) => t.hash.toLowerCase() == hash.toLowerCase()).toList();
        if (match.isNotEmpty && match.first.fileStats.isNotEmpty) {
          final files = match.first.fileStats;
          var f = files.first;
          if (stream.fileIdx != null && stream.fileIdx! < files.length) {
            f = files[stream.fileIdx!];
          } else if (episode != null) {
            final epRx = RegExp(
              '(s0?${episode.season}[^0-9]*e0?${episode.episode}\\b|\\be0?${episode.episode}\\b)',
              caseSensitive: false,
            );
            f = files.firstWhere(
              (item) => epRx.hasMatch(item.path),
              orElse: () => files.reduce((a, b) => a.length >= b.length ? a : b),
            );
          } else {
            f = files.reduce((a, b) => a.length >= b.length ? a : b);
          }
          final url = await RustBridge.instance.torrServerStreamUrl(
            match.first.hash,
            f.id,
            f.path,
          );
          if (!mounted) return;
          await Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => PlayerScreen(
                title: displayTitle,
                url: url,
                mediaKey: 'torrserver:${match.first.hash}:${f.id}',
                seriesKey: widget.item.type == 'series' ? seriesKey : null,
                posterUrl: poster,
                sourceType: 'torrserver',
                sourceUri: url,
                imdbId: imdbId,
                mediaType: widget.item.type,
                settings: widget.settings,
              ),
            ),
          );
          return;
        }
      }

      if (!widget.isTv) {
        await PlatformService.instance.requestNotificationPermission();
      }
      await PlatformService.instance.startTorrentService(
        title: 'GlassPlay',
        subtitle: displayTitle,
      );
      final torrent = await RustBridge.instance.addMagnet(magnet);
      final videos = torrent.videoFiles;
      if (videos.isEmpty) {
        throw Exception('Торрент ещё загружает метаданные, попробуйте снова через пару секунд');
      }

      var targetIndex = 0;
      if (stream.fileIdx != null) {
        final found = videos.indexWhere((f) => f.index == stream.fileIdx);
        if (found >= 0) targetIndex = found;
      } else if (episode != null) {
        final found = videos.indexWhere(
          (f) =>
              f.meta.season == episode.season &&
              f.meta.episode == episode.episode,
        );
        if (found >= 0) targetIndex = found;
      } else {
        videos.sort((a, b) => b.sizeBytes.compareTo(a.sizeBytes));
        targetIndex = 0;
      }

      final file = videos[targetIndex];
      final url = await RustBridge.instance.getStreamUrl(torrent.id, file.index);
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => PlayerScreen(
            title: displayTitle,
            url: url,
            torrentId: torrent.id,
            fileIdx: file.index,
            playlist: videos,
            currentPlaylistIndex: targetIndex,
            meta: file.meta,
            mediaKey: 'torrent:${torrent.infoHash}:${file.index}',
            seriesKey: widget.item.type == 'series' ? seriesKey : file.meta.seriesKey,
            posterUrl: poster,
            sourceType: 'torrent',
            sourceUri: torrent.infoHash,
            imdbId: imdbId,
            mediaType: widget.item.type,
            settings: widget.settings,
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Ошибка запуска: $e')));
      }
    } finally {
      if (mounted) setState(() => _resolvingStream = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final mode = widget.settings.settings.glassMode;
    final title = _meta?.name ?? widget.item.name;
    final backdrop = _meta?.background ?? _meta?.poster ?? widget.item.poster;
    final poster = _meta?.poster ?? widget.item.poster;
    final desc = _meta?.description ?? widget.item.description ?? '';
    final rating = _meta?.imdbRating ?? widget.item.imdbRating;
    final year = _meta?.releaseInfo ?? widget.item.releaseInfo;
    final genres = _meta?.genres.isNotEmpty == true
        ? _meta!.genres
        : widget.item.genres;

    final episodes = _meta?.episodes ?? const [];
    final seasons = episodes.map((e) => e.season).toSet().toList()..sort();
    final seasonEpisodes =
        episodes.where((e) => e.season == _selectedSeason).toList();

    return Scaffold(
      body: Stack(
        children: [
          Container(color: GlassColors.obsidian),
          if (backdrop != null && backdrop.isNotEmpty)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: 360,
              child: ShaderMask(
                shaderCallback: (rect) => const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.white, Colors.transparent],
                ).createShader(rect),
                blendMode: BlendMode.dstIn,
                child: Image.network(
                  backdrop,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
              ),
            ),
          SafeArea(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
              children: [
                Row(
                  children: [
                    LiquidGlassIconButton(
                      mode: mode,
                      icon: Icons.arrow_back_ios_new_rounded,
                      size: 42,
                      iconSize: 18,
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                    const Spacer(),
                    LiquidGlassPill(
                      mode: mode,
                      tintColor: _inWatchlist
                          ? GlassColors.amber.withValues(alpha: 0.24)
                          : null,
                      onTap: _toggleWatchlist,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            _inWatchlist
                                ? Icons.bookmark_rounded
                                : Icons.bookmark_border_rounded,
                            size: 16,
                            color:
                                _inWatchlist ? GlassColors.amber : Colors.white,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            _inWatchlist ? 'В избранном' : 'В избранное',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color:
                                  _inWatchlist ? GlassColors.amber : Colors.white,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                SizedBox(height: widget.isTv ? 70 : 110),
                LiquidGlassContainer(
                  mode: mode,
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (poster != null && poster.isNotEmpty)
                            Hero(
                              tag: 'poster_${widget.item.type}_${widget.item.id}',
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(14),
                                child: Image.network(
                                  poster,
                                  width: widget.isTv ? 120 : 88,
                                  height: widget.isTv ? 180 : 132,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, _, _) => SizedBox(
                                    width: widget.isTv ? 120 : 88,
                                    height: widget.isTv ? 180 : 132,
                                  ),
                                ),
                              ),
                            ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  title,
                                  style: const TextStyle(
                                    fontSize: 20,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 6,
                                  children: [
                                    if (year != null && year.isNotEmpty)
                                      _MetaPill(year, Colors.white70),
                                    if (rating != null && rating.isNotEmpty)
                                      _MetaPill('★ $rating', GlassColors.amber),
                                    if (_meta?.runtime != null)
                                      _MetaPill(_meta!.runtime!,
                                          GlassColors.cyanAccent),
                                  ],
                                ),
                                if (genres.isNotEmpty) ...[
                                  const SizedBox(height: 8),
                                  Text(
                                    genres.take(4).join(' • '),
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: GlassColors.textSecondary,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                      if (desc.isNotEmpty) ...[
                        const SizedBox(height: 14),
                        Text(
                          desc,
                          maxLines: 5,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13,
                            height: 1.4,
                            color: GlassColors.textSecondary,
                          ),
                        ),
                      ],
                      if (widget.item.type == 'movie') ...[
                        const SizedBox(height: 16),
                        SizedBox(
                          width: double.infinity,
                          child: LiquidGlassPill(
                            mode: mode,
                            tintColor:
                                GlassColors.cyanAccent.withValues(alpha: 0.28),
                            padding: const EdgeInsets.symmetric(vertical: 13),
                            onTap: _resolvingStream
                                ? null
                                : () => _openStreamPicker(
                                      streamId: _meta?.effectiveStreamId ??
                                          widget.item.id,
                                      displayTitle: title,
                                    ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                if (_resolvingStream)
                                  const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2),
                                  )
                                else
                                  const Icon(Icons.play_arrow_rounded,
                                      color: GlassColors.cyanAccent),
                                const SizedBox(width: 8),
                                const Text(
                                  'Выбрать поток и смотреть',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    color: GlassColors.cyanAccent,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),

                if (_loading)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 30),
                    child: Center(
                      child: CircularProgressIndicator(
                          color: GlassColors.cyanAccent),
                    ),
                  )
                else if (widget.item.type == 'series' &&
                    seasons.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final s in seasons) ...[
                          LiquidGlassPill(
                            mode: mode,
                            tintColor: _selectedSeason == s
                                ? GlassColors.cyanAccent.withValues(alpha: 0.24)
                                : null,
                            onTap: () => setState(() => _selectedSeason = s),
                            child: Text(
                              s == 0 ? 'Спецвыпуски' : 'Сезон $s',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                color: _selectedSeason == s
                                    ? GlassColors.cyanAccent
                                    : Colors.white,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  for (final ep in seasonEpisodes) ...[
                    TvFocusableGlass(
                      borderRadius: 18,
                      focusScale: 1.02,
                      onTap: _resolvingStream
                          ? null
                          : () {
                              final baseId =
                                  _meta?.effectiveStreamId ?? widget.item.id;
                              final epStreamId = ep.id.startsWith('tt')
                                  ? ep.id
                                  : '$baseId:${ep.season}:${ep.episode}';
                              _openStreamPicker(
                                streamId: epStreamId,
                                displayTitle:
                                    '$title • S${ep.season.toString().padLeft(2, '0')}E${ep.episode.toString().padLeft(2, '0')}',
                                episode: ep,
                              );
                            },
                      child: LiquidGlassContainer(
                        mode: mode,
                        borderRadius: 18,
                        padding: const EdgeInsets.all(12),
                        child: Row(
                          children: [
                            Container(
                              width: 44,
                              height: 44,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(12),
                                color: GlassColors.cyanAccent
                                    .withValues(alpha: 0.14),
                              ),
                              child: Center(
                                child: Text(
                                  'E${ep.episode.toString().padLeft(2, '0')}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                    color: GlassColors.cyanAccent,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    ep.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  if (ep.overview != null &&
                                      ep.overview!.isNotEmpty) ...[
                                    const SizedBox(height: 3),
                                    Text(
                                      ep.overview!,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        color: GlassColors.textSecondary,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            const Icon(Icons.play_circle_outline_rounded,
                                color: GlassColors.cyanAccent),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                ],
              ],
            ),
          ),
          if (_resolvingStream)
            Container(
              color: Colors.black.withValues(alpha: 0.55),
              child: const Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircularProgressIndicator(color: GlassColors.cyanAccent),
                    SizedBox(height: 12),
                    Text('Подключение к пирам и буферизация...',
                        style: TextStyle(fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _MetaPill extends StatelessWidget {
  final String text;
  final Color color;
  const _MetaPill(this.text, this.color);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        color: color.withValues(alpha: 0.14),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Text(
        text,
        style: TextStyle(
            fontSize: 11.5, fontWeight: FontWeight.w700, color: color),
      ),
    );
  }
}
