import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../main.dart' show HomeShell;

import '../models/feed_post.dart' show distanceKm;
import '../data/location_service.dart';
import '../models/stream_bounty.dart';
import '../pi/pi_service.dart' show PiPaymentPhase;
import '../state/auth_controller.dart';
import '../state/bounty_selection.dart';
import '../state/radar_providers.dart';
import 'blind_test_screen.dart';
import 'bounty_fulfillment_flow.dart';
import 'design/radar_design.dart';
import 'design/radar_glow.dart';
import 'match_analytics_screen.dart';
import 'radar_theme.dart';
import 'radar_top_bar.dart';
import 'sheet_scaffold.dart';
import '../analytics/tracking_session.dart';

/// π Bounties — the uploaded "Pi Bounty Gig Hub" design.
///
/// Scout-funded escrows are listed as operator gigs. Every card opens the
/// four-step fulfilment flow (GPS check-in → record → upload → request
/// payment); releasing the escrow itself stays on the scout side, in the
/// Review tab.
class BountyBoardScreen extends ConsumerStatefulWidget {
  const BountyBoardScreen({super.key});

  @override
  ConsumerState<BountyBoardScreen> createState() => _BountyBoardScreenState();
}

class _BountyBoardScreenState extends ConsumerState<BountyBoardScreen> {
  double? _deviceLat;
  double? _deviceLon;

