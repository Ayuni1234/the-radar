import 'package:flutter/material.dart';

import '../radar_theme.dart';

/// Atmospheric backdrop used behind every primary screen.
///
/// Dark mode: deep obsidian/navy top chrome that fades into a luminous
/// slate-teal and indigo horizon glow toward the lower viewport, with a
/// low-opacity dot grid for depth. Light mode: crisp off-white/cool-slate
/// surfaces with a subtle top tint and a faint cool horizon.
class RadarAtmosphere extends StatelessWidget {
  const RadarAtmosphere({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final dark = RadarTheme.current.isDark;
    final top = dark ? const Color(0xFF070B16) : const Color(0xFFF5F7F2);
    final mid = dark ? const Color(0xFF0B1424) : const Color(0xFFEEF3F5);
    final low = dark ? const Color(0xFF0E2A33) : const Color(0xFFE3EDF0);
    final teal = dark ? const Color(0xFF1FD6C4) : const Color(0xFF00A8A0);
    final indigo = dark ? const Color(0xFF4A5BFF) : const Color(0xFF5B6CFF);

    return Stack(
      fit: StackFit.expand,
      children: [
        IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: const [0.0, 0.55, 1.0],
                colors: [top, mid, low],
              ),
            ),
          ),
        ),
        IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(-0.75, 0.95),
                radius: 1.15,
                colors: [
                  teal.withValues(alpha: dark ? 0.24 : 0.10),
                  teal.withValues(alpha: 0.0),
                ],
              ),
            ),
          ),
        ),
        IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(0.95, 0.82),
                radius: 1.05,
                colors: [
                  indigo.withValues(alpha: dark ? 0.22 : 0.07),
                  indigo.withValues(alpha: 0.0),
                ],
              ),
            ),
          ),
        ),
        IgnorePointer(
          child: CustomPaint(painter: _AtmosphereGridPainter(dark: dark)),
        ),
        child,
      ],
    );
  }
}

class _AtmosphereGridPainter extends CustomPainter {
  const _AtmosphereGridPainter({required this.dark});

  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    const spacing = 26.0;
    final dotPaint = Paint()
      ..color = (dark ? Colors.white : const Color(0xFF0C1710))
          .withValues(alpha: dark ? 0.055 : 0.035);
    for (double x = spacing / 2; x < size.width; x += spacing) {
      for (double y = spacing / 2; y < size.height; y += spacing) {
        canvas.drawCircle(Offset(x, y), 0.9, dotPaint);
      }
    }
    final linePaint = Paint()
      ..color = (dark ? Colors.white : const Color(0xFF0C1710))
          .withValues(alpha: dark ? 0.022 : 0.018)
      ..strokeWidth = 1;
    for (double x = 0; x < size.width; x += spacing * 4) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), linePaint);
    }
    for (double y = 0; y < size.height; y += spacing * 4) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), linePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _AtmosphereGridPainter oldDelegate) =>
      oldDelegate.dark != dark;
}

/// Reusable glowing card wrapper with a soft edge bloom, optional highlighted
/// inner light, and a tactile press scale plus Material ripple.
class RadarGlowCard extends StatefulWidget {
  const RadarGlowCard({
    super.key,
    required this.child,
    this.onTap,
    this.padding = EdgeInsets.zero,
    this.radius = 12,
    this.color,
    this.gradient,
    this.borderColor,
    this.glowColor,
    this.highlighted = false,
    this.glowStrength = 0.22,
  });

  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;
  final double radius;
  final Color? color;
  final Gradient? gradient;
  final Color? borderColor;
  final Color? glowColor;
  final bool highlighted;
  final double glowStrength;

  @override
  State<RadarGlowCard> createState() => _RadarGlowCardState();
}

class _RadarGlowCardState extends State<RadarGlowCard> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final dark = RadarTheme.current.isDark;
    final base = widget.color ?? RadarTheme.panel;
    final glow = widget.glowColor ?? RadarTheme.info;
    final border = widget.borderColor ??
        (widget.highlighted
            ? glow.withValues(alpha: dark ? 0.78 : 0.58)
            : RadarTheme.stroke);
    final gradient = widget.gradient ??
        (widget.highlighted
            ? LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color.lerp(base, glow, dark ? 0.20 : 0.09)!,
                  base,
                ],
              )
            : null);
    final shadows = <BoxShadow>[
      if (widget.highlighted)
        BoxShadow(
          color: glow.withValues(alpha: dark ? 0.34 : 0.20),
          blurRadius: 26,
          spreadRadius: -2,
        ),
      if (widget.highlighted || widget.glowStrength > 0)
        BoxShadow(
          color: glow.withValues(
            alpha: dark
                ? (widget.highlighted ? 0.16 : widget.glowStrength * 0.35)
                : (widget.highlighted ? 0.10 : widget.glowStrength * 0.18),
          ),
          blurRadius: widget.highlighted ? 18 : 12,
          spreadRadius: -4,
        ),
    ];

    return Semantics(
      button: widget.onTap != null,
      child: AnimatedScale(
        scale: _pressed ? 0.985 : 1.0,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
          decoration: BoxDecoration(
            color: gradient == null ? base : null,
            gradient: gradient,
            borderRadius: BorderRadius.circular(widget.radius),
            border: Border.all(color: border, width: widget.highlighted ? 1.3 : 1),
            boxShadow: shadows,
          ),
          child: Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(widget.radius),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: widget.onTap,
              onHighlightChanged: (v) {
                if (widget.onTap != null && _pressed != v) {
                  setState(() => _pressed = v);
                }
              },
              splashColor: glow.withValues(alpha: dark ? 0.18 : 0.12),
              highlightColor: glow.withValues(alpha: dark ? 0.07 : 0.05),
              child: Padding(padding: widget.padding, child: widget.child),
            ),
          ),
        ),
      ),
    );
  }
}

/// Lightweight press-scale feedback for pills, nav items and chips.
class RadarPressScale extends StatefulWidget {
  const RadarPressScale({
    super.key,
    required this.child,
    this.onTap,
    this.scale = 0.96,
    this.enabled = true,
  });

  final Widget child;
  final VoidCallback? onTap;
  final double scale;
  final bool enabled;

  @override
  State<RadarPressScale> createState() => _RadarPressScaleState();
}

class _RadarPressScaleState extends State<RadarPressScale> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (widget.onTap == null || !widget.enabled) return;
    if (_pressed != value) setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.enabled ? widget.onTap : null,
      onTapDown: (_) => _setPressed(true),
      onTapUp: (_) => _setPressed(false),
      onTapCancel: () => _setPressed(false),
      child: AnimatedScale(
        scale: _pressed ? widget.scale : 1.0,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOut,
        child: widget.child,
      ),
    );
  }
}
