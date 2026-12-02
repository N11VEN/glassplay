import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/rust/rust_bridge.dart';
import '../../core/rust/rust_models.dart';
import '../../core/theme/glass_theme.dart';
import '../widgets/liquid_glass.dart';
import 'player_screen.dart';

class TorrentDetailScreen extends StatefulWidget {
  final TorrentInfo initialTorrent;
  final SettingsController settings;

  const TorrentDetailScreen({
    super.key,
    required this.initialTorrent,
    required this.settings,
  });

  @override
  State<TorrentDetailScreen> createState() => _TorrentDetailScreenState();
}

class _TorrentDetailScreenState extends State<TorrentDetailScreen> {
  late TorrentInfo _torrent;
  Timer? _pollTimer;
  int? _selectedSeason;

  @override
  void initState() {
    super.initState();
    _torrent = widget.initialTorrent;
    final seasons = _availableSeasons();
    if (seasons.isNotEmpty) {
      _selectedSeason = seasons.first;
    }
    _pollTimer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => _refresh(),
    );
  }

  List<int> _availableSeasons() {
    final set = <int>{};
    for (final f in _torrent.videoFiles) {
      if (f.meta.season != null) set.add(f.meta.season!);
    }
    final list = set.toList()..sort();
    return list;
  }

  Future<void> _refresh() async {
    try {
      final updated = await RustBridge.instance.getTorrent(_torrent.id);
      if (mounted && updated != null) {
        setState(() => _torrent = updated);
      }
    } catch (_) {}
  }

  Future<void> _togglePin() async {
    final next = !_torrent.isPinned;
    await RustBridge.instance.setKeepOffline(_torrent.infoHash, next);
    await _refresh();
  }

  Future<void> _removeTorrent() async {
    await RustBridge.instance.removeTorrent(_torrent.id, deleteFiles: true);
    if (mounted) Navigator.of(context).pop(true);
  }

  Future<void> _playFile(
    List<TorrentFileInfo> playlist,
    int index,
  ) async {
    final file = playlist[index];
    final url = await RustBridge.instance.getStreamUrl(_torrent.id, file.index);
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PlayerScreen(
          title: file.fileName,
          url: url,
          torrentId: _torrent.id,
          fileIdx: file.index,
          playlist: playlist,
          currentPlaylistIndex: index,
          meta: file.meta,
          mediaKey: 'torrent:${_torrent.infoHash}:${file.index}',
          seriesKey: file.meta.seriesKey,
          sourceType: 'torrent',
          sourceUri: _torrent.infoHash,
          settings: widget.settings,
        ),
      ),
    );
    _refresh();
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mode = widget.settings.settings.glassMode;
    final videos = _torrent.videoFiles;
    final seasons = _availableSeasons();
    final filtered = seasons.isEmpty || _selectedSeason == null
        ? videos
        : videos.where((f) => f.meta.season == _selectedSeason).toList();

    final progress = _torrent.totalBytes > 0
        ? (_torrent.progressBytes / _torrent.totalBytes).clamp(0.0, 1.0)
        : 0.0;

    return Scaffold(
      body: AmbientGlassBackground(
        mode: mode,
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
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
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Text(
                      'Раздача',
                      style:
                          TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
                    ),
                  ),
                  LiquidGlassIconButton(
                    mode: mode,
                    icon: Icons.delete_outline_rounded,
                    iconColor: GlassColors.coral,
                    size: 42,
                    iconSize: 20,
                    tooltip: 'Удалить раздачу',
                    onPressed: _removeTorrent,
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // Header card
              LiquidGlassContainer(
                mode: mode,
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _torrent.name,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Icon(
                          Icons.bolt_rounded,
                          size: 16,
                          color: _torrent.downloadSpeedBps > 0
                              ? GlassColors.cyanAccent
                              : GlassColors.textMuted,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '${(_torrent.downloadSpeedBps / (1024 * 1024)).toStringAsFixed(2)} МБ/с',
                          style: const TextStyle(fontSize: 13),
                        ),
                        const SizedBox(width: 14),
                        const Icon(Icons.people_outline_rounded,
                            size: 15, color: GlassColors.textSecondary),
                        const SizedBox(width: 4),
                        Text(
                          '${_torrent.peersConnected}/${_torrent.peersTotal}',
                          style: const TextStyle(
                              fontSize: 13, color: GlassColors.textSecondary),
                        ),
                        const Spacer(),
                        Text(
                          '${(progress * 100).toStringAsFixed(1)}%',
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: GlassColors.cyanAccent,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: LinearProgressIndicator(
                        value: progress,
                        minHeight: 5,
                        backgroundColor: Colors.white.withValues(alpha: 0.10),
                        color: GlassColors.cyanAccent,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _torrent.isPinned
                                ? 'Сохранено офлайн (не удаляется автоочисткой)'
                                : 'Потоковый кэш (автоочистка по квоте)',
                            style: const TextStyle(
                              fontSize: 12,
                              color: GlassColors.textSecondary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        LiquidGlassPill(
                          mode: mode,
                          tintColor: _torrent.isPinned
                              ? GlassColors.emerald.withValues(alpha: 0.25)
                              : null,
                          onTap: _togglePin,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                _torrent.isPinned
                                    ? Icons.push_pin_rounded
                                    : Icons.push_pin_outlined,
                                size: 15,
                                color: _torrent.isPinned
                                    ? GlassColors.emerald
                                    : Colors.white,
                              ),
                              const SizedBox(width: 5),
                              Text(
                                _torrent.isPinned ? 'Офлайн' : 'Закрепить',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: _torrent.isPinned
                                      ? GlassColors.emerald
                                      : Colors.white,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              if (seasons.length > 1) ...[
                const SizedBox(height: 14),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final s in seasons) ...[
                        LiquidGlassPill(
                          mode: mode,
                          tintColor: _selectedSeason == s
                              ? GlassColors.cyanAccent.withValues(alpha: 0.25)
                              : null,
                          onTap: () => setState(() => _selectedSeason = s),
                          child: Text(
                            'Сезон $s',
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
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
              ],

              const SizedBox(height: 16),
              Text(
                'Видеофайлы (${filtered.length})',
                style:
                    const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 10),

              if (filtered.isEmpty)
                LiquidGlassContainer(
                  mode: mode,
                  padding: const EdgeInsets.all(20),
                  child: const Text(
                    'Метаданные ещё загружаются или видеофайлы не найдены.',
                    style: TextStyle(color: GlassColors.textSecondary),
                  ),
                ),

              for (var i = 0; i < filtered.length; i++) ...[
                _EpisodeTile(
                  mode: mode,
                  file: filtered[i],
                  onTap: () => _playFile(filtered, i),
                ),
                const SizedBox(height: 10),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _EpisodeTile extends StatelessWidget {
  final GlassQualityMode mode;
  final TorrentFileInfo file;
  final VoidCallback onTap;

  const _EpisodeTile({
    required this.mode,
    required this.file,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final pct = file.sizeBytes > 0
        ? (file.downloadedBytes / file.sizeBytes).clamp(0.0, 1.0)
        : 0.0;
    final sizeGb = file.sizeBytes / (1024 * 1024 * 1024);
    final sizeStr = sizeGb >= 1.0
        ? '${sizeGb.toStringAsFixed(2)} ГБ'
        : '${(file.sizeBytes / (1024 * 1024)).toStringAsFixed(0)} МБ';

    return GestureDetector(
      onTap: onTap,
      child: LiquidGlassContainer(
        mode: mode,
        borderRadius: 18,
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                color: GlassColors.cyanAccent.withValues(alpha: 0.14),
                border: Border.all(
                  color: GlassColors.cyanAccent.withValues(alpha: 0.35),
                ),
              ),
              child: Center(
                child: file.meta.episode != null
                    ? Text(
                        'E${file.meta.episode.toString().padLeft(2, '0')}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13,
                          color: GlassColors.cyanAccent,
                        ),
                      )
                    : const Icon(Icons.play_arrow_rounded,
                        color: GlassColors.cyanAccent),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    file.fileName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    [
                      sizeStr,
                      if (file.meta.resolution != null)
                        file.meta.resolution!.toUpperCase(),
                      ...file.meta.hdrTags,
                      if (file.meta.videoCodec != null) file.meta.videoCodec!,
                    ].join(' • '),
                    style: const TextStyle(
                      fontSize: 12,
                      color: GlassColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: LinearProgressIndicator(
                      value: pct,
                      minHeight: 3,
                      backgroundColor: Colors.white.withValues(alpha: 0.08),
                      color: GlassColors.emerald,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            const Icon(Icons.play_circle_fill_rounded,
                size: 30, color: GlassColors.cyanAccent),
          ],
        ),
      ),
    );
  }
}
