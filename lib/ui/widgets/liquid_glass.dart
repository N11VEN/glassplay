import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/glass_theme.dart';

class LiquidGlassSurfaceStyle {
  static AppDesignTheme activeTheme = AppDesignTheme.liquidGlass;
  static M3AccentPreset activeM3Accent = M3AccentPreset.ocean;
}

class LiquidGlassShaderLoader {
  static ui.FragmentProgram? _program;
  static bool _attempted = false;

  static ui.FragmentProgram? get program => _program;

  static Future<void> load() async {
    if (_attempted) return;
    _attempted = true;
    try {
      _program = await ui.FragmentProgram.fromAsset('shaders/liquid_glass.frag');
    } catch (_) {
      _program = null;
    }
  }
}

class LiquidGlassContainer extends StatefulWidget {
  final Widget child;
  final GlassQualityMode mode;
  final double borderRadius;
  final EdgeInsetsGeometry? padding;
  final Color? tintColor;
  final double blurSigma;
  final double intensity;
  final BorderRadius? customRadius;
  final bool animated;
  final bool useBlur;

  const LiquidGlassContainer({
    super.key,
    required this.child,
    this.mode = GlassQualityMode.full,
    this.borderRadius = 22,
    this.padding,
    this.tintColor,
    this.blurSigma = 18,
    this.intensity = 1.0,
    this.customRadius,
    this.animated = false,
    this.useBlur = false,
  });

  @override
  State<LiquidGlassContainer> createState() => _LiquidGlassContainerState();
}

class _LiquidGlassContainerState extends State<LiquidGlassContainer>
    with SingleTickerProviderStateMixin {
  AnimationController? _ctrl;

  @override
  void initState() {
    super.initState();
    _syncAnim();
  }

  @override
  void didUpdateWidget(covariant LiquidGlassContainer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animated != widget.animated || oldWidget.mode != widget.mode) {
      _syncAnim();
    }
  }

  void _syncAnim() {
    final shouldAnim = widget.animated &&
        widget.mode == GlassQualityMode.full &&
        LiquidGlassSurfaceStyle.activeTheme == AppDesignTheme.liquidGlass;
    if (shouldAnim && _ctrl == null) {
      _ctrl = AnimationController(
        vsync: this,
        duration: const Duration(seconds: 7),
      )..repeat();
    } else if (!shouldAnim && _ctrl != null) {
      _ctrl?.dispose();
      _ctrl = null;
    }
  }

  @override
  void dispose() {
    _ctrl?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final radius =
        widget.customRadius ?? BorderRadius.circular(widget.borderRadius);

    if (LiquidGlassSurfaceStyle.activeTheme == AppDesignTheme.material3) {
      final scheme = Theme.of(context).colorScheme;
      return Material(
        color: scheme.surfaceContainerHigh,
        borderRadius: radius,
        elevation: 1,
        child: Container(
          padding: widget.padding,
          decoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(
              color: scheme.outlineVariant.withValues(alpha: 0.45),
              width: 1,
            ),
          ),
          child: widget.child,
        ),
      );
    }

    final effectiveTint = widget.tintColor ?? const Color(0x38131A26);

    if (widget.mode == GlassQualityMode.oled) {
      return ClipRRect(
        borderRadius: radius,
        child: Container(
          padding: widget.padding,
          decoration: BoxDecoration(
            color: const Color(0xE00A0D13),
            borderRadius: radius,
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.14),
              width: 1,
            ),
          ),
          child: widget.child,
        ),
      );
    }

    final program = widget.mode == GlassQualityMode.full
        ? LiquidGlassShaderLoader.program
        : null;

    Widget surface = Container(
      padding: widget.padding,
      decoration: program == null
          ? BoxDecoration(
              borderRadius: radius,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Colors.white.withValues(alpha: 0.13),
                  effectiveTint,
                  Colors.white.withValues(alpha: 0.04),
                ],
              ),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.20),
                width: 1,
              ),
            )
          : null,
      child: widget.child,
    );

    if (program != null) {
      if (_ctrl != null) {
        surface = AnimatedBuilder(
          animation: _ctrl!,
          builder: (context, child) {
            return CustomPaint(
              painter: _LiquidGlassPainter(
                program: program,
                radius: widget.borderRadius,
                tint: effectiveTint,
                intensity: widget.intensity,
                time: _ctrl!.value * math.pi * 2,
              ),
              child: child,
            );
          },
          child: surface,
        );
      } else {
        surface = CustomPaint(
          painter: _LiquidGlassPainter(
            program: program,
            radius: widget.borderRadius,
            tint: effectiveTint,
            intensity: widget.intensity,
            time: 0.0,
          ),
          child: surface,
        );
      }
    }

    if (!widget.useBlur) {
      return ClipRRect(
        borderRadius: radius,
        child: surface,
      );
    }

    final sigma = widget.mode == GlassQualityMode.full ? widget.blurSigma : 10.0;
    return ClipRRect(
      borderRadius: radius,
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
        child: surface,
      ),
    );
  }
}