  /// The bounty card that currently carries the glow, selected tag and primary
  /// CTA. Shared with the Radar Map so a tapped map pin highlights the same
  /// card here. Null until the user picks one or a map pin is tapped; the
  /// nearest open bounty is used as the starting highlight.
  void _selectBounty(String id) {
    ref.read(selectedBountyProvider.notifier).select(id);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _locate());
  }

  /// Ask for a device GPS fix so tasks sort from where the operator stands.
  /// Falls back to the profile's regional base while waiting or if denied.
  Future<void> _locate() async {
    try {
      final here = await LocationService.instance.getCurrent();
      if (!mounted) return;
      setState(() {
        _deviceLat = here.lat;
        _deviceLon = here.lon;
      });
    } catch (_) {
      // Permission denied or no fix: keep the regional base distance.
    }
  }

  Future<void> _refresh() async {
    await ref.read(streamBountiesProvider.notifier).refresh();
    if (mounted) await _locate();
  }

  ({double lat, double lon})? _origin(RadarSession? session) {
    final lat = _deviceLat ?? session?.viewerLatitude;
    final lon = _deviceLon ?? session?.viewerLongitude;
    if (lat == null || lon == null) return null;
    return (lat: lat, lon: lon);
  }

  @override
  Widget build(BuildContext context) {
    final bountiesAsync = ref.watch(streamBountiesProvider);
    final session = ref.watch(sessionProvider);
    final flow = ref.watch(paymentFlowProvider);

    final all = bountiesAsync.value ?? const <StreamBounty>[];
    final completed = all.where((b) => b.status == 'completed').toList();
    final earnings = completed.fold<double>(0, (sum, b) => sum + b.amountPi);

    // Unfunded posts stay off the streamer board until their escrow is paid.
    // Funded tasks are ordered closest-first from the user's position to the
    // pinned pitch; bounties without a pin fall to the bottom.
    final origin = _origin(session);
    final scored = <(StreamBounty, double?)>[
      for (final b in all.where((b) => b.isFunded))
        (
          b,
          origin == null
              ? null
              : bountyDistanceKm(
                  lat: origin.lat, lon: origin.lon, bounty: b),
        ),
    ];
    scored.sort((a, b) {
      final da = a.$2;
      final db = b.$2;
      if (da == null && db == null) return 0;
      if (da == null) return 1;
      if (db == null) return -1;
      return da.compareTo(db);
    });
    final onDeviceGps = _deviceLat != null && _deviceLon != null;
    // Highlight the closest open Most needed task (fall back to the closest
    // non-full task) so the top card carries the glowing active treatment.
    var highlightIndex = -1;
    for (var i = 0; i < scored.length; i++) {
      final b = scored[i].$1;
      if (!b.isFull && !b.isClaimed) {
        highlightIndex = i;
        break;
      }
    }
    if (highlightIndex < 0) {
      for (var i = 0; i < scored.length; i++) {
        if (!scored[i].$1.isFull) {
          highlightIndex = i;
          break;
        }
      }
    }
    final defaultSelection = highlightIndex >= 0 && scored[highlightIndex].$2 != null
        ? scored[highlightIndex].$1.id
        : null;
    final selectedBountyId = ref.watch(selectedBountyProvider);
    final hasStoredSelection = selectedBountyId != null &&
        scored.any((e) => e.$1.id == selectedBountyId && !e.$1.isFull);
    final activeId = hasStoredSelection ? selectedBountyId : defaultSelection;

    return Scaffold(
      backgroundColor: RadarTheme.ink,
      body: RadarAtmosphere(
        child: RefreshIndicator(
        color: RadarTheme.radar,
        backgroundColor: RadarTheme.panel,
        onRefresh: _refresh,
        child: Column(
          children: [
            RadarTopBar(
              onAvatarTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                    builder: (_) => const _OperatorProfileSheet()),
              ),
              onBalanceTap: () => _showWallet(context, earnings),
              trailing: IconButton(
                tooltip: 'Blind scouting test',
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                      builder: (_) => const BlindTestScreen()),
                ),
                padding: EdgeInsets.zero,
                constraints:
                    const BoxConstraints.tightFor(width: 34, height: 34),
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.visibility_off_outlined,
                    size: 18, color: RadarTheme.textDim),
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
                children: [
                  _BoardHeader(count: scored.length, onDeviceGps: onDeviceGps),
                  if (flow.phase == PiPaymentPhase.completed) ...[
                    const SizedBox(height: 10),
                    _EscrowBanner(
                      message: flow.message ?? 'Escrow secured in your wallet.',
                    ),
                  ],
                  const SizedBox(height: 12),
                  const HowToFilmPanel(),
                  const SizedBox(height: 12),
                  if (scored.isEmpty)
                    _EmptyBounties(
                      onPost: () => showPostBountySheet(context),
                    )
                  else
                    for (final entry in scored)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: _BountyTaskCard(
                          bounty: entry.$1,
                          distanceKm: entry.$2,
                          selected: entry.$1.id == activeId,
                          onSelected: () => _selectBounty(entry.$1.id),
                        ),
                      ),
                  const SizedBox(height: 4),
                  const _HowOperatorBountiesWork(),
                  const SizedBox(height: 12),
                  Center(
                    child: TextButton.icon(
                      onPressed: () => showPostBountySheet(context),
                      icon: const Icon(Icons.add_circle_outline, size: 16),
                      label: const Text('Post a new Pi bounty'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }

  static void _showWallet(BuildContext context, double earnings) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: RadarTheme.panel,
      shape: const RoundedRectangleBorder(borderRadius: RadarRadius.sheetTop),
      builder: (_) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const RadarSectionTitle(title: 'Escrow wallet'),
            const SizedBox(height: 12),
            Text(
              '${fmtPi(earnings)} π',
              style: RadarType.metricLg.copyWith(color: RadarTheme.goldText),
            ),
            const SizedBox(height: 4),
            Text(
              'Released operator earnings. Escrow held for open gigs is '
              'released by the scout from the Review tab.',
              style: RadarType.bodySm.copyWith(color: RadarTheme.textDim),
            ),
          ],
        ),
      ),
    );
  }
}

class _OperatorProfileSheet extends StatelessWidget {
  const _OperatorProfileSheet();

  @override
  Widget build(BuildContext context) {
    return const _SimpleSheet(
      title: 'Operator profile',
      body:
          'Camera pioneers complete the four-step fulfilment flow for every '
          'claimed gig. Reputation is earned from scout-approved deliveries.',
    );
  }
}

class _SimpleSheet extends StatelessWidget {
  const _SimpleSheet({required this.title, required this.body});

  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: RadarTheme.panel,
        borderRadius: RadarRadius.sheetTop,
      ),
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          RadarSectionTitle(title: title),
          const SizedBox(height: 10),
          Text(body,
              style: RadarType.bodySm.copyWith(
                  color: RadarTheme.textDim, height: 1.5)),
        ],
      ),
    );
  }
}

class _BoardHeader extends StatelessWidget {
  const _BoardHeader({required this.count, required this.onDeviceGps});

