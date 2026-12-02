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

class LiquidGlassContainer extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final radius =
        customRadius ?? BorderRadius.circular(borderRadius);

    if (LiquidGlassSurfaceStyle.activeTheme == AppDesignTheme.material3) {
      final scheme = Theme.of(context).colorScheme;
      return Material(
        color: scheme.surfaceContainerHigh,
        borderRadius: radius,
        elevation: 1,
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(
              color: scheme.outlineVariant.withValues(alpha: 0.45),
              width: 1,
            ),
          ),
          child: child,
        ),
      );
    }

    final effectiveTint = tintColor ?? const Color(0x48131A26);

    if (mode == GlassQualityMode.oled) {
      return ClipRRect(
        borderRadius: radius,
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            color: const Color(0xE00A0D13),
            borderRadius: radius,
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.14),
              width: 1,
            ),
          ),
          child: child,
        ),
      );
    }

    final surface = Container(
      padding: padding,
      decoration: BoxDecoration(
        borderRadius: radius,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: 0.14),
            effectiveTint,
            Colors.white.withValues(alpha: 0.05),
          ],
        ),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.22),
          width: 1,
        ),
      ),
      child: child,
    );

    if (!useBlur || mode != GlassQualityMode.full) {
      return ClipRRect(
        borderRadius: radius,
        child: surface,
      );
    }

    final sigma = math.min(blurSigma, 10.0);
    return ClipRRect(
      borderRadius: radius,
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
        child: surface,
      ),
    );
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
  Widget build(BuildContext context) => child;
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

class AmbientGlassBackground extends StatelessWidget {
  final Widget child;
  final GlassQualityMode mode;

  const AmbientGlassBackground({
    super.key,
    required this.child,
    this.mode = GlassQualityMode.full,
  });

  @override
  Widget build(BuildContext context) {
    if (LiquidGlassSurfaceStyle.activeTheme == AppDesignTheme.material3) {
      return Container(
        color: Theme.of(context).scaffoldBackgroundColor,
        child: child,
      );
    }

    if (mode == GlassQualityMode.oled) {
      return Container(
        color: GlassColors.obsidian,
        child: child,
      );
    }

    return Stack(
      children: [
        RepaintBoundary(
          child: Stack(
            children: [
              Container(color: GlassColors.obsidian),
              Positioned(
                top: -110,
                left: -70,
                child: _AuroraOrb(
                  size: 320,
                  color: GlassColors.cyanAccent.withValues(alpha: 0.14),
                ),
              ),
              Positioned(
                top: 180,
                right: -90,
                child: _AuroraOrb(
                  size: 300,
                  color: GlassColors.violetAccent.withValues(alpha: 0.13),
                ),
              ),
              Positioned(
                bottom: -100,
                left: 40,
                child: _AuroraOrb(
                  size: 280,
                  color: GlassColors.cobaltAccent.withValues(alpha: 0.12),
                ),
              ),
            ],
          ),
        ),
        child,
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
          tintColor: const Color(0xEC0E1420),
          useBlur: false,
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