class _LiquidGlassPainter extends CustomPainter {
  final ui.FragmentProgram program;
  final double radius;
  final Color tint;
  final double intensity;
  final double time;

  _LiquidGlassPainter({
    required this.program,
    required this.radius,
    required this.tint,
    required this.intensity,
    required this.time,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final shader = program.fragmentShader();
    shader.setFloat(0, size.width);
    shader.setFloat(1, size.height);
    shader.setFloat(2, radius);
    shader.setFloat(3, time);
    shader.setFloat(4, intensity);
    shader.setFloat(5, tint.r);
    shader.setFloat(6, tint.g);
    shader.setFloat(7, tint.b);
    shader.setFloat(8, tint.a);

    final paint = Paint()..shader = shader;
    canvas.drawRect(Offset.zero & size, paint);
  }

  @override
  bool shouldRepaint(covariant _LiquidGlassPainter oldDelegate) {
    return oldDelegate.radius != radius ||
        oldDelegate.tint != tint ||
        oldDelegate.intensity != intensity ||
        oldDelegate.time != time;
  }
}

class TvFocusableGlass extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final ValueChanged<bool>? onFocusChange;
  final double borderRadius;
  final double focusScale;
  final bool autofocus;

  const TvFocusableGlass({
    super.key,
    required this.child,
    this.onTap,
    this.onFocusChange,
    this.borderRadius = 18,
    this.focusScale = 1.05,
    this.autofocus = false,
  });

  @override
  State<TvFocusableGlass> createState() => _TvFocusableGlassState();
}

class _TvFocusableGlassState extends State<TvFocusableGlass> {
  bool _focused = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final scale = _pressed ? 0.96 : (_focused ? widget.focusScale : 1.0);
    final accent = LiquidGlassSurfaceStyle.activeTheme == AppDesignTheme.material3
        ? Theme.of(context).colorScheme.primary
        : GlassColors.cyanAccent;

    return Focus(
      autofocus: widget.autofocus,
      onFocusChange: (f) {
        setState(() => _focused = f);
        widget.onFocusChange?.call(f);
      },
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent &&
            (event.logicalKey == LogicalKeyboardKey.select ||
                event.logicalKey == LogicalKeyboardKey.enter ||
                event.logicalKey == LogicalKeyboardKey.space)) {
          widget.onTap?.call();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: GestureDetector(
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        onTap: widget.onTap,
        behavior: HitTestBehavior.opaque,
        child: AnimatedScale(
          scale: scale,
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(widget.borderRadius),
              border: _focused ? Border.all(color: accent, width: 2) : null,
              boxShadow: _focused
                  ? [
                      BoxShadow(
                        color: accent.withValues(alpha: 0.32),
                        blurRadius: 16,
                        spreadRadius: 1,
                      ),
                    ]
                  : null,
            ),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

class StaggeredEntrance extends StatelessWidget {
  final Widget child;
  final int index;

  const StaggeredEntrance({
    super.key,
    required this.child,
    this.index = 0,
  });

  @override
  Widget build(BuildContext context) {
    final delayMs = (index.clamp(0, 6) * 28);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.0, end: 1.0),
      duration: Duration(milliseconds: 220 + delayMs),
      curve: Curves.easeOutCubic,
      builder: (context, val, c) {
        return Opacity(
          opacity: val,
          child: Transform.translate(
            offset: Offset(0, (1.0 - val) * 10),
            child: c,
          ),
        );
      },
      child: child,
    );
  }
}

class LiquidGlassPill extends StatelessWidget {
  final Widget child;
  final GlassQualityMode mode;
  final EdgeInsetsGeometry padding;
  final Color? tintColor;
  final VoidCallback? onTap;
  final bool animated;
  final bool useBlur;

  const LiquidGlassPill({
    super.key,
    required this.child,
    this.mode = GlassQualityMode.full,
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
    this.tintColor,
    this.onTap,
    this.animated = false,
    this.useBlur = false,
  });

  @override
  Widget build(BuildContext context) {
    final pill = LiquidGlassContainer(
      mode: mode,
      borderRadius: 999,
      padding: padding,
      tintColor: tintColor,
      blurSigma: 12,
      animated: animated,
      useBlur: useBlur,
      child: child,
    );

    if (onTap == null) return pill;
    return TvFocusableGlass(
      borderRadius: 999,
      focusScale: 1.04,
      onTap: onTap,
      child: pill,
    );
  }
}

class LiquidGlassIconButton extends StatefulWidget {
  final IconData icon;
  final VoidCallback? onPressed;
  final GlassQualityMode mode;
  final double size;
  final double iconSize;
  final Color? iconColor;
  final Color? tintColor;
  final String? tooltip;
  final bool animated;
  final bool useBlur;

  const LiquidGlassIconButton({
    super.key,
    required this.icon,
    this.onPressed,
    this.mode = GlassQualityMode.full,
    this.size = 44,
    this.iconSize = 22,
    this.iconColor,
    this.tintColor,
    this.tooltip,
    this.animated = false,
    this.useBlur = false,
  });