  final int count;
  final bool onDeviceGps;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'OPEN BOUNTIES',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: RadarType.heading(
                  21,
                  weight: FontWeight.w700,
                  color: RadarTheme.textPrimary,
                  tracking: 0.6,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '$count open ${count == 1 ? 'task' : 'tasks'} · nearest first'
                '${onDeviceGps ? ' · GPS' : ''}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: RadarType.bodySm.copyWith(
                  fontSize: 10.5,
                  color: RadarTheme.textDim,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: RadarTheme.radar.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: RadarTheme.radar.withValues(alpha: 0.35)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.near_me_outlined, size: 12, color: RadarTheme.radar),
              const SizedBox(width: 4),
              RadarCaps(
                'CLOSEST FIRST',
                size: 7.5,
                color: RadarTheme.radar,
                tracking: 0.6,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _EscrowBadge extends StatelessWidget {
  const _EscrowBadge({required this.amount});

  final double amount;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: RadarTheme.current.isDark
            ? RadarTheme.panelHigh
            : const Color(0xFFFFF8E6),
        borderRadius: BorderRadius.circular(RadarRadius.card),
        border: Border.all(
          color: RadarTheme.gold.withValues(alpha: 0.45),
        ),
        boxShadow: [
          BoxShadow(
            color: RadarTheme.gold.withValues(alpha: 0.22),
            blurRadius: 14,
            spreadRadius: -3,
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        mainAxisSize: MainAxisSize.min,
        children: [
          RadarCaps('Reward', size: 8, tracking: 0.5),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                fmtPi(amount),
                style: RadarType.metricLg.copyWith(
                  fontSize: 20,
                  color: RadarTheme.goldText,
                ),
              ),
              const SizedBox(width: 2),
              Text('π',
                  style: RadarType.heading(15,
                      weight: FontWeight.w600,
                      color: RadarTheme.goldText)),
            ],
          ),
        ],
      ),
    );
  }
}

class _BountyStatusPill extends StatelessWidget {
  const _BountyStatusPill({required this.bounty});

  final StreamBounty bounty;

  @override
  Widget build(BuildContext context) {
    final (label, color, icon, fill) = bounty.isFull
        ? (
            'Full for now',
            RadarTheme.textDim,
            Icons.block,
            RadarTheme.panelHigh,
          )
        : bounty.isClaimed
            ? (
                'Claimed',
                RadarTheme.cyanDeep,
                Icons.person_pin_circle_outlined,
                RadarTheme.info.withValues(alpha: 0.22),
              )
            : (
                'Most needed',
                RadarTheme.goldText,
                Icons.local_fire_department_outlined,
                RadarTheme.gold.withValues(alpha: 0.22),
              );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.62), width: 1.1),
        boxShadow: [
          BoxShadow(
            color: color.withValues(alpha: 0.20),
            blurRadius: 10,
            spreadRadius: -3,
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 4),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: RadarType.capsTight.copyWith(
              fontSize: 9.5,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

class _CardMeta extends StatelessWidget {
  const _CardMeta({required this.icon, required this.label, required this.color});

  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 12, color: color),
        const SizedBox(width: 3),
        Text(
          label,
          maxLines: 1,
          style: RadarType.capsTight.copyWith(
            fontSize: 9,
            color: RadarTheme.textPrimary,
          ),
        ),
      ],
    );
  }
}

class _BountyTaskCard extends ConsumerStatefulWidget {
  const _BountyTaskCard({
    required this.bounty,
    required this.distanceKm,
    required this.selected,
    required this.onSelected,
  });

  final StreamBounty bounty;
  final double? distanceKm;
  final bool selected;
  final VoidCallback onSelected;

  @override
  ConsumerState<_BountyTaskCard> createState() => _BountyTaskCardState();
}

