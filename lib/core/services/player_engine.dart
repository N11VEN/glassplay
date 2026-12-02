import 'dart:io';

import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path_provider/path_provider.dart';

import '../theme/glass_theme.dart';

class PlayerEngine {
  static String? _casShaderPath;
  static String? _animeShaderPath;

  static Future<void> prepareShaders() async {
    if (_casShaderPath != null && _animeShaderPath != null) return;
    try {
      final dir = await getApplicationSupportDirectory();
      final shaderDir = Directory('${dir.path}/mpv_shaders');
      if (!shaderDir.existsSync()) {
        shaderDir.createSync(recursive: true);
      }
      final casFile = File('${shaderDir.path}/cas_sharpen.glsl');
      final animeFile = File('${shaderDir.path}/anime_upscale.glsl');
      await casFile.writeAsBytes(
        (await rootBundle.load('assets/mpv_shaders/cas_sharpen.glsl'))
            .buffer
            .asUint8List(),
        flush: true,
      );
      await animeFile.writeAsBytes(
        (await rootBundle.load('assets/mpv_shaders/anime_upscale.glsl'))
            .buffer
            .asUint8List(),
        flush: true,
      );
      _casShaderPath = casFile.path;
      _animeShaderPath = animeFile.path;
    } catch (_) {}
  }

  late final Player player;
  late final VideoController controller;
  String _hwdecMode = 'mediacodec-copy';

  PlayerEngine({String hwdecMode = 'mediacodec-copy'}) {
    _hwdecMode = hwdecMode;
    player = Player(
      configuration: const PlayerConfiguration(
        bufferSize: 64 * 1024 * 1024,
      ),
    );
    controller = VideoController(player);
    _configureMpv();
  }

  Future<void> _configureMpv() async {
    final platform = player.platform;
    if (platform is NativePlayer) {
      await platform.setProperty('hwdec', _hwdecMode);
      await platform.setProperty('demuxer-max-bytes', '64MiB');
      await platform.setProperty('demuxer-max-back-bytes', '32MiB');
      await platform.setProperty('cache', 'yes');
      await platform.setProperty('volume-max', '200');
      await platform.setProperty('sub-auto', 'fuzzy');
    }
  }

  Future<void> setHwdec(String mode) async {
    _hwdecMode = mode;
    final platform = player.platform;
    if (platform is NativePlayer) {
      await platform.setProperty('hwdec', mode);
    }
  }

  Future<void> setUpscalerMode(UpscalerMode mode) async {
    final platform = player.platform;
    if (platform is! NativePlayer) return;
    await prepareShaders();

    switch (mode) {
      case UpscalerMode.off:
        await platform.setProperty('scale', 'bilinear');
        await platform.setProperty('glsl-shaders', '');
      case UpscalerMode.cinemaCas:
        await platform.setProperty('scale', 'spline36');
        await platform.setProperty('dscale', 'mitchell');
        await platform.setProperty('correct-downscaling', 'yes');
        await platform.setProperty('glsl-shaders', _casShaderPath ?? '');
      case UpscalerMode.cinemaMax:
        await platform.setProperty('scale', 'ewa_lanczossharp');
        await platform.setProperty('dscale', 'mitchell');
        await platform.setProperty('correct-downscaling', 'yes');
        await platform.setProperty('sigmoid-upscaling', 'yes');
        await platform.setProperty('glsl-shaders', _casShaderPath ?? '');
      case UpscalerMode.anime4k:
        await platform.setProperty('scale', 'spline36');
        final chain = [
          if (_animeShaderPath != null) _animeShaderPath!,
          if (_casShaderPath != null) _casShaderPath!,
        ].join(':');
        await platform.setProperty('glsl-shaders', chain);
    }
  }

  Future<double?> getVideoFps() async {
    final platform = player.platform;
    if (platform is! NativePlayer) return null;
    try {
      final raw = await platform.getProperty('container-fps');
      final parsed = double.tryParse(raw);
      if (parsed != null && parsed > 1.0) return parsed;
      final est = await platform.getProperty('estimated-vf-fps');
      final estParsed = double.tryParse(est);
      if (estParsed != null && estParsed > 1.0) return estParsed;
    } catch (_) {}
    return null;
  }

  Future<void> open(String uri) async {
    await player.open(Media(uri), play: true);
  }

  Future<void> togglePlayOrPause() async {
    await player.playOrPause();
  }

  Future<void> seekRelative(Duration delta) async {
    final pos = player.state.position;
    final dur = player.state.duration;
    var target = pos + delta;
    if (target < Duration.zero) target = Duration.zero;
    if (dur > Duration.zero && target > dur) target = dur;
    await player.seek(target);
  }

  Future<void> setRate(double rate) async {
    await player.setRate(rate.clamp(0.25, 4.0));
  }

  Future<void> setVolume(double vol) async {
    await player.setVolume(vol.clamp(0.0, 200.0));
  }

  Future<void> setNightMode(bool enabled) async {
    final platform = player.platform;
    if (platform is NativePlayer) {
      await platform.setProperty(
        'af',
        enabled ? 'dynaudnorm=f=150:g=15:p=0.95' : '',
      );
    }
  }

  Future<void> setAudioDelayMs(int ms) async {
    final platform = player.platform;
    if (platform is NativePlayer) {
      await platform.setProperty(
        'audio-delay',
        (ms / 1000.0).toStringAsFixed(3),
      );
    }
  }

  Future<void> setSubDelayMs(int ms) async {
    final platform = player.platform;
    if (platform is NativePlayer) {
      await platform.setProperty(
        'sub-delay',
        (ms / 1000.0).toStringAsFixed(3),
      );
    }
  }

  Future<void> setSubScale(double scale) async {
    final platform = player.platform;
    if (platform is NativePlayer) {
      await platform.setProperty(
        'sub-scale',
        scale.clamp(0.4, 2.5).toStringAsFixed(2),
      );
    }
  }

  List<AudioTrack> get audioTracks => player.state.tracks.audio;
  List<SubtitleTrack> get subtitleTracks => player.state.tracks.subtitle;
  AudioTrack get currentAudioTrack => player.state.track.audio;
  SubtitleTrack get currentSubtitleTrack => player.state.track.subtitle;

  Future<void> setAudioTrack(AudioTrack track) async {
    await player.setAudioTrack(track);
  }

  Future<void> setSubtitleTrack(SubtitleTrack track) async {
    await player.setSubtitleTrack(track);
  }

  Future<void> dispose() async {
    await player.dispose();
  }
}
