import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../core/db/playback_db.dart';
import '../../core/rust/rust_bridge.dart';
import '../../core/rust/rust_models.dart';
import '../../core/services/platform_service.dart';
import '../../core/services/player_engine.dart';
import '../../core/services/subtitles_aniskip_service.dart';
import '../../core/theme/glass_theme.dart';
import '../widgets/liquid_glass.dart';

enum _AspectMode {
  contain('Вписать'),
  cover('Заполнить'),
  r16x9('16:9'),
  r21x9('21:9'),
  fill('Растянуть');

  final String label;
  const _AspectMode(this.label);
}

class PlayerScreen extends StatefulWidget {
  final String title;
  final String url;
  final int? torrentId;
  final int? fileIdx;
  final List<TorrentFileInfo> playlist;
  final int currentPlaylistIndex;
  final ParsedMediaMeta? meta;
  final String? mediaKey;
  final String? seriesKey;
  final String? posterUrl;
  final String? sourceType;
  final String? sourceUri;
  final String? imdbId;
  final String? mediaType;
  final SettingsController settings;

  const PlayerScreen({
    super.key,
    required this.title,
    required this.url,
    this.torrentId,
    this.fileIdx,
    this.playlist = const [],
    this.currentPlaylistIndex = 0,
    this.meta,
    this.mediaKey,
    this.seriesKey,
    this.posterUrl,
    this.sourceType,
    this.sourceUri,
    this.imdbId,
    this.mediaType,
    required this.settings,
  });

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen>
    with SingleTickerProviderStateMixin {
  late final PlayerEngine _engine;
  late final AnimationController _playPauseAnim;
  late String _title;
  late int _playlistIndex;
  ParsedMediaMeta? _meta;
  String? _currentMediaKey;
  int? _currentFileIdx;

  bool _hudVisible = true;
  bool _locked = false;
  bool _nightMode = false;
  bool _isFastForward2x = false;
  double _baseRate = 1.0;
  _AspectMode _aspectMode = _AspectMode.contain;
  int _audioDelayMs = 0;
  int _subDelayMs = 0;
  bool _introDismissed = false;
  int? _sleepMinutes; // null = off, -1 = end of episode
  DateTime? _sleepUntil;
  Timer? _sleepTimer;
  bool _afrApplied = false;
  List<SkipInterval> _aniSkipIntervals = const [];

  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  Duration _buffer = Duration.zero;
  bool _playing = true;
  bool _buffering = false;
  double _volume = 100.0;
  double _brightness = 0.5;

  // Smart Series Memory & Prebuffering
  int? _pendingResumeMs;
  bool _appliedSeriesPref = false;
  int? _prebufferedIndex;
  String? _prebufferLabel;
  bool _autoNextDismissed = false;
  bool _autoNextTriggered = false;

  // Gesture overlays
  String? _seekBadge;
  double? _gestureBrightness;
  double? _gestureVolume;
  Duration? _scrubTarget;
  Duration? _scrubDelta;
  Duration _dragStartPos = Duration.zero;
  double _horizAccumPx = 0.0;

  TorrentInfo? _torrentInfo;
  Timer? _hideTimer;
  Timer? _torrentPollTimer;
  Timer? _badgeTimer;
  Timer? _saveTimer;
  DateTime _lastHudPositionPaint = DateTime.fromMillisecondsSinceEpoch(0);
  String? _lastSkipKey;

  final List<StreamSubscription<dynamic>> _subs = [];

  @override
  void initState() {
    super.initState();
    _playPauseAnim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
      value: 1.0,
    );
    _title = widget.title;
    _playlistIndex = widget.currentPlaylistIndex;
    _meta = widget.meta;
    _currentFileIdx = widget.fileIdx;
    _currentMediaKey = widget.mediaKey ??
        (widget.sourceUri != null
            ? '${widget.sourceType ?? "url"}:${widget.sourceUri}'
            : 'url:${widget.url}');
    final appSet = widget.settings.settings;
    _nightMode = appSet.nightModeDefault;

    _engine = PlayerEngine(hwdecMode: appSet.hwdecMode);
    _engine.open(widget.url);
    _engine.setSubScale(appSet.subtitleScale);
    if (appSet.upscalerMode != UpscalerMode.off) {
      _engine.setUpscalerMode(appSet.upscalerMode);
    }
    if (_nightMode) {
      _engine.setNightMode(true);
    }
    _loadSavedPosition();
    _loadAniSkip();

    SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    PlatformService.instance.setImmersiveMode(true);
    PlatformService.instance.getScreenBrightness().then((b) {
      if (mounted) _brightness = b;
    });

    final s = _engine.player.stream;
    _subs.addAll([
      s.position.listen((p) {
        if (!mounted || _scrubTarget != null) return;
        _position = p;
        _checkPrebufferAndAutoNext(p);
        final sec = p.inMilliseconds / 1000.0;
        final activeAni = _aniSkipIntervals.where(
          (iv) => sec >= iv.startSec && sec < iv.endSec,
        );
        final skipKey = activeAni.isNotEmpty
            ? '${activeAni.first.type}:${activeAni.first.startSec}'
            : ((!_introDismissed && p.inSeconds >= 3 && p.inSeconds <= 95)
                ? 'fallback'
                : null);
        final now = DateTime.now();
        final shouldRepaint = skipKey != _lastSkipKey ||
            (_hudVisible &&
                now.difference(_lastHudPositionPaint).inMilliseconds >= 250);
        if (shouldRepaint) {
          _lastSkipKey = skipKey;
          if (_hudVisible) _lastHudPositionPaint = now;
          setState(() {});
        }
      }),
      s.duration.listen((d) {
        if (mounted) {
          setState(() => _duration = d);
          _tryApplyPendingResume(d);
          _tryApplyAutoFrameRate(d);
        }
      }),
      s.tracks.listen((tracks) {
        _tryApplySeriesPrefs(tracks.audio, tracks.subtitle);
      }),
      s.buffer.listen((b) {
        if (!mounted) return;
        _buffer = b;
        if (_hudVisible) setState(() {});
      }),
      s.playing.listen((p) {
        if (mounted) {
          setState(() => _playing = p);
          if (p) {
            _playPauseAnim.forward();
            _scheduleHudHide();
          } else {
            _playPauseAnim.reverse();
            _saveProgress();
          }
        }
      }),
      s.buffering.listen((b) {
        if (mounted) setState(() => _buffering = b);
      }),
      s.volume.listen((v) {
        if (mounted) _volume = v;
      }),
      s.completed.listen((done) {
        if (done && mounted) {
          if (_sleepMinutes == -1) {
            _sleepMinutes = null;
            _engine.player.pause();
            _saveProgress();
            return;
          }
          if (_hasNextEpisode && !_autoNextDismissed && !_autoNextTriggered) {
            _autoNextTriggered = true;
            _switchEpisode(_playlistIndex + 1);
          }
        }
      }),
    ]);

    _saveTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _saveProgress(),
    );

