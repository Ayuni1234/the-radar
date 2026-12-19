import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app_brand.dart';
import '../models/user_profile.dart';
import '../state/auth_controller.dart';
import '../state/radar_providers.dart';
import '../state/theme_controller.dart';
import 'design/radar_design.dart';
import 'design/radar_glow.dart';
import 'radar_theme.dart';
import 'shell.dart' show RadarMark;

/// Height of the shipped top bar (the spec's `h-20`), excluding the status
/// bar inset that [SafeArea] adds above it.
const double kRadarTopBarHeight = 80;

/// The single top bar from the uploaded design: radar mark, `RADAR` wordmark
/// with the PRO pill, the live region line, the Pi balance and the avatar.
///
/// It is built once per screen and pinned above the content — never repeated
/// inside a pager or a list.
class RadarTopBar extends ConsumerWidget {
  const RadarTopBar({
    super.key,
    this.onBack,
    this.onAvatarTap,
    this.onBalanceTap,
    this.showPro = true,
    this.locationOverride,
    this.trailing,
  });

  /// Shows a back chevron ahead of the mark on pushed routes.
  final VoidCallback? onBack;
  final VoidCallback? onAvatarTap;
  final VoidCallback? onBalanceTap;
  final bool showPro;
  final String? locationOverride;