class _BountyTaskCardState extends ConsumerState<_BountyTaskCard> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final b = widget.bounty;
    final full = b.isFull;
    final remaining = b.kickoffAt?.difference(DateTime.now());
    final kickoff = remaining == null
        ? null
        : (remaining.isNegative
            ? 'LIVE NOW'
            : 'KICKOFF IN ${_short(remaining).toUpperCase()}');
    final km = widget.distanceKm;
    final distanceLabel =
        km == null ? null : '${km.toStringAsFixed(1)} km away';
    final active = widget.selected && !full;
    final dark = RadarTheme.current.isDark;
    final activeFg = dark ? const Color(0xFF002B33) : Colors.white;
    final action = full
        ? 'Full for now'
        : active
            ? (b.isClaimed ? 'Open active task' : 'Record & Earn')
            : 'View task';

    return Opacity(
      opacity: full ? 0.68 : 1,
      child: RadarGlowCard(
        onTap: _busy ? null : _handleTap,
        radius: RadarRadius.sheet,
        highlighted: active,
        glowColor: RadarTheme.info,
        glowStrength: active ? 0.22 : 0.0,
        padding: const EdgeInsets.all(14),
        child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AnimatedSize(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  child: active
                      ? Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: RadarCaps(
                            'SELECTED TASK • ACTIVE',
                            size: 8,
                            color: RadarTheme.info,
                            tracking: 0.8,
                          ),
                        )
                      : const SizedBox(width: double.infinity),
                ),
                Row(
                  children: [
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: _BountyStatusPill(bounty: b),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _EscrowBadge(amount: b.amountPi),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  b.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: RadarType.heading(
                    18,
                    weight: FontWeight.w600,
                    color: RadarTheme.textPrimary,
                    height: 1.15,
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Icon(Icons.person_outline,
                        size: 13, color: RadarTheme.textDim),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        '${b.posterName} • ${b.areaName}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: RadarType.bodySm.copyWith(
                          fontSize: 10.5,
                          color: RadarTheme.textDim,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 12,
                  runSpacing: 5,
                  children: [
                    if (distanceLabel != null)
                      _CardMeta(
                        icon: Icons.navigation_outlined,
                        label: distanceLabel,
                        color: RadarTheme.cyanDeep,
                      ),
                    if (kickoff != null)
                      _CardMeta(
                        icon: Icons.schedule,
                        label: kickoff,
                        color: RadarTheme.textDim,
                      ),
                    _CardMeta(
                      icon: Icons.timer_outlined,
                      label: '${b.durationMinutes} min tape',
                      color: RadarTheme.textDim,
                    ),
                  ],
                ),
                const SizedBox(height: 11),
                AnimatedContainer(
                  duration: const Duration(milliseconds: 240),
                  curve: Curves.easeOutCubic,
                  width: double.infinity,
                  padding: EdgeInsets.symmetric(
                      horizontal: 12, vertical: active ? 11 : 9),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: active
                          ? [RadarTheme.info, RadarTheme.cyanDeep]
                          : [RadarTheme.panelHigh, RadarTheme.panelHigh],
                    ),
                    borderRadius: BorderRadius.circular(RadarRadius.card),
                    border: Border.all(
                      color: active
                          ? RadarTheme.info.withValues(alpha: 0.8)
                          : RadarTheme.stroke,
                    ),
                    boxShadow: active
                        ? [
                            BoxShadow(
                              color: RadarTheme.info.withValues(
                                  alpha: dark ? 0.40 : 0.24),
                              blurRadius: 18,
                              spreadRadius: -2,
                            ),
                          ]
                        : null,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        full
                            ? Icons.block
                            : active
                                ? (b.isClaimed
                                    ? Icons.outbox_outlined
                                    : Icons.videocam_rounded)
                                : Icons.play_circle_outline,
                        size: 16,
                        color: full
                            ? RadarTheme.textFaint
                            : active
                                ? activeFg
                                : RadarTheme.textDim,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          action,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: RadarType.capsTight.copyWith(
                            fontSize: active ? 10.5 : 9.5,
                            fontWeight:
                                active ? FontWeight.w800 : FontWeight.w600,
                            color: full
                                ? RadarTheme.textFaint
                                : active
                                    ? activeFg
                                    : RadarTheme.textDim,
                          ),
                        ),
                      ),
                      if (!active && !full)
                        Icon(
                          Icons.chevron_right,
                          size: 18,
                          color: RadarTheme.textFaint,
                        ),
                      if (active)
                        Icon(
                          b.isClaimed
                              ? Icons.chevron_right
                              : Icons.play_arrow_rounded,
                          size: 18,
                          color: activeFg,
                        ),
                    ],
                  ),
                ),
              ],
            ),
      ),
    );
  }

  void _handleTap() {
    if (_busy) return;
    final b = widget.bounty;
    if (b.isFull || widget.selected) {
      _open(b);
      return;
    }
    widget.onSelected();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Scrollable.ensureVisible(
        context,
        alignment: 0.12,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      );
    });
  }

  Future<void> _open(StreamBounty b) async {
    if (_busy) return;
    setState(() => _busy = true);
    if (!b.isFull && b.status == 'funded') {
      await ref.read(streamBountiesProvider.notifier).acceptBounty(b.id);
    }
    if (!mounted) return;
    setState(() => _busy = false);
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => BountyFulfillmentFlow(
        bounty: b,
        onOpenReview: () {
          Navigator.of(context).pop();
          HomeShell.goTo(context, 4);
        },
      ),
    ));
  }
}