    if (widget.torrentId != null) {
      _pollTorrent();
      _torrentPollTimer = Timer.periodic(
        const Duration(milliseconds: 1500),
        (_) => _pollTorrent(),
      );
    }

    _scheduleHudHide();
  }

  bool get _hasNextEpisode =>
      widget.playlist.isNotEmpty && _playlistIndex + 1 < widget.playlist.length;

  String? get _effectiveSeriesKey =>
      widget.seriesKey ??
      (_meta?.seriesKey.isNotEmpty == true ? _meta!.seriesKey : null);

  Future<void> _loadSavedPosition() async {
    final key = _currentMediaKey;
    if (key == null) return;
    try {
      final entry = await PlaybackDb.instance.getHistory(key);
      if (entry != null && entry.positionMs > 5000 && !entry.completed) {
        _pendingResumeMs = entry.positionMs;
        if (_duration > Duration.zero) {
          _tryApplyPendingResume(_duration);
        }
      }
    } catch (_) {}
  }

  Future<void> _tryApplyPendingResume(Duration dur) async {
    final resumeMs = _pendingResumeMs;
    if (resumeMs == null || dur <= Duration.zero) return;
    _pendingResumeMs = null;
    if (resumeMs < dur.inMilliseconds * 0.94) {
      final target = Duration(milliseconds: resumeMs);
      await _engine.player.seek(target);
      _showSeekBadge('Продолжено с ${_fmtDuration(target)}');
    }
  }

  Future<void> _tryApplySeriesPrefs(
    List<dynamic> audioList,
    List<dynamic> subList,
  ) async {
    if (_appliedSeriesPref) return;
    final sk = _effectiveSeriesKey;
    if (sk == null || sk.isEmpty) return;
    final realAudio = _engine.audioTracks
        .where((t) => t.id != 'auto' && t.id != 'no')
        .toList();
    if (realAudio.isEmpty) return;
    _appliedSeriesPref = true;

    try {
      final pref = await PlaybackDb.instance.getSeriesPref(sk);
      if (pref == null) return;
      final audio = matchPreferredAudioTrack(_engine.audioTracks, pref);
      if (audio != null) {
        await _engine.setAudioTrack(audio);
      }
      final sub = matchPreferredSubtitleTrack(_engine.subtitleTracks, pref);
      if (sub != null) {
        await _engine.setSubtitleTrack(sub);
      }
    } catch (_) {}
  }

  Future<void> _saveSeriesAudioPref() async {
    final sk = _effectiveSeriesKey;
    if (sk == null || sk.isEmpty) return;
    try {
      final prev = await PlaybackDb.instance.getSeriesPref(sk);
      final track = _engine.currentAudioTrack;
      await PlaybackDb.instance.upsertSeriesPref(
        SeriesPreference(
          seriesKey: sk,
          audioLang: track.language,
          audioTitlePattern: track.title,
          subLang: prev?.subLang,
          subTitlePattern: prev?.subTitlePattern,
          subsEnabled: prev?.subsEnabled ?? false,
          updatedAt: DateTime.now().millisecondsSinceEpoch,
        ),
      );
    } catch (_) {}
  }

  Future<void> _saveSeriesSubPref() async {
    final sk = _effectiveSeriesKey;
    if (sk == null || sk.isEmpty) return;
    try {
      final prev = await PlaybackDb.instance.getSeriesPref(sk);
      final track = _engine.currentSubtitleTrack;
      final enabled = track.id != 'no';
      await PlaybackDb.instance.upsertSeriesPref(
        SeriesPreference(
          seriesKey: sk,
          audioLang: prev?.audioLang,
          audioTitlePattern: prev?.audioTitlePattern,
          subLang: enabled ? track.language : prev?.subLang,
          subTitlePattern: enabled ? track.title : prev?.subTitlePattern,
          subsEnabled: enabled,
          updatedAt: DateTime.now().millisecondsSinceEpoch,
        ),
      );
    } catch (_) {}
  }

  Future<void> _saveProgress() async {
    final key = _currentMediaKey;
    if (key == null || _duration <= Duration.zero) return;
    final posMs = _position.inMilliseconds;
    final durMs = _duration.inMilliseconds;
    final completed = durMs > 0 && posMs >= durMs * 0.94;
    try {
      await PlaybackDb.instance.upsertHistory(
        PlaybackEntry(
          mediaKey: key,
          title: _meta?.displayTitle.isNotEmpty == true
              ? _meta!.displayTitle
              : _title,
          subtitle: _meta?.episode != null
              ? 'S${(_meta?.season ?? 1).toString().padLeft(2, '0')}E${_meta!.episode.toString().padLeft(2, '0')}'
              : _title,
          posterUrl: widget.posterUrl,
          sourceType:
              widget.sourceType ?? (widget.torrentId != null ? 'torrent' : 'local'),
          sourceUri: widget.sourceUri ?? widget.url,
          torrentId: widget.torrentId,
          fileIdx: _currentFileIdx,
          seriesKey: _effectiveSeriesKey,
          season: _meta?.season,
          episode: _meta?.episode,
          positionMs: posMs,
          durationMs: durMs,
          completed: completed,
          updatedAt: DateTime.now().millisecondsSinceEpoch,
        ),
      );
    } catch (_) {}
  }

  void _checkPrebufferAndAutoNext(Duration pos) {
    if (!_hasNextEpisode || _duration <= const Duration(minutes: 2)) return;
    final remaining = _duration - pos;
    final nextIdx = _playlistIndex + 1;
    if (widget.torrentId != null &&
        _prebufferedIndex != nextIdx &&
        remaining.inSeconds <= 90) {
      _prebufferedIndex = nextIdx;
      final nextFile = widget.playlist[nextIdx];
      final epLabel = nextFile.meta.episode != null
          ? 'E${nextFile.meta.episode.toString().padLeft(2, '0')}'
          : 'след. серии';
      setState(() => _prebufferLabel = 'Предбуферизация $epLabel...');
      RustBridge.instance
          .prebufferFile(widget.torrentId!, nextFile.index, headMb: 16, tailMb: 2)
          .then((_) {
        if (mounted) {
          setState(() => _prebufferLabel = '$epLabel готова');
          Future.delayed(const Duration(seconds: 4), () {
            if (mounted && _prebufferLabel == '$epLabel готова') {
              setState(() => _prebufferLabel = null);
            }
          });
        }
      }).catchError((_) {
        if (mounted) setState(() => _prebufferLabel = null);
      });
    }
  }

  Future<void> _pollTorrent() async {
    final tid = widget.torrentId;
    if (tid == null) return;
    try {
      final info = await RustBridge.instance.getTorrent(tid);
      if (mounted && info != null) {
        setState(() => _torrentInfo = info);
      }
    } catch (_) {}
  }

  void _scheduleHudHide() {
    _hideTimer?.cancel();
    final sec = widget.settings.settings.hudAutoHideSec;
    if (!_hudVisible || !_playing || sec <= 0) return;
    _hideTimer = Timer(Duration(seconds: sec), () {
      if (mounted && _playing) {
        setState(() => _hudVisible = false);
      }
    });
  }

  void _toggleHud() {
    setState(() => _hudVisible = !_hudVisible);
    if (_hudVisible) {
      _scheduleHudHide();
    } else {
      _hideTimer?.cancel();
    }
  }

  Future<void> _switchEpisode(int index) async {
    if (index < 0 || index >= widget.playlist.length) return;
    final tid = widget.torrentId;
    if (tid == null) return;
    await _saveProgress();
    final file = widget.playlist[index];
    final url = await RustBridge.instance.getStreamUrl(tid, file.index);
    if (!mounted) return;
    setState(() {
      _playlistIndex = index;
      _title = file.fileName;
      _meta = file.meta;
      _currentFileIdx = file.index;
      _currentMediaKey = _torrentInfo != null
          ? 'torrent:${_torrentInfo!.infoHash}:${file.index}'
          : 'torrent_id:$tid:${file.index}';
      _position = Duration.zero;
      _duration = Duration.zero;
      _appliedSeriesPref = false;
      _autoNextDismissed = false;
      _autoNextTriggered = false;
      _prebufferLabel = null;
    });
    await _engine.open(url);
    await _loadSavedPosition();
    _scheduleHudHide();
  }

  void _showSeekBadge(String text) {
    _badgeTimer?.cancel();
    setState(() => _seekBadge = text);
    _badgeTimer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted) setState(() => _seekBadge = null);
    });
  }

  void _cycleAspectMode() {
    const vals = _AspectMode.values;
    setState(() {
      _aspectMode = vals[(_aspectMode.index + 1) % vals.length];
    });
    _showSeekBadge(_aspectMode.label);
    _scheduleHudHide();
  }

  void _setSleepTimer(int? minutes) {
    _sleepTimer?.cancel();
    setState(() {
      _sleepMinutes = minutes;
      _sleepUntil = (minutes != null && minutes > 0)
          ? DateTime.now().add(Duration(minutes: minutes))
          : null;
    });
    if (minutes != null && minutes > 0) {
      _sleepTimer = Timer(Duration(minutes: minutes), () async {
        if (!mounted) return;
        await _engine.player.pause();
        await _saveProgress();
        if (mounted) {
          setState(() {
            _sleepMinutes = null;
            _sleepUntil = null;
          });
          _showSeekBadge('Таймер сна: пауза');
        }
      });
    }
  }

  Future<void> _loadAniSkip() async {
    final ep = _meta?.episode;
    if (ep == null || ep <= 0) return;
    final title = _meta?.displayTitle.isNotEmpty == true
        ? _meta!.displayTitle
        : _title;
    final list = await SubtitlesAniSkipService.instance.fetchAniSkip(
      title: title,
      episode: ep,
    );
    if (mounted && list.isNotEmpty) {
      setState(() => _aniSkipIntervals = list);
    }
  }

  Future<void> _tryApplyAutoFrameRate(Duration dur) async {
    if (_afrApplied || dur <= Duration.zero) return;
    if (!widget.settings.settings.autoFrameRate) return;
    _afrApplied = true;
    final fps = await _engine.getVideoFps();
    if (fps == null || fps <= 0) return;
    final hz = await PlatformService.instance.setPreferredRefreshRate(fps);
    if (hz != null && mounted) {
      _showSeekBadge('AFR: ${fps.toStringAsFixed(2)} → ${hz.round()} Hz');
    }
  }

  @override
  void dispose() {
    _saveProgress();
    _sleepTimer?.cancel();
    _playPauseAnim.dispose();
    _saveTimer?.cancel();
    _hideTimer?.cancel();
    _torrentPollTimer?.cancel();
    _badgeTimer?.cancel();
    for (final sub in _subs) {
      sub.cancel();
    }
    _engine.dispose();
    PlatformService.instance.setPreferredRefreshRate(0);
    PlatformService.instance.setScreenBrightness(-1.0);
    PlatformService.instance.setImmersiveMode(false);
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    super.dispose();
  }

  Widget _buildVideoSurface() {
    final fit = switch (_aspectMode) {
      _AspectMode.contain => BoxFit.contain,
      _AspectMode.cover => BoxFit.cover,
      _AspectMode.fill => BoxFit.fill,
      _AspectMode.r16x9 || _AspectMode.r21x9 => BoxFit.fill,
    };

    final video = Video(
      controller: _engine.controller,
      controls: NoVideoControls,
      fit: fit,
    );

    if (_aspectMode == _AspectMode.r16x9) {
      return Center(child: AspectRatio(aspectRatio: 16 / 9, child: video));
    }
    if (_aspectMode == _AspectMode.r21x9) {
      return Center(child: AspectRatio(aspectRatio: 21 / 9, child: video));
    }
    return Center(child: video);
  }

  @override
  Widget build(BuildContext context) {
    final appSet = widget.settings.settings;
    final mode = appSet.glassMode;
    final hudOpacity = appSet.hudOpacity.clamp(0.35, 1.0);
    final size = MediaQuery.of(context).size;
    final seekStep = appSet.doubleTapSeekSec;

    return Focus(
      autofocus: true,
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        final k = event.logicalKey;
        if (k == LogicalKeyboardKey.select ||
            k == LogicalKeyboardKey.enter ||
            k == LogicalKeyboardKey.space ||
            k == LogicalKeyboardKey.mediaPlayPause) {
          _engine.togglePlayOrPause();
          setState(() => _hudVisible = true);
          _scheduleHudHide();
          return KeyEventResult.handled;
        }
        if (k == LogicalKeyboardKey.arrowLeft) {
          _engine.seekRelative(Duration(seconds: -seekStep));
          _showSeekBadge('-$seekStepс');
          return KeyEventResult.handled;
        }
        if (k == LogicalKeyboardKey.arrowRight) {
          _engine.seekRelative(Duration(seconds: seekStep));
          _showSeekBadge('+$seekStepс');
          return KeyEventResult.handled;
        }
        if (k == LogicalKeyboardKey.mediaFastForward) {
          _engine.seekRelative(const Duration(seconds: 30));
          _showSeekBadge('+30с');
          return KeyEventResult.handled;
        }
        if (k == LogicalKeyboardKey.mediaRewind) {
          _engine.seekRelative(const Duration(seconds: -30));
          _showSeekBadge('-30с');
          return KeyEventResult.handled;
        }
        if (k == LogicalKeyboardKey.arrowUp || k == LogicalKeyboardKey.arrowDown) {
          if (!_hudVisible) {
            final delta = k == LogicalKeyboardKey.arrowUp ? 10.0 : -10.0;
            _volume = (_volume + delta).clamp(0.0, 200.0);
            _engine.setVolume(_volume);
            _showSeekBadge('Громкость ${_volume.round()}%');
          } else {
            _scheduleHudHide();
          }
          return KeyEventResult.handled;
        }
        if (k == LogicalKeyboardKey.escape || k == LogicalKeyboardKey.goBack) {
          if (_hudVisible) {
            setState(() => _hudVisible = false);
            return KeyEventResult.handled;
          }
        }
        return KeyEventResult.ignored;
      },
      child: Scaffold(
        backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          _buildVideoSurface(),

          // Unified full-screen gesture layer — always reachable on empty space
          SizedBox.expand(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _toggleHud,
              onDoubleTapDown: _locked
                  ? null
                  : (details) {
                      final isLeft = details.localPosition.dx < size.width * 0.5;
                      final delta =
                          Duration(seconds: isLeft ? -seekStep : seekStep);
                      _engine.seekRelative(delta);
                      _showSeekBadge(isLeft ? '-$seekStepс' : '+$seekStepс');
                    },
              onLongPressStart: _locked
                  ? null
                  : (_) {
                      _baseRate = _engine.player.state.rate;
                      _engine.setRate(2.0);
                      setState(() => _isFastForward2x = true);
                    },
              onLongPressEnd: _locked
                  ? null
                  : (_) {
                      _engine.setRate(_baseRate);
                      setState(() => _isFastForward2x = false);
                    },
              onVerticalDragUpdate: _locked
                  ? null
                  : (details) {
                      final isLeft = details.localPosition.dx < size.width * 0.5;
                      final deltaNorm =
                          -(details.primaryDelta ?? 0.0) / (size.height * 0.65);
                      if (isLeft) {
                        _brightness = (_brightness + deltaNorm).clamp(0.02, 1.0);
                        PlatformService.instance.setScreenBrightness(_brightness);
                        setState(() => _gestureBrightness = _brightness);
                      } else {
                        _volume =
                            (_volume + deltaNorm * 200.0).clamp(0.0, 200.0);
                        _engine.setVolume(_volume);
                        setState(() => _gestureVolume = _volume);
                      }
                    },
              onVerticalDragEnd: (_) {
                if (mounted) {
                  setState(() {
                    _gestureBrightness = null;
                    _gestureVolume = null;
                  });
                }
              },
              onHorizontalDragStart: _locked
                  ? null
                  : (_) {
                      _dragStartPos = _position;
                      _horizAccumPx = 0.0;
                    },
              onHorizontalDragUpdate: _locked
                  ? null
                  : (details) {
                      if (_duration <= Duration.zero) return;
                      _horizAccumPx += details.primaryDelta ?? 0.0;
                      final secs = (_horizAccumPx / 6.0).round();
                      var target = _dragStartPos + Duration(seconds: secs);
                      if (target < Duration.zero) target = Duration.zero;
                      if (target > _duration) target = _duration;
                      setState(() {
                        _scrubTarget = target;
                        _scrubDelta = target - _dragStartPos;
                      });
                    },
              onHorizontalDragEnd: (_) async {
                final target = _scrubTarget;
                if (target != null) {
                  await _engine.player.seek(target);
                }
                if (mounted) {
                  setState(() {
                    _scrubTarget = null;
                    _scrubDelta = null;
                  });
                }
              },
            ),
          ),

          if (_buffering)
            const IgnorePointer(
              child: Center(
                child: CircularProgressIndicator(
                  strokeWidth: 2.5,
                  color: GlassColors.cyanAccent,
                ),
              ),
            ),

          if (_isFastForward2x)
            Positioned(
              top: 20,
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: Center(
                  child: LiquidGlassPill(
                    mode: mode,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.fast_forward_rounded,
                            size: 16, color: GlassColors.cyanAccent),
                        SizedBox(width: 5),
                        Text('2×',
                            style: TextStyle(
                                fontSize: 12.5, fontWeight: FontWeight.w700)),
                      ],
                    ),
                  ),
                ),
              ),
            ),

          if (_seekBadge != null)
            IgnorePointer(
              child: Center(
                child: LiquidGlassPill(
                  mode: mode,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: Text(
                    _seekBadge!,
                    style: const TextStyle(
                        fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ),

          if (_scrubTarget != null && _scrubDelta != null)
            IgnorePointer(
              child: Center(
                child: LiquidGlassPill(
                  mode: mode,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _fmtDuration(_scrubTarget!),
                        style: const TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        '${_scrubDelta!.isNegative ? "-" : "+"}${_fmtDuration(_scrubDelta!.abs())}',
                        style: const TextStyle(
                          fontSize: 12,
                          color: GlassColors.cyanAccent,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

          if (_gestureBrightness != null)
            Positioned(
              left: 24,
              top: 0,
              bottom: 0,
              child: IgnorePointer(
                child: Center(
                  child: _VerticalGauge(
                    mode: mode,
                    icon: Icons.brightness_6_rounded,
                    fraction: _gestureBrightness!,
                    label: '${(_gestureBrightness! * 100).round()}%',
                    accent: GlassColors.amber,
                  ),
                ),
              ),
            ),

          if (_gestureVolume != null)
            Positioned(
              right: 24,
              top: 0,
              bottom: 0,
              child: IgnorePointer(
                child: Center(
                  child: _VerticalGauge(
                    mode: mode,
                    icon: _gestureVolume! > 100
                        ? Icons.volume_up_rounded
                        : Icons.volume_down_rounded,
                    fraction: (_gestureVolume! / 200.0).clamp(0.0, 1.0),
                    label: '${_gestureVolume!.round()}%',
                    accent: _gestureVolume! > 100
                        ? GlassColors.coral
                        : GlassColors.cyanAccent,
                  ),
                ),
              ),
            ),

          if (_prebufferLabel != null)
            Positioned(
              top: 18,
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: Center(
                  child: LiquidGlassPill(
                    mode: mode,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.downloading_rounded,
                            size: 14, color: GlassColors.emerald),
                        const SizedBox(width: 5),
                        Text(
                          _prebufferLabel!,
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: GlassColors.emerald,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

          if (_hasNextEpisode &&
              !_autoNextDismissed &&
              _duration > const Duration(minutes: 1) &&
              (_duration - _position).inSeconds <= 15 &&
              (_duration - _position).inSeconds >= 0)
            Positioned(
              right: 20,
              bottom: 84,
              child: LiquidGlassContainer(
                mode: mode,
                borderRadius: 16,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Следующая через ${(_duration - _position).inSeconds}с',
                      style: const TextStyle(
                          fontSize: 12, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(width: 8),
                    LiquidGlassPill(
                      mode: mode,
                      tintColor: GlassColors.cyanAccent.withValues(alpha: 0.25),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 4),
                      onTap: () => _switchEpisode(_playlistIndex + 1),
                      child: const Text(
                        'Смотреть',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: GlassColors.cyanAccent,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    GestureDetector(
                      onTap: () => setState(() => _autoNextDismissed = true),
                      child: const Icon(Icons.close_rounded,
                          size: 17, color: Colors.white70),
                    ),
                  ],
                ),
              ),
            ),

          // AniSkip exact interval OR generic Skip Intro pill
          ...() {
            final activeSkip = _aniSkipIntervals
                .where((it) => it.contains(_position))
                .firstOrNull;
            if (activeSkip != null) {
              return [
                Positioned(
                  left: 20,
                  bottom: 84,
                  child: LiquidGlassPill(
                    mode: mode,
                    tintColor: GlassColors.violetAccent.withValues(alpha: 0.28),
                    onTap: () {
                      final target = Duration(
                        milliseconds: (activeSkip.endSec * 1000).round(),
                      );
                      _engine.player.seek(target);
                      _showSeekBadge(activeSkip.label);
                    },
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.skip_next_rounded,
                            size: 16, color: GlassColors.violetAccent),
                        const SizedBox(width: 5),
                        Text(
                          activeSkip.label,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: GlassColors.violetAccent,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ];
            }
            if (!_introDismissed &&
                (_effectiveSeriesKey != null || _meta?.episode != null) &&
                _position.inSeconds >= 15 &&
                _position.inSeconds <= 240) {
              return [
                Positioned(
                  left: 20,
                  bottom: 84,
                  child: LiquidGlassPill(
                    mode: mode,
                    tintColor: GlassColors.cyanAccent.withValues(alpha: 0.24),
                    onTap: () {
                      _engine.seekRelative(const Duration(seconds: 85));
                      setState(() => _introDismissed = true);
                      _showSeekBadge('+85с');
                    },
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.fast_forward_rounded,
                            size: 15, color: GlassColors.cyanAccent),
                        SizedBox(width: 5),
                        Text(
                          'Пропустить заставку',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: GlassColors.cyanAccent,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ];
            }
            return const <Widget>[];
          }(),

          // Minimalist HUD elements — edge-only, never blocking empty tap area!
          ..._buildMinimalistHudLayers(context, mode, hudOpacity, seekStep),
        ],
      ),
    ),
    );
  }

  List<Widget> _buildMinimalistHudLayers(
    BuildContext context,
    GlassQualityMode mode,
    double hudOpacity,
    int seekStep,
  ) {
    if (_locked) {
      return [
        Positioned(
          top: 12,
          right: 14,
          child: SafeArea(
            child: IgnorePointer(
              ignoring: !_hudVisible,
              child: AnimatedOpacity(
                opacity: _hudVisible ? hudOpacity : 0.0,
                duration: const Duration(milliseconds: 180),
                child: LiquidGlassIconButton(
                  mode: mode,
                  size: 38,
                  iconSize: 18,
                  icon: Icons.lock_outline_rounded,
                  iconColor: GlassColors.amber,
                  onPressed: () {
                    setState(() => _locked = false);
                    _scheduleHudHide();
                  },
                ),
              ),
            ),
          ),
        ),
      ];
    }

    final hasPrev = widget.playlist.isNotEmpty && _playlistIndex > 0;
    final hasNext = widget.playlist.isNotEmpty &&
        _playlistIndex < widget.playlist.length - 1;

    return [
      // Subtle top edge gradient (does not touch center of film)
      Positioned(
        top: 0,
        left: 0,
        right: 0,
        height: 82,
        child: IgnorePointer(
          child: AnimatedOpacity(
            opacity: _hudVisible ? hudOpacity : 0.0,
            duration: const Duration(milliseconds: 180),
            child: Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.black.withValues(alpha: 0.44),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
        ),
      ),

      // Subtle bottom edge gradient
      Positioned(
        bottom: 0,
        left: 0,
        right: 0,
        height: 100,
        child: IgnorePointer(
          child: AnimatedOpacity(
            opacity: _hudVisible ? hudOpacity : 0.0,
            duration: const Duration(milliseconds: 180),
            child: Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.bottomCenter,
                  end: Alignment.topCenter,
                  colors: [
                    Colors.black.withValues(alpha: 0.54),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
        ),
      ),

      // Top bar
      Positioned(
        top: 0,
        left: 0,
        right: 0,
        child: SafeArea(
          bottom: false,
          child: IgnorePointer(
            ignoring: !_hudVisible,
            child: AnimatedOpacity(
              opacity: _hudVisible ? hudOpacity : 0.0,
              duration: const Duration(milliseconds: 180),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                child: Row(
                  children: [
                    _SubtleIconBtn(
                      icon: Icons.arrow_back_ios_new_rounded,
                      size: 20,
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Row(
                        children: [
                          Flexible(
                            child: Text(
                              _meta?.displayTitle.isNotEmpty == true
                                  ? _meta!.displayTitle
                                  : _title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w600,
                                color: Colors.white,
                                shadows: [
                                  Shadow(blurRadius: 6, color: Colors.black87),
                                ],
                              ),
                            ),
                          ),
                          if (_meta?.season != null || _meta?.episode != null)
                            Padding(
                              padding: const EdgeInsets.only(left: 8),
                              child: Text(
                                'S${(_meta?.season ?? 1).toString().padLeft(2, '0')}'
                                'E${(_meta?.episode ?? 0).toString().padLeft(2, '0')}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: GlassColors.cyanAccent,
                                  shadows: [
                                    Shadow(
                                        blurRadius: 6, color: Colors.black87),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (_sleepMinutes != null) ...[
                      const SizedBox(width: 8),
                      Text(
                        _sleepMinutes == -1
                            ? '🌙 До конца'
                            : '🌙 ${(_sleepUntil?.difference(DateTime.now()).inMinutes ?? _sleepMinutes!).clamp(0, 99)}м',
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: GlassColors.amber,
                          fontWeight: FontWeight.w600,
                          shadows: [
                            Shadow(blurRadius: 6, color: Colors.black87),
                          ],
                        ),
                      ),
                    ],
                    if (_torrentInfo != null) ...[
                      const SizedBox(width: 8),
                      Text(
                        '${(_torrentInfo!.downloadSpeedBps / (1024 * 1024)).toStringAsFixed(1)} МБ/с • ${_torrentInfo!.peersConnected}п',
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: Colors.white70,
                          shadows: [
                            Shadow(blurRadius: 6, color: Colors.black87),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(width: 8),
                    _SubtleIconBtn(
                      icon: Icons.lock_open_rounded,
                      size: 19,
                      onPressed: () => setState(() => _locked = true),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),

      // Minimalist center controls (intrinsic size -> taps outside pass through!)
      Center(
        child: IgnorePointer(
          ignoring: !_hudVisible,
          child: AnimatedOpacity(
            opacity: _hudVisible ? hudOpacity : 0.0,
            duration: const Duration(milliseconds: 180),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.playlist.length > 1) ...[
                  _SubtleIconBtn(
                    icon: Icons.skip_previous_rounded,
                    size: 28,
                    color: hasPrev ? Colors.white : Colors.white30,
                    onPressed: hasPrev
                        ? () => _switchEpisode(_playlistIndex - 1)
                        : null,
                  ),
                  const SizedBox(width: 18),
                ],
                _SubtleIconBtn(
                  icon: Icons.replay_10_rounded,
                  size: 28,
                  onPressed: () {
                    _engine.seekRelative(Duration(seconds: -seekStep));
                    _scheduleHudHide();
                  },
                ),
                const SizedBox(width: 24),
                GestureDetector(
                  onTap: () {
                    _engine.togglePlayOrPause();
                    _scheduleHudHide();
                  },
                  child: SizedBox(
                    width: 54,
                    height: 54,
                    child: LiquidGlassContainer(
                      mode: mode,
                      borderRadius: 27,
                      tintColor: const Color(0x40101620),
                      blurSigma: 14,
                      animated: true,
                      child: Center(
                        child: AnimatedIcon(
                          icon: AnimatedIcons.play_pause,
                          progress: _playPauseAnim,
                          size: 30,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 24),
                _SubtleIconBtn(
                  icon: Icons.forward_10_rounded,
                  size: 28,
                  onPressed: () {
                    _engine.seekRelative(Duration(seconds: seekStep));
                    _scheduleHudHide();
                  },
                ),
                if (widget.playlist.length > 1) ...[
                  const SizedBox(width: 18),
                  _SubtleIconBtn(
                    icon: Icons.skip_next_rounded,
                    size: 28,
                    color: hasNext ? Colors.white : Colors.white30,
                    onPressed: hasNext
                        ? () => _switchEpisode(_playlistIndex + 1)
                        : null,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),

      // Ultra-slim floating bottom bar
      Positioned(
        bottom: 0,
        left: 0,
        right: 0,
        child: SafeArea(
          top: false,
          child: IgnorePointer(
            ignoring: !_hudVisible,
            child: AnimatedOpacity(
              opacity: _hudVisible ? hudOpacity : 0.0,
              duration: const Duration(milliseconds: 180),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: LiquidGlassContainer(
                  mode: mode,
                  borderRadius: 18,
                  padding: const EdgeInsets.fromLTRB(12, 4, 10, 6),
                  tintColor: const Color(0x480A0E16),
                  blurSigma: 12,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: 2.5,
                          thumbShape: const RoundSliderThumbShape(
                              enabledThumbRadius: 5.5),
                          overlayShape: const RoundSliderOverlayShape(
                              overlayRadius: 12),
                          activeTrackColor: GlassColors.cyanAccent,
                          secondaryActiveTrackColor:
                              Colors.white.withValues(alpha: 0.25),
                          inactiveTrackColor:
                              Colors.white.withValues(alpha: 0.14),
                          thumbColor: Colors.white,
                        ),
                        child: Slider(
                          min: 0,
                          max: _duration.inMilliseconds > 0
                              ? _duration.inMilliseconds.toDouble()
                              : 1.0,
                          value: _position.inMilliseconds
                              .clamp(
                                  0,
                                  _duration.inMilliseconds > 0
                                      ? _duration.inMilliseconds
                                      : 1)
                              .toDouble(),
                          secondaryTrackValue: _buffer.inMilliseconds
                              .clamp(
                                  0,
                                  _duration.inMilliseconds > 0
                                      ? _duration.inMilliseconds
                                      : 1)
                              .toDouble(),
                          onChanged: (v) {
                            _hideTimer?.cancel();
                            setState(() => _position =
                                Duration(milliseconds: v.round()));
                          },
                          onChangeEnd: (v) async {
                            await _engine.player
                                .seek(Duration(milliseconds: v.round()));
                            _scheduleHudHide();
                          },
                        ),
                      ),
                      Row(
                        children: [
                          Text(
                            '${_fmtDuration(_position)} / ${_fmtDuration(_duration)}',
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: Colors.white70,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const Spacer(),
                          _CompactAction(
                            icon: Icons.audiotrack_rounded,
                            label: 'Аудио',
                            onTap: () => _showAudioPicker(mode),
                          ),
                          _CompactAction(
                            icon: Icons.subtitles_rounded,
                            label: 'Субт.',
                            onTap: () => _showSubtitlePicker(mode),
                          ),
                          if (widget.playlist.length > 1)
                            _CompactAction(
                              icon: Icons.playlist_play_rounded,
                              label: 'Серии',
                              onTap: () => _showEpisodePicker(mode),
                            ),
                          _CompactAction(
                            icon: Icons.aspect_ratio_rounded,
                            label: _aspectMode.label,
                            onTap: _cycleAspectMode,
                          ),
                          _CompactAction(
                            icon: Icons.settings_rounded,
                            label: '',
                            onTap: () => _showPlayerSettingsSheet(mode),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ];
  }

  Future<void> _showAudioPicker(GlassQualityMode mode) async {
    _hideTimer?.cancel();
    final tracks = _engine.audioTracks;
    final current = _engine.currentAudioTrack;
    await showLiquidGlassSheet(
      context: context,
      mode: mode,
      builder: (ctx) => ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 280),
        child: ListView(
          shrinkWrap: true,
          children: [
            const Text('Аудиодорожка',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            const SizedBox(height: 10),
            for (final t in tracks)
              ListTile(
                dense: true,
                leading: Icon(
                  t.id == current.id
                      ? Icons.radio_button_checked
                      : Icons.radio_button_off,
                  color: GlassColors.cyanAccent,
                ),
                title: Text(
                  t.title?.isNotEmpty == true
                      ? '${t.title} (${t.language ?? t.id})'
                      : (t.language ?? t.id),
                ),
                onTap: () async {
                  await _engine.setAudioTrack(t);
                  await _saveSeriesAudioPref();
                  if (ctx.mounted) Navigator.of(ctx).pop();
                },
              ),
          ],
        ),
      ),
    );
    _scheduleHudHide();
  }

  Future<void> _showSubtitlePicker(GlassQualityMode mode) async {
    _hideTimer?.cancel();
    final tracks = _engine.subtitleTracks;
    final current = _engine.currentSubtitleTrack;
    await showLiquidGlassSheet(
      context: context,
      mode: mode,
      builder: (ctx) => ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 340),
        child: ListView(
          shrinkWrap: true,
          children: [
            Row(
              children: [
                const Text('Субтитры',
                    style:
                        TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                const Spacer(),
                if (widget.imdbId != null && widget.imdbId!.isNotEmpty)
                  LiquidGlassPill(
                    mode: mode,
                    tintColor: GlassColors.cyanAccent.withValues(alpha: 0.22),
                    onTap: () {
                      Navigator.of(ctx).pop();
                      _showOnlineSubtitlesSheet(mode);
                    },
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.cloud_download_outlined,
                            size: 14, color: GlassColors.cyanAccent),
                        SizedBox(width: 5),
                        Text(
                          'Онлайн (OpenSubtitles)',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: GlassColors.cyanAccent,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            for (final t in tracks)
              ListTile(
                dense: true,
                leading: Icon(
                  t.id == current.id
                      ? Icons.radio_button_checked
                      : Icons.radio_button_off,
                  color: GlassColors.violetAccent,
                ),
                title: Text(
                  t.id == 'no'
                      ? 'Отключены'
                      : (t.title?.isNotEmpty == true
                          ? '${t.title} (${t.language ?? t.id})'
                          : (t.language ?? t.id)),
                ),
                onTap: () async {
                  await _engine.setSubtitleTrack(t);
                  await _saveSeriesSubPref();
                  if (ctx.mounted) Navigator.of(ctx).pop();
                },
              ),
          ],
        ),
      ),
    );
    _scheduleHudHide();
  }

  Future<void> _showOnlineSubtitlesSheet(GlassQualityMode mode) async {
    final imdb = widget.imdbId;
    if (imdb == null || imdb.isEmpty) return;
    final type = widget.mediaType ?? 'movie';
    final ep = _meta?.episode;
    final s = _meta?.season ?? 1;
    final queryId = (type == 'series' && ep != null && !imdb.contains(':'))
        ? '$imdb:$s:$ep'
        : imdb;

    await showLiquidGlassSheet(
      context: context,
      mode: mode,
      builder: (ctx) => FutureBuilder<List<OnlineSubtitle>>(
        future: SubtitlesAniSkipService.instance.fetchSubtitles(
          type: type,
          imdbId: queryId,
          addons: widget.settings.settings.addons,
        ),
        builder: (ctx, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const Padding(
              padding: EdgeInsets.symmetric(vertical: 28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(color: GlassColors.cyanAccent),
                  SizedBox(height: 12),
                  Text('Поиск субтитров OpenSubtitles...'),
                ],
              ),
            );
          }
          final subs = snap.data ?? const [];
          if (subs.isEmpty) {
            return const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Text('Онлайн-субтитры не найдены.'),
            );
          }
          return ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 360),
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: subs.length,
              itemBuilder: (_, i) {
                final sub = subs[i];
                return ListTile(
                  dense: true,
                  leading: const Icon(Icons.subtitles_outlined,
                      color: GlassColors.cyanAccent),
                  title: Text(sub.label),
                  subtitle: Text(sub.id,
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  onTap: () async {
                    await _engine.setSubtitleTrack(
                      SubtitleTrack.uri(
                        sub.url,
                        title: sub.label,
                        language: sub.lang,
                      ),
                    );
                    if (ctx.mounted) Navigator.of(ctx).pop();
                    _showSeekBadge('Субтитры: ${sub.label}');
                  },
                );
              },
            ),
          );
        },
      ),
    );
    _scheduleHudHide();
  }

  Future<void> _showEpisodePicker(GlassQualityMode mode) async {
    _hideTimer?.cancel();
    await showLiquidGlassSheet(
      context: context,
      mode: mode,
      builder: (ctx) => ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 300),
        child: ListView.builder(
          shrinkWrap: true,
          itemCount: widget.playlist.length,
          itemBuilder: (_, i) {
            final f = widget.playlist[i];
            final active = i == _playlistIndex;
            return ListTile(
              dense: true,
              leading: Icon(
                active ? Icons.play_circle_filled : Icons.movie_outlined,
                color: active ? GlassColors.cyanAccent : Colors.white54,
              ),
              title: Text(
                f.fileName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontWeight: active ? FontWeight.w700 : FontWeight.w400,
                  color: active ? GlassColors.cyanAccent : Colors.white,
                ),
              ),
              onTap: () {
                Navigator.of(ctx).pop();
                _switchEpisode(i);
              },
            );
          },
        ),
      ),
    );
    _scheduleHudHide();
  }

  Future<void> _showPlayerSettingsSheet(GlassQualityMode mode) async {
    _hideTimer?.cancel();
    await showLiquidGlassSheet(
      context: context,
      mode: mode,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          final s = widget.settings.settings;
          return ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(ctx).size.height * 0.72,
            ),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'Настройки плеера',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 12),

                  const Text('Скорость воспроизведения',
                      style: TextStyle(
                          fontSize: 12.5, color: GlassColors.textSecondary)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    children: [
                      for (final sp in const [0.5, 0.75, 1.0, 1.25, 1.5, 2.0])
                        ChoiceChip(
                          label: Text('$sp×'),
                          selected:
                              (_engine.player.state.rate - sp).abs() < 0.05,
                          onSelected: (_) async {
                            await _engine.setRate(sp);
                            setSheet(() {});
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),

                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Ночной режим (выравнивание звука)'),
                    value: _nightMode,
                    activeThumbColor: GlassColors.cyanAccent,
                    onChanged: (v) async {
                      await _engine.setNightMode(v);
                      setState(() => _nightMode = v);
                      setSheet(() {});
                    },
                  ),

                  const Text('Масштаб экрана',
                      style: TextStyle(
                          fontSize: 12.5, color: GlassColors.textSecondary)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    children: [
                      for (final am in _AspectMode.values)
                        ChoiceChip(
                          label: Text(am.label),
                          selected: _aspectMode == am,
                          onSelected: (_) {
                            setState(() => _aspectMode = am);
                            setSheet(() {});
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  // Audio & Sub sync
                  Row(
                    children: [
                      const Expanded(child: Text('Сдвиг аудио')),
                      IconButton(
                        icon: const Icon(Icons.remove_circle_outline, size: 20),
                        onPressed: () async {
                          _audioDelayMs = (_audioDelayMs - 50).clamp(-2000, 2000);
                          await _engine.setAudioDelayMs(_audioDelayMs);
                          setSheet(() {});
                        },
                      ),
                      Text('$_audioDelayMs мс',
                          style: const TextStyle(fontWeight: FontWeight.w700)),
                      IconButton(
                        icon: const Icon(Icons.add_circle_outline, size: 20),
                        onPressed: () async {
                          _audioDelayMs = (_audioDelayMs + 50).clamp(-2000, 2000);
                          await _engine.setAudioDelayMs(_audioDelayMs);
                          setSheet(() {});
                        },
                      ),
                    ],
                  ),
                  Row(
                    children: [
                      const Expanded(child: Text('Сдвиг субтитров')),
                      IconButton(
                        icon: const Icon(Icons.remove_circle_outline, size: 20),
                        onPressed: () async {
                          _subDelayMs = (_subDelayMs - 100).clamp(-5000, 5000);
                          await _engine.setSubDelayMs(_subDelayMs);
                          setSheet(() {});
                        },
                      ),
                      Text('$_subDelayMs мс',
                          style: const TextStyle(fontWeight: FontWeight.w700)),
                      IconButton(
                        icon: const Icon(Icons.add_circle_outline, size: 20),
                        onPressed: () async {
                          _subDelayMs = (_subDelayMs + 100).clamp(-5000, 5000);
                          await _engine.setSubDelayMs(_subDelayMs);
                          setSheet(() {});
                        },
                      ),
                    ],
                  ),

                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Размер субтитров'),
                      Text('${s.subtitleScale.toStringAsFixed(1)}×',
                          style: const TextStyle(fontWeight: FontWeight.w700)),
                    ],
                  ),
                  Slider(
                    min: 0.6,
                    max: 1.8,
                    divisions: 12,
                    value: s.subtitleScale.clamp(0.6, 1.8),
                    activeColor: GlassColors.violetAccent,
                    onChanged: (v) async {
                      await _engine.setSubScale(v);
                      await widget.settings.update(s.copyWith(subtitleScale: v));
                      setSheet(() {});
                    },
                  ),

                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Прозрачность меню'),
                      Text('${(s.hudOpacity * 100).round()}%',
                          style: const TextStyle(fontWeight: FontWeight.w700)),
                    ],
                  ),
                  Slider(
                    min: 0.35,
                    max: 1.0,
                    divisions: 13,
                    value: s.hudOpacity.clamp(0.35, 1.0),
                    activeColor: GlassColors.cyanAccent,
                    onChanged: (v) async {
                      await widget.settings.update(s.copyWith(hudOpacity: v));
                      setState(() {});
                      setSheet(() {});
                    },
                  ),

                  const Text('Автоскрытие меню',
                      style: TextStyle(
                          fontSize: 12.5, color: GlassColors.textSecondary)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    children: [
                      for (final sec in const [2, 3, 5, 0])
                        ChoiceChip(
                          label: Text(sec == 0 ? 'Выкл' : '$secс'),
                          selected: s.hudAutoHideSec == sec,
                          onSelected: (_) async {
                            await widget.settings
                                .update(s.copyWith(hudAutoHideSec: sec));
                            setSheet(() {});
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),

                  const Text('Шаг двойного тапа',
                      style: TextStyle(
                          fontSize: 12.5, color: GlassColors.textSecondary)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    children: [
                      for (final step in const [5, 10, 15, 30])
                        ChoiceChip(
                          label: Text('$stepс'),
                          selected: s.doubleTapSeekSec == step,
                          onSelected: (_) async {
                            await widget.settings
                                .update(s.copyWith(doubleTapSeekSec: step));
                            setSheet(() {});
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),

                  const Text('Стиль стекла HUD',
                      style: TextStyle(
                          fontSize: 12.5, color: GlassColors.textSecondary)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    children: [
                      for (final gm in GlassQualityMode.values)
                        ChoiceChip(
                          label: Text(gm.label),
                          selected: s.glassMode == gm,
                          onSelected: (_) async {
                            await widget.settings
                                .update(s.copyWith(glassMode: gm));
                            setState(() {});
                            setSheet(() {});
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),

                  const Text('Таймер сна',
                      style: TextStyle(
                          fontSize: 12.5, color: GlassColors.textSecondary)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final opt in const [
                        (null, 'Выкл'),
                        (15, '15 мин'),
                        (30, '30 мин'),
                        (45, '45 мин'),
                        (60, '60 мин'),
                        (-1, 'В конце серии'),
                      ])
                        ChoiceChip(
                          label: Text(opt.$2),
                          selected: _sleepMinutes == opt.$1,
                          onSelected: (_) {
                            _setSleepTimer(opt.$1);
                            setSheet(() {});
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),

                  const Text('Апскейлер 4K (GPU-шейдеры)',
                      style: TextStyle(
                          fontSize: 12.5, color: GlassColors.textSecondary)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final up in UpscalerMode.values)
                        ChoiceChip(
                          label: Text(up.label),
                          selected: s.upscalerMode == up,
                          onSelected: (_) async {
                            await _engine.setUpscalerMode(up);
                            await widget.settings
                                .update(s.copyWith(upscalerMode: up));
                            setSheet(() {});
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),

                  const Text('Декодер (hwdec)',
                      style: TextStyle(
                          fontSize: 12.5, color: GlassColors.textSecondary)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    children: [
                      for (final hw in const ['mediacodec-copy', 'mediacodec', 'no'])
                        ChoiceChip(
                          label: Text(hw),
                          selected: s.hwdecMode == hw,
                          onSelected: (_) async {
                            await _engine.setHwdec(hw);
                            await widget.settings
                                .update(s.copyWith(hwdecMode: hw));
                            setSheet(() {});
                          },
                        ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    _scheduleHudHide();
  }

  String _fmtDuration(Duration d) {
    final totalSecs = d.inSeconds;
    final h = totalSecs ~/ 3600;
    final m = (totalSecs % 3600) ~/ 60;
    final s = totalSecs % 60;
    if (h > 0) {
      return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }
}

class _SubtleIconBtn extends StatelessWidget {
  final IconData icon;
  final double size;
  final Color color;
  final VoidCallback? onPressed;

  const _SubtleIconBtn({
    required this.icon,
    this.size = 24,
    this.color = Colors.white,
    this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onPressed,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: Icon(
          icon,
          size: size,
          color: color,
          shadows: const [
            Shadow(blurRadius: 8, color: Colors.black87),
          ],
        ),
      ),
    );
  }
}

class _CompactAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _CompactAction({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: Colors.white70),
            if (label.isNotEmpty) ...[
              const SizedBox(width: 4),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 11.5,
                  color: Colors.white70,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _VerticalGauge extends StatelessWidget {
  final GlassQualityMode mode;
  final IconData icon;
  final double fraction;
  final String label;
  final Color accent;

  const _VerticalGauge({
    required this.mode,
    required this.icon,
    required this.fraction,
    required this.label,
    required this.accent,
  });

  @override
  Widget build(BuildContext context) {
    return LiquidGlassContainer(
      mode: mode,
      borderRadius: 20,
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: accent),
          const SizedBox(height: 6),
          SizedBox(
            width: 5,
            height: 96,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: Stack(
                alignment: Alignment.bottomCenter,
                children: [
                  Container(color: Colors.white.withValues(alpha: 0.16)),
                  FractionallySizedBox(
                    heightFactor: fraction.clamp(0.0, 1.0),
                    child: Container(color: accent),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(label,
              style:
                  const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700)),
        ],
      ),
    );
  }
}