  @override
  State<LiquidGlassIconButton> createState() => _LiquidGlassIconButtonState();
}

class _LiquidGlassIconButtonState extends State<LiquidGlassIconButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    Widget btn = GestureDetector(
      onTapDown: (_) => setState(() => _pressed = true),
      onTapUp: (_) => setState(() => _pressed = false),
      onTapCancel: () => setState(() => _pressed = false),
      onTap: widget.onPressed,
      child: AnimatedScale(
        scale: _pressed ? 0.90 : 1.0,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOutCubic,
        child: SizedBox(
          width: widget.size,
          height: widget.size,
          child: LiquidGlassContainer(
            mode: widget.mode,
            borderRadius: widget.size / 2,
            tintColor: widget.tintColor,
            blurSigma: 12,
            animated: widget.animated,
            useBlur: widget.useBlur,
            child: Center(
              child: Icon(
                widget.icon,
                size: widget.iconSize,
                color: widget.iconColor ?? GlassColors.textPrimary,
              ),
            ),
          ),
        ),
      ),
    );

    if (widget.tooltip != null) {
      btn = Tooltip(message: widget.tooltip!, child: btn);
    }
    return btn;
  }
}

class AmbientGlassBackground extends StatefulWidget {
  final Widget child;
  final GlassQualityMode mode;

  const AmbientGlassBackground({
    super.key,
    required this.child,
    this.mode = GlassQualityMode.full,
  });

  @override
  State<AmbientGlassBackground> createState() => _AmbientGlassBackgroundState();
}

class _AmbientGlassBackgroundState extends State<AmbientGlassBackground>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  AnimationController? _ctrl;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _syncAnim();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_ctrl != null && !_ctrl!.isAnimating) _ctrl!.repeat();
    } else {
      _ctrl?.stop();
    }
  }

  @override
  void didUpdateWidget(covariant AmbientGlassBackground oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.mode != widget.mode) {
      _syncAnim();
    }
  }

  void _syncAnim() {
    final shouldAnim = widget.mode != GlassQualityMode.oled &&
        LiquidGlassSurfaceStyle.activeTheme == AppDesignTheme.liquidGlass;
    if (shouldAnim && _ctrl == null) {
      _ctrl = AnimationController(
        vsync: this,
        duration: const Duration(seconds: 20),
      )..repeat();
    } else if (!shouldAnim && _ctrl != null) {
      _ctrl?.dispose();
      _ctrl = null;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ctrl?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (LiquidGlassSurfaceStyle.activeTheme == AppDesignTheme.material3) {
      return Container(
        color: Theme.of(context).scaffoldBackgroundColor,
        child: widget.child,
      );
    }

    if (widget.mode == GlassQualityMode.oled || _ctrl == null) {
      return Container(
        color: GlassColors.obsidian,
        child: widget.child,
      );
    }

    return Stack(
      children: [
        Container(color: GlassColors.obsidian),
        RepaintBoundary(
          child: AnimatedBuilder(
            animation: _ctrl!,
            builder: (context, _) {
              final t = _ctrl!.value * math.pi * 2;
              final dx1 = math.sin(t) * 24;
              final dy1 = math.cos(t * 0.8) * 18;
              final dx2 = math.cos(t * 0.7) * 22;
              final dy2 = math.sin(t * 1.1) * 20;
              return Stack(
                children: [
                  Positioned(
                    top: -110 + dy1,
                    left: -70 + dx1,
                    child: _AuroraOrb(
                      size: 320,
                      color: GlassColors.cyanAccent.withValues(alpha: 0.15),
                    ),
                  ),
                  Positioned(
                    top: 180 + dy2,
                    right: -90 + dx2,
                    child: _AuroraOrb(
                      size: 300,
                      color: GlassColors.violetAccent.withValues(alpha: 0.14),
                    ),
                  ),
                  Positioned(
                    bottom: -100 - dy1,
                    left: 40 - dx2,
                    child: _AuroraOrb(
                      size: 280,
                      color: GlassColors.cobaltAccent.withValues(alpha: 0.13),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
        widget.child,
      ],
    );
  }
}

class _AuroraOrb extends StatelessWidget {
  final double size;
  final Color color;

  const _AuroraOrb({required this.size, required this.color});

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: [
              color,
              color.withValues(alpha: 0.0),
            ],
          ),
        ),
      ),
    );
  }
}

Future<T?> showLiquidGlassSheet<T>({
  required BuildContext context,
  required GlassQualityMode mode,
  required WidgetBuilder builder,
}) {
  return showModalBottomSheet<T>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (ctx) {
      return Padding(
        padding: EdgeInsets.only(
          left: 12,
          right: 12,
          bottom: MediaQuery.of(ctx).viewInsets.bottom + 14,
        ),
        child: LiquidGlassContainer(
          mode: mode,
          borderRadius: 28,
          tintColor: const Color(0x88101622),
          useBlur: true,
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 14),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.28),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              builder(ctx),
            ],
          ),
        ),
      );
    },
  );
}