  /// Extra control rendered before the balance chip (wide layouts).
  final Widget? trailing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider);
    final live = ref.watch(filteredEventsProvider).where((e) => e.isLive).length;
    final region = (session?.regionLabel ?? '').trim();
    final place = locationOverride ??
        (region.isEmpty ? (session?.displayName ?? 'Global radar') : region);
    final profiles = ref.watch(profilesProvider).value ?? const [];
    final myId = session?.profileId;
    UserProfile? profile;
    if (myId != null) {
      for (final p in profiles) {
        if (p.id == myId) {
          profile = p;
          break;
        }
      }
    }
    final name = profile?.bestName ?? session?.username ?? '';

    final dark = RadarTheme.current.isDark;
    return Container(
      key: const ValueKey('radar-top-bar'),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: dark
              ? [
                  const Color(0xFF070B16).withValues(alpha: 0.98),
                  const Color(0xFF0B1424).withValues(alpha: 0.88),
                ]
              : [
                  const Color(0xFFF5F7F2).withValues(alpha: 0.98),
                  const Color(0xFFEEF3F5).withValues(alpha: 0.90),
                ],
        ),
        border: Border(
          bottom: BorderSide(
            color: dark
                ? RadarTheme.info.withValues(alpha: 0.14)
                : RadarTheme.stroke,
          ),
        ),
        boxShadow: [
          BoxShadow(
            color: (dark ? RadarTheme.info : const Color(0xFF5B6CFF))
                .withValues(alpha: dark ? 0.10 : 0.05),
            blurRadius: 18,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: SafeArea(
        bottom: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxWidth < 400;
            final proVisible =
                showPro && MediaQuery.sizeOf(context).width >= 360;
            return SizedBox(
              height: kRadarTopBarHeight,
              child: Padding(
                padding: EdgeInsets.symmetric(
                    horizontal: compact ? 12 : RadarSpace.md),
                child: Row(
                  children: [
                    if (onBack != null)
                      Padding(
                        padding: const EdgeInsets.only(right: 2),
                        child: _BarIcon(
                          icon: Icons.arrow_back,
                          tooltip: 'Back',
                          onTap: onBack!,
                        ),
                      ),
                    RadarMark(size: compact ? 28 : (onBack == null ? 34 : 28)),
                    SizedBox(width: compact ? 6 : 8),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    AppBrand.name,
                                    maxLines: 1,
                                    softWrap: false,
                                    style: RadarType.heading(
                                      22,
                                      weight: FontWeight.w700,
                                      color: RadarTheme.textPrimary,
                                      tracking: 1.3,
                                      height: 1.0,
                                    ),
                                  ),
                                ),
                              ),
                              if (proVisible) ...[
                                const SizedBox(width: 5),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: RadarTheme.panelHighest,
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Text(
                                    'PRO',
                                    style: RadarType.caps.copyWith(
                                      fontSize: 8.5,
                                      color: RadarTheme.radar,
                                      height: 1.1,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 3),
                          Row(
                            children: [
                              const LiveDot(size: 6, animate: false),
                              const SizedBox(width: 5),
                              Flexible(
                                child: Text(
                                  '$place • $live live ${live == 1 ? 'pitch' : 'pitches'}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: RadarType.caps.copyWith(
                                    fontSize: 9.5,
                                    letterSpacing: 0.5,
                                    color: RadarTheme.textDim,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    ?trailing,
                    _HeaderThemeToggle(compact: compact),
                    SizedBox(width: compact ? 2 : 4),
                    _PiBalanceChip(compact: compact, onTap: onBalanceTap),
                    SizedBox(width: compact ? 5 : 8),
                    _AvatarButton(
                      name: name,
                      url: profile?.avatarUrl,
                      onTap: onAvatarTap,
                      size: compact ? 28 : 32,
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _BarIcon extends StatelessWidget {
  const _BarIcon({required this.icon, required this.tooltip, required this.onTap});

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkResponse(
        onTap: onTap,
        radius: 22,
        child: SizedBox(
          width: 34,
          height: 34,
          child: Icon(icon, size: 21, color: RadarTheme.textDim),
        ),
      ),
    );
  }
}

/// Compact dark/light switch in the top chrome. Dark is the default.
class _HeaderThemeToggle extends ConsumerWidget {
  const _HeaderThemeToggle({this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(themeModeProvider);
    final isDark = mode == RadarBrightness.dark;
    final size = compact ? 28.0 : 32.0;
    return Tooltip(
      message: isDark ? 'Switch to light theme' : 'Switch to dark theme',
      child: RadarPressScale(
        onTap: () async {
          final next = ref.read(themeModeProvider.notifier).toggle();
          RadarTheme.current = next == RadarBrightness.dark
              ? RadarPalette.dark
              : RadarPalette.light;
          await persistThemePreference(next);
        },
        child: Container(
          width: size,
          height: size,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: RadarTheme.panelHighest.withValues(alpha: 0.72),
            shape: BoxShape.circle,
            border: Border.all(color: RadarTheme.stroke),
            boxShadow: [
              BoxShadow(
                color: RadarTheme.info.withValues(alpha: 0.12),
                blurRadius: 10,
                spreadRadius: -2,
              ),
            ],
          ),
          child: Icon(
            isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
            size: compact ? 15 : 17,
            color: RadarTheme.textDim,
          ),
        ),
      ),
    );
  }
}

class _PiBalanceChip extends StatelessWidget {
  const _PiBalanceChip({this.onTap, this.compact = false});

  final VoidCallback? onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final circle = compact ? 14.0 : 16.0;
    final dark = RadarTheme.current.isDark;
    final chip = Container(
      key: const ValueKey('pi-balance-chip'),
      padding: EdgeInsets.symmetric(
          horizontal: compact ? 6 : 8, vertical: compact ? 3 : 4),
      decoration: BoxDecoration(
        color: dark ? RadarTheme.panelHighest : const Color(0xFFFFF8E6),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: RadarTheme.gold.withValues(alpha: dark ? 0.55 : 0.65),
        ),
        boxShadow: [
          BoxShadow(
            color: RadarTheme.gold.withValues(alpha: dark ? 0.34 : 0.22),
            blurRadius: 18,
            spreadRadius: -2,
          ),
          BoxShadow(
            color: RadarTheme.goldBright.withValues(alpha: 0.14),
            blurRadius: 8,
            spreadRadius: -1,
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: circle,
            height: circle,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: RadarTheme.goldBright,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: RadarTheme.goldBright.withValues(alpha: 0.55),
                  blurRadius: 8,
                ),
              ],
            ),
            child: Text(
              'π',
              style: RadarType.caps.copyWith(
                fontSize: compact ? 9 : 10,
                color: const Color(0xFF442B00),
                height: 1.0,
              ),
            ),
          ),
          SizedBox(width: compact ? 4 : 5),
          Text(
            '142.50',
            style: RadarType.metricMd.copyWith(
              fontSize: compact ? 13 : 15,
              color: RadarTheme.goldBright,
              height: 1.0,
            ),
          ),
        ],
      ),
    );
    if (onTap == null) return chip;
    return RadarPressScale(onTap: onTap, child: chip);
  }
}

class _AvatarButton extends StatelessWidget {
  const _AvatarButton({this.name = '', this.url, this.onTap, this.size = 32});

  final String name;
  final String? url;
  final VoidCallback? onTap;
  final double size;

  @override
  Widget build(BuildContext context) {
    final avatar = RadarAvatar(
      name: name.isEmpty ? 'Radar' : name,
      url: url,
      size: size,
      ring: RadarTheme.radar.withValues(alpha: 0.30),
    );
    if (onTap == null) return avatar;
    return RadarPressScale(onTap: onTap, child: avatar);
  }
}

/// Height the fixed bar occupies in a screen's body (includes the status inset
/// when it hasn't been applied by [SafeArea] yet).
double radarTopBarExtent(BuildContext context) =>
    kRadarTopBarHeight + MediaQuery.paddingOf(context).top;