class _HowOperatorBountiesWork extends StatelessWidget {
  const _HowOperatorBountiesWork();

  @override
  Widget build(BuildContext context) {
    final steps = <(String, String, String, Color)>[
      ('1', 'GPS Check-In', 'Geofenced pitch lock', RadarTheme.radar),
      ('2', 'Record', 'Uncut high-FPS tape', RadarTheme.cyanDeep),
      ('3', 'Upload', 'Direct Pi sync', RadarTheme.info),
      ('4', 'Claim Bounty', 'Escrow payout in Pi', RadarTheme.goldText),
    ];
    return RadarPanel(
      padding: const EdgeInsets.all(14),
      child: Column(
        children: [
          Row(
            children: [
              Icon(Icons.lightbulb_outline, size: 19, color: RadarTheme.goldText),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'HOW OPERATOR BOUNTIES WORK',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: RadarType.heading(
                    15.5,
                    weight: FontWeight.w600,
                    color: RadarTheme.textPrimary,
                    tracking: 0.6,
                  ),
                ),
              ),
              RadarCaps('ZERO FRICTION',
                  size: 8, color: RadarTheme.radar),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (n, title, sub, color) in steps)
                Expanded(
                  child: Column(
                    children: [
                      Container(
                        width: 30,
                        height: 30,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: RadarTheme.panelHighest,
                          shape: BoxShape.circle,
                        ),
                        child: Text(n,
                            style: RadarType.caps.copyWith(
                                fontSize: 10, color: color)),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        title,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: RadarType.capsTight.copyWith(
                          fontSize: 8.5,
                          color: n == '4'
                              ? RadarTheme.goldText
                              : RadarTheme.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        sub,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: RadarType.bodySm.copyWith(
                          fontSize: 9,
                          height: 1.25,
                          color: RadarTheme.textDim,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _EscrowBanner extends StatelessWidget {
  const _EscrowBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: RadarTheme.gold.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(RadarRadius.card),
        border: Border.all(color: RadarTheme.gold.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          Icon(Icons.lock, size: 15, color: RadarTheme.goldText),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              message,
              style: RadarType.bodySm.copyWith(
                fontSize: 11,
                color: RadarTheme.goldText,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyBounties extends StatelessWidget {
  const _EmptyBounties({required this.onPost});

  final VoidCallback onPost;

  @override
  Widget build(BuildContext context) {
    return RadarPanel(
      padding: const EdgeInsets.all(20),
      child: Column(
        children: [
          Icon(Icons.videocam_off_outlined, size: 34, color: RadarTheme.textFaint),
          const SizedBox(height: 8),
          Text('No open escrows right now',
              style: RadarType.bodyMd.copyWith(color: RadarTheme.textDim)),
          const SizedBox(height: 8),
          TextButton(onPressed: onPost, child: const Text('Post a Pi bounty')),
        ],
      ),
    );
  }
}

String _short(Duration d) {
  if (d.inDays > 0) return '${d.inDays}D ${d.inHours.remainder(24)}H';
  if (d.inHours > 0) return '${d.inHours}H ${d.inMinutes.remainder(60)}M';
  return '${d.inMinutes} MINS';
}

// ---------------------------------------------------------------------------
// Post bounty sheet (exported for the Discover / Map CTAs)
// ---------------------------------------------------------------------------

/// Opens the Pi escrow composer, optionally pre-filled from a reel or a pitch.
Future<void> showPostBountySheet(
  BuildContext context, {
  String? title,
  double? amountPi,
  String? areaName,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _PostBountySheet(
      initialTitle: title,
      initialAmount: amountPi,
      initialArea: areaName,
    ),
  );
}

class _PostBountySheet extends ConsumerStatefulWidget {
  const _PostBountySheet({
    this.initialTitle,
    this.initialAmount,
    this.initialArea,
  });

  final String? initialTitle;
  final double? initialAmount;
  final String? initialArea;

  @override
  ConsumerState<_PostBountySheet> createState() => _PostBountySheetState();
}

class _PostBountySheetState extends ConsumerState<_PostBountySheet> {
  late final TextEditingController _titleCtrl =
      TextEditingController(text: widget.initialTitle ?? '');
  final _briefCtrl = TextEditingController();
  late final TextEditingController _areaCtrl =
      TextEditingController(text: widget.initialArea ?? '');
  final _venueCtrl = TextEditingController();
  ({double lat, double lon})? _venuePin;
  String? _pinError;
  late double _amount = (widget.initialAmount ?? 50).clamp(5, 500).toDouble();
  int _duration = 90;
  DateTime _kickoff = DateTime.now().add(const Duration(days: 1));
  bool _busy = false;

  @override
  void dispose() {
    _titleCtrl.dispose();
    _briefCtrl.dispose();
    _areaCtrl.dispose();
    _venueCtrl.dispose();
    super.dispose();
  }

  Future<void> _pinVenue() async {
    try {
      final here = await LocationService.instance.getCurrent();
      if (!mounted) return;
      setState(() {
        _venuePin = here;
        _pinError = null;
      });
    } on LocationException catch (e) {
      if (!mounted) return;
      setState(() => _pinError = e.reason);
    }
  }

  Future<void> _submit() async {
    if (_titleCtrl.text.trim().isEmpty ||
        _briefCtrl.text.trim().isEmpty ||
        _areaCtrl.text.trim().isEmpty ||
        _busy) {
      return;
    }
    setState(() => _busy = true);
    final bountyId = await ref.read(streamBountiesProvider.notifier).postBounty(
          title: _titleCtrl.text,
          brief: _briefCtrl.text,
          areaName: _areaCtrl.text,
          venueName: _venueCtrl.text,
          venueLatitude: _venuePin?.lat,
          venueLongitude: _venuePin?.lon,
          amountPi: _amount,
          durationMinutes: _duration,
          kickoffAt: _kickoff,
        );
    if (!mounted) return;
    setState(() => _busy = false);
    Navigator.pop(context);
    if (bountyId != null) {
      ref
          .read(streamBountiesProvider.notifier)
          .fundBounty(bountyId, _amount, _titleCtrl.text.trim());
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        behavior: SnackBarBehavior.floating,
        backgroundColor: RadarTheme.panelHighest,
        content: Text(
          'Bounty posted — confirm the ${_amount.toStringAsFixed(0)} π escrow in your Pi wallet',
          style: RadarType.bodySm.copyWith(color: RadarTheme.textPrimary),
        ),
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    return SheetScaffold(
      title: 'Post a stream bounty',
      icon: Icons.workspace_premium,
      iconColor: RadarTheme.goldText,
      showClose: false,
      subtitle: 'Pi is escrowed from your wallet now and released to the '
          'streamer when you confirm the broadcast.',
      footer: FilledButton.icon(
        style: FilledButton.styleFrom(
          backgroundColor: RadarTheme.gold,
          foregroundColor: RadarTheme.onGold,
        ),
        onPressed: _busy ? null : _submit,
        icon: _busy
            ? const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2))
            : const Icon(Icons.workspace_premium, size: 18),
        label: const Text('Post & escrow Pi'),
      ),
      children: [
        TextField(
          controller: _titleCtrl,
          style: TextStyle(color: RadarTheme.textPrimary),
          decoration: const InputDecoration(
            hintText:
                'e.g. “90-min tactical stream of Player #7 — Thursday match”',
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _briefCtrl,
          maxLines: 3,
          minLines: 2,
          style: TextStyle(color: RadarTheme.textPrimary),
          decoration: const InputDecoration(
            hintText:
                'Camera angle, player to track, upload stability, kickoff time…',
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _areaCtrl,
          style: TextStyle(color: RadarTheme.textPrimary),
          decoration: const InputDecoration(
            hintText: 'Area, e.g. “Limbe — Omnisport Annex”',
            prefixIcon: Icon(Icons.place_outlined, size: 20),
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _venueCtrl,
          style: TextStyle(color: RadarTheme.textPrimary),
          decoration: const InputDecoration(
            hintText: 'Venue (optional)',
            prefixIcon: Icon(Icons.stadium_outlined, size: 20),
          ),
        ),
        const SizedBox(height: 6),
        Row(children: [
          Expanded(
            child: Text(
              _pinError ??
                  (_venuePin == null
                      ? 'Pin the pitch: stand on it and tap Use my location.'
                      : 'Pitch pinned — ${_venuePin!.lat.toStringAsFixed(4)}, ${_venuePin!.lon.toStringAsFixed(4)}'),
              style: TextStyle(color: RadarTheme.textDim, fontSize: 12),
            ),
          ),
          TextButton.icon(
            onPressed: _pinVenue,
            icon: const Icon(Icons.my_location, size: 16),
            label: const Text('Use my location'),
          ),
        ]),
        const SizedBox(height: 14),
        Row(children: [
          Text('Escrow',
              style: TextStyle(color: RadarTheme.textDim, fontSize: 12)),
          const Spacer(),
          Text('${_amount.toStringAsFixed(0)} π',
              style: TextStyle(
                  color: RadarTheme.goldText,
                  fontWeight: FontWeight.w800,
                  fontSize: 15)),
        ]),
        Slider(
          value: _amount,
          min: 5,
          max: 500,
          divisions: 99,
          label: '${_amount.toStringAsFixed(0)} π',
          activeColor: RadarTheme.gold,
          onChanged: (v) => setState(() => _amount = v),
        ),
        const SizedBox(height: 6),
        Text('Stream length (minutes)',
            style: TextStyle(color: RadarTheme.textDim, fontSize: 12)),
        Slider(
          value: _duration.toDouble(),
          min: 15,
          max: 180,
          divisions: 11,
          label: '$_duration min',
          activeColor: RadarTheme.radar,
          onChanged: (v) => setState(() => _duration = v.round()),
        ),
        const SizedBox(height: 6),
        OutlinedButton.icon(
          onPressed: () async {
            final date = await showDatePicker(
              context: context,
              initialDate: _kickoff,
              firstDate: DateTime.now(),
              lastDate: DateTime.now().add(const Duration(days: 60)),
            );
            if (date == null || !context.mounted) return;
            final time = await showTimePicker(
              context: context,
              initialTime: TimeOfDay.fromDateTime(_kickoff),
            );
            if (time != null) {
              setState(() => _kickoff = DateTime(
                  date.year, date.month, date.day, time.hour, time.minute));
            }
          },
          icon: const Icon(Icons.event, size: 18),
          label: Text(DateFormat('EEE d MMM · HH:mm').format(_kickoff)),
        ),
      ],
    );
  }
}

/// Analytics entry point kept for the completed-gig receipt.
void openBountyAnalytics(BuildContext context, StreamBounty b) {
  final session = TrackingSession.synthetic(
    id: 'track-${b.id}',
    bountyId: b.id,
    playerLabel: 'Target player — CV jersey lock',
    durationMin: b.durationMinutes.clamp(15, 90),
    seed: b.id.hashCode & 0x7fffffff,
  );
  Navigator.of(context).push(MaterialPageRoute(
    builder: (_) => MatchAnalyticsScreen(bounty: b, session: session),
  ));
}

// Keeps `distanceKm` part of the public surface of this screen for callers
// that compute proximity from a post (unused internally, exported for tests).
double? bountyDistanceKm({
  required double lat,
  required double lon,
  required StreamBounty bounty,
}) {
  final lat2 = bounty.venueLatitude ?? bounty.latitude;
  final lon2 = bounty.venueLongitude ?? bounty.longitude;
  if (lat2 == null || lon2 == null) return null;
  return distanceKm(
    lat1: lat,
    lon1: lon,
    lat2: lat2,
    lon2: lon2,
  );
}
