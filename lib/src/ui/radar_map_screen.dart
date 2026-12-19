import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../../main.dart' show HomeShell;
import '../data/location_service.dart';
import '../models/enums.dart';
import '../models/feed_post.dart' as feed_geo;
import '../models/radar_event.dart';
import '../models/stream_bounty.dart';
import '../models/user_profile.dart';
import '../state/age_verification.dart';
import '../state/auth_controller.dart';
import '../state/bounty_selection.dart';
import '../state/map_focus.dart';
import '../state/radar_providers.dart';
import 'bounty_board_screen.dart';
import 'bounty_fulfillment_flow.dart';
import 'design/radar_design.dart';
import 'event_composer_screen.dart';
import 'profile_hub_screen.dart';
import 'radar_theme.dart';
import 'radar_top_bar.dart';
import 'search_screen.dart';

/// Default map centre when no GPS fix or regional base is available:
/// Limbe, Cameroon.
const double _kDefaultLat = 4.0227;
const double _kDefaultLon = 9.1992;

/// Live Radar — full-viewport real map (OpenStreetMap / CARTO tiles) with
/// pitch pins, bounty markers, geofence radius circles and a collapsible
/// pitch/bounty preview sheet.
class RadarMapScreen extends ConsumerStatefulWidget {
  const RadarMapScreen({super.key});

  @override
  ConsumerState<RadarMapScreen> createState() => _RadarMapScreenState();
}

class _RadarMapScreenState extends ConsumerState<RadarMapScreen> {
  final MapController _mapController = MapController();
  final TextEditingController _searchCtrl = TextEditingController();

  int _filter = 0;
  int _seenFocus = 0;
  bool _sheetExpanded = false;
  bool _mapReady = false;
  bool _autoFramed = false;
  bool _showGeofences = true;
  double _dragDelta = 0;
  double _mapHeight = 620;

  String? _selectedEventId;
  String? _lastBountySelection;

  double? _deviceLat;
  double? _deviceLon;
  ({LatLng center, double zoom})? _pendingCamera;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _locateDevice());
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _mapController.dispose();
    super.dispose();
  }

  /// Ask for a device GPS fix; the map falls back to the regional base (or
  /// Limbe, Cameroon) when permission is denied or no fix arrives.
  Future<void> _locateDevice() async {
    try {
      final here = await LocationService.instance.getCurrent();
      if (!mounted) return;
      setState(() {
        _deviceLat = here.lat;
        _deviceLon = here.lon;
      });
    } catch (_) {
      // Permission denied or no fix: keep the regional base coordinates.
    }
  }

  ({double lat, double lon}) _origin(RadarSession? session) {
    if (_deviceLat != null && _deviceLon != null) {
      return (lat: _deviceLat!, lon: _deviceLon!);
    }
    // The regional base label ("City, Country") is the source of truth: it
    // updates on onboarding and in settings, while session viewer
    // coordinates can lag behind until the next sign-in.
    final label = (session?.regionLabel ?? '').trim();
    if (label.isNotEmpty) {
      final rc = regionCoordinates(label, label);
      return (lat: rc.$1, lon: rc.$2);
    }
    final lat = session?.viewerLatitude;
    final lon = session?.viewerLongitude;
    if (lat != null && lon != null) return (lat: lat, lon: lon);
    return (lat: _kDefaultLat, lon: _kDefaultLon);
  }

  String _regionLabel(RadarSession? session, ({double lat, double lon}) origin) {
    final label = (session?.regionLabel ?? '').trim();
    final deviceFix = _deviceLat != null && _deviceLon != null;
    if (deviceFix) {
      final near = coarseFixLabel(origin.lat, origin.lon);
      if (near != null) return near;
      return 'GPS ${origin.lat.toStringAsFixed(3)}, ${origin.lon.toStringAsFixed(3)}';
    }
    if (label.isNotEmpty) return label;
    return 'Limbe, Cameroon';
  }

  String _coordLabel(double lat, double lon) {
    final ns = lat >= 0 ? 'N' : 'S';
    final ew = lon >= 0 ? 'E' : 'W';
    return '${lat.abs().toStringAsFixed(4)}° $ns, ${lon.abs().toStringAsFixed(4)}° $ew';
  }

  ({LatLng center, double zoom}) _frameTarget(
    ({double lat, double lon}) origin,
    List<RadarEvent> events,
    List<StreamBounty> bounties,
  ) {
    final points = <({double lat, double lon})>[
      for (final e in events) (lat: e.latitude, lon: e.longitude),
      for (final b in bounties)
        if (_bountyPoint(b) != null)
          (lat: _bountyPoint(b)!.latitude, lon: _bountyPoint(b)!.longitude),
    ];
    if (points.isEmpty) {
      return (center: LatLng(origin.lat, origin.lon), zoom: 12.5);
    }
    var nearest = points.first;
    var best = double.infinity;
    for (final p in points) {
      final d = feed_geo.distanceKm(
        lat1: origin.lat,
        lon1: origin.lon,
        lat2: p.lat,
        lon2: p.lon,
      );
      if (d < best) {
        best = d;
        nearest = p;
      }
    }
    // Centre on the user's location when pitches are nearby; otherwise jump
    // to the nearest bounty/pitch so the viewport is never empty.
    if (best <= 120) {
      return (
        center: LatLng(origin.lat, origin.lon),
        zoom: best < 30 ? 12.8 : 10.5,
      );
    }
    return (
      center: LatLng(nearest.lat, nearest.lon),
      zoom: 10.5,
    );
  }

  void _moveCamera(LatLng center, double zoom) {
    final target = (center: center, zoom: zoom);
    if (!_mapReady) {
      _pendingCamera = target;
      return;
    }
    _mapController.move(center, zoom);
  }

  void _onMapReady() {
    _mapReady = true;
    final pending = _pendingCamera;
    if (pending != null) {
      _pendingCamera = null;
      _mapController.move(pending.center, pending.zoom);
    }
  }

  void _recenter() {
    final session = ref.read(sessionProvider);
    final origin = _origin(session);
    final events = _applyFilter(ref.read(filteredEventsProvider));
    final bounties = (ref.read(streamBountiesProvider).value ??
            const <StreamBounty>[])
        .where((b) => b.isFunded)
        .toList();
    final target = _frameTarget(origin, events, bounties);
    _moveCamera(target.center, target.zoom);
    setState(() {
      _searchCtrl.clear();
      _filter = 0;
    });
  }

  void _selectEvent(RadarEvent e) {
    _lastBountySelection = null;
    ref.read(selectedBountyProvider.notifier).select(null);
    setState(() => _selectedEventId = e.id);
  }

  void _selectBounty(StreamBounty b) {
    _lastBountySelection = b.id;
    setState(() => _selectedEventId = null);
    ref.read(selectedBountyProvider.notifier).select(b.id);
  }

  Future<void> _openBounty(StreamBounty b) async {
    if (!b.isFull && b.status == 'funded') {
      try {
        await ref.read(streamBountiesProvider.notifier).acceptBounty(b.id);
      } catch (_) {
        // Claim failure is non-fatal: the flow still opens for the task.
      }
    }
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => BountyFulfillmentFlow(bounty: b),
    ));
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      behavior: SnackBarBehavior.floating,
      backgroundColor: RadarTheme.panelHighest,
      duration: const Duration(milliseconds: 1600),
      content: Text(
        message,
        style: RadarType.bodySm.copyWith(color: RadarTheme.textPrimary),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final allEvents = ref.watch(filteredEventsProvider);
    final allBounties =
        ref.watch(streamBountiesProvider).value ?? const <StreamBounty>[];
    final profiles = ref.watch(profilesProvider).value ?? const <UserProfile>[];
    final session = ref.watch(sessionProvider);
    final selectedBountyId = ref.watch(selectedBountyProvider);

    ref.listen(mapFocusProvider, (previous, next) {
      if (next == null || next.token == _seenFocus) return;
      _seenFocus = next.token;
      _applyFocus(next, allEvents, allBounties);
    });
    ref.listen<String?>(selectedBountyProvider, (previous, next) {
      if (next == null || next == _lastBountySelection) return;
      _lastBountySelection = next;
      StreamBounty? match;
      for (final b in allBounties) {
        if (b.id == next) {
          match = b;
          break;
        }
      }
      if (match == null) return;
      setState(() {
        _selectedEventId = null;
        _sheetExpanded = false;
      });
      final point = _bountyPoint(match);
      if (point != null) _moveCamera(point, 13.5);
    });

    final activeBounties = allBounties.where((b) => b.isFunded).toList();
    final visible = _applyFilter(allEvents);

    RadarEvent? selectedEvent;
    if (_selectedEventId != null) {
      for (final e in allEvents) {
        if (e.id == _selectedEventId) {
          selectedEvent = e;
          break;
        }
      }
    }
    StreamBounty? selectedBounty;
    if (selectedBountyId != null) {
      for (final b in activeBounties) {
        if (b.id == selectedBountyId) {
          selectedBounty = b;
          break;
        }
      }
    }

    final origin = _origin(session);
    final regionLabel = _regionLabel(session, origin);
    final coords = _coordLabel(origin.lat, origin.lon);
    final initialTarget = _frameTarget(origin, visible, activeBounties);
    if (!_autoFramed && (visible.isNotEmpty || activeBounties.isNotEmpty)) {
      _autoFramed = true;
      _pendingCamera = initialTarget;
    }

    final hasSelection = selectedEvent != null || selectedBounty != null;
    final collapsedHeight = hasSelection ? 148.0 : 84.0;

    int? distanceToEvent;
    if (selectedEvent != null) {
      distanceToEvent = feed_geo
          .distanceKm(
            lat1: origin.lat,
            lon1: origin.lon,
            lat2: selectedEvent.latitude,
            lon2: selectedEvent.longitude,
          )
          .round();
    }
    double? distanceToBounty;
    if (selectedBounty != null) {
      distanceToBounty = bountyDistanceKm(
        lat: origin.lat,
        lon: origin.lon,
        bounty: selectedBounty,
      );
    }

    final dark = RadarTheme.current.isDark;

    return Scaffold(
      backgroundColor: RadarTheme.ink,
      body: Column(
        children: [
          RadarTopBar(
            onAvatarTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const ProfileHubScreen()),
            ),
            onBalanceTap: () => HomeShell.goTo(context, 2),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                _mapHeight = constraints.maxHeight;
                final expandedH = math.min(_mapHeight * 0.68, 520.0);
                final sheetH = _sheetExpanded ? expandedH : collapsedHeight;
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    Positioned.fill(
                      child: _LiveRadarMap(
                        events: visible,
                        bounties: activeBounties,
                        profiles: profiles,
                        selectedEventId: _selectedEventId,
                        selectedBountyId: selectedBountyId,
                        initialCenter: initialTarget.center,
                        initialZoom: initialTarget.zoom,
                        mapController: _mapController,
                        onMapReady: _onMapReady,
                        onSelectEvent: _selectEvent,
                        onSelectBounty: _selectBounty,
                        showGeofences: _showGeofences,
                      ),
                    ),
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: _MapHeader(
                        controller: _searchCtrl,
                        onQuery: (_) => setState(() {}),
                        onRecenter: _recenter,
                        onSearch: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                              builder: (_) => const SearchScreen()),
                        ),
                        onAdd: () => EventComposerScreen.show(context),
                        filter: _filter,
                        onFilter: (i) => setState(() => _filter = i),
                        count: visible.length,
                        regionLabel: regionLabel,
                        coordLabel: coords,
                      ),
                    ),
                    Positioned(
                      left: 12,
                      bottom: sheetH + 6,
                      child: IgnorePointer(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: RadarTheme.panelLowest
                                .withValues(alpha: dark ? 0.72 : 0.82),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            '© Esri · HERE · Garmin · OSM',
                            style: RadarType.capsTight.copyWith(
                              fontSize: 8,
                              color: RadarTheme.textPrimary
                                  .withValues(alpha: dark ? 0.85 : 0.9),
                            ),
                          ),
                        ),
                      ),
                    ),
                    AnimatedPositioned(
                      duration: const Duration(milliseconds: 240),
                      curve: Curves.easeOutCubic,
                      right: 12,
                      bottom: sheetH + 20,
                      child: Column(
                        children: [
                          _MapTool(
                            icon: Icons.layers_outlined,
                            tooltip: 'Map tiles',
                            onTap: () => _toast(
                              '${RadarTheme.current.isDark ? 'Dark' : 'Light'} map tiles active',
                            ),
                          ),
                          const SizedBox(height: 8),
                          _MapTool(
                            icon: _showGeofences
                                ? Icons.radar
                                : Icons.radar_outlined,
                            tooltip: 'Geofence radius',
                            onTap: () => setState(() {
                              _showGeofences = !_showGeofences;
                            }),
                          ),
                          const SizedBox(height: 8),
                          _MapTool(
                            icon: Icons.center_focus_strong,
                            tooltip: 'Recenter',
                            onTap: _recenter,
                          ),
                        ],
                      ),
                    ),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: _buildBottomSheet(
                        selectedEvent: selectedEvent,
                        selectedBounty: selectedBounty,
                        distanceToEvent: distanceToEvent,
                        distanceToBounty: distanceToBounty,
                        profiles: profiles,
                        sheetHeight: sheetH,
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBottomSheet({
    required RadarEvent? selectedEvent,
    required StreamBounty? selectedBounty,
    required int? distanceToEvent,
    required double? distanceToBounty,
    required List<UserProfile> profiles,
    required double sheetHeight,
  }) {
    UserProfile? host;
    if (selectedEvent != null) {
      for (final p in profiles) {
        if (p.id == selectedEvent.hostProfileId) {
          host = p;
          break;
        }
      }
    }

    return AnimatedContainer(
      key: const ValueKey('map-bottom-sheet'),
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
      height: sheetHeight,
      decoration: BoxDecoration(
        color: RadarTheme.panel.withValues(alpha: 0.97),
        borderRadius: const BorderRadius.vertical(
            top: Radius.circular(RadarRadius.sheet)),
        border: Border.all(color: RadarTheme.stroke),
        boxShadow: const [
          BoxShadow(
            color: Color(0xB3000000),
            blurRadius: 32,
            offset: Offset(0, -8),
          ),
        ],
      ),
      child: Column(
        children: [
          GestureDetector(
            key: const ValueKey('map-sheet-handle'),
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(() => _sheetExpanded = !_sheetExpanded),
            onVerticalDragStart: (_) => _dragDelta = 0,
            onVerticalDragUpdate: (d) {
              _dragDelta += d.primaryDelta ?? 0;
              if (_dragDelta < -24 && !_sheetExpanded) {
                _dragDelta = 0;
                setState(() => _sheetExpanded = true);
              } else if (_dragDelta > 24 && _sheetExpanded) {
                _dragDelta = 0;
                setState(() => _sheetExpanded = false);
              }
            },
            onVerticalDragEnd: (d) {
              final v = d.primaryVelocity ?? 0;
              if (v < -120 && !_sheetExpanded) {
                setState(() => _sheetExpanded = true);
              } else if (v > 120 && _sheetExpanded) {
                setState(() => _sheetExpanded = false);
              }
              _dragDelta = 0;
            },
            child: SizedBox(
              height: 24,
              child: Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: RadarTheme.lineStrong,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              physics: _sheetExpanded
                  ? const ClampingScrollPhysics()
                  : const NeverScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
              child: _buildSheetBody(
                selectedEvent: selectedEvent,
                selectedBounty: selectedBounty,
                distanceToEvent: distanceToEvent,
                distanceToBounty: distanceToBounty,
                host: host,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSheetBody({
    required RadarEvent? selectedEvent,
    required StreamBounty? selectedBounty,
    required int? distanceToEvent,
    required double? distanceToBounty,
    required UserProfile? host,
  }) {
    if (selectedBounty != null) {
      final action = selectedBounty.isClaimed
          ? 'Open active task'
          : (selectedBounty.isFull ? 'Open task' : 'Record & Earn');
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          _BountyPreview(
            bounty: selectedBounty,
            distanceKm: distanceToBounty,
            actionLabel: action,
            onOpen: () => _openBounty(selectedBounty),
          ),
          if (_sheetExpanded) ...[
            const SizedBox(height: 12),
            _BountyDetail(bounty: selectedBounty),
            const SizedBox(height: 12),
            RadarPrimaryButton(
              label: action,
              icon: Icons.videocam_rounded,
              height: 46,
              onPressed: () => _openBounty(selectedBounty),
            ),
          ],
        ],
      );
    }
    if (selectedEvent != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          _EventPreview(
            event: selectedEvent,
            distanceKm: distanceToEvent,
            expanded: _sheetExpanded,
            onOpen: () => setState(() => _sheetExpanded = !_sheetExpanded),
          ),
          if (_sheetExpanded) ...[
            const SizedBox(height: 12),
            _PlayerTelemetry(event: selectedEvent, host: host),
            const SizedBox(height: 10),
            _AccessProtocol(event: selectedEvent),
            const SizedBox(height: 10),
            _ScoutPresence(
              event: selectedEvent,
              trusted: selectedEvent.precision == GeoPrecision.exact,
            ),
            const SizedBox(height: 12),
            RadarPrimaryButton(
              label: 'Start turn-by-turn GPS directions',
              icon: Icons.turn_right,
              height: 48,
              onPressed: () => _routeTo(selectedEvent),
            ),
            const SizedBox(height: 6),
            RadarGhostButton(
              label: 'Drop 30 π Drone/Camera Bounty',
              icon: Icons.sensors,
              tone: RadarGhostTone.gold,
              height: 44,
              onPressed: () => showPostBountySheet(
                context,
                title: 'Pitch-side camera · ${selectedEvent.title}',
                amountPi: 30,
                areaName: selectedEvent.areaName,
              ),
            ),
          ],
        ],
      );
    }
    return SizedBox(
      height: 46,
      child: Row(
        children: [
          Icon(Icons.radar, size: 20, color: RadarTheme.textFaint),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  'NO PITCH SELECTED',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: RadarType.heading(
                    17,
                    weight: FontWeight.w700,
                    color: RadarTheme.textPrimary,
                    tracking: 0.6,
                    height: 1.0,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Tap a pin to preview its pitch, distance and π reward',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: RadarType.bodySm.copyWith(
                    fontSize: 11,
                    color: RadarTheme.textDim,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _applyFocus(
    MapFocusRequest request,
    List<RadarEvent> events,
    List<StreamBounty> bounties,
  ) {
    RadarEvent? match;
    if (request.profileId != null) {
      for (final e in events) {
        if (e.hostProfileId == request.profileId) {
          match = e;
          break;
        }
      }
    }
    match ??= _nearest(request.lat, request.lon, events);
    if (match == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        behavior: SnackBarBehavior.floating,
        backgroundColor: RadarTheme.panelHighest,
        content: Text(
          'No pitch pin is scheduled for ${request.label ?? 'that player'} yet.',
          style: RadarType.bodySm.copyWith(color: RadarTheme.textPrimary),
        ),
      ));
      return;
    }
    _lastBountySelection = null;
    ref.read(selectedBountyProvider.notifier).select(null);
    setState(() {
      _selectedEventId = match!.id;
      _frameFilterForFocus();
      _searchCtrl.text = '';
    });
    _moveCamera(LatLng(match.latitude, match.longitude), 15);
  }

  void _frameFilterForFocus() {
    _filter = 0;
  }

  RadarEvent? _nearest(double? lat, double? lon, List<RadarEvent> events) {
    if (events.isEmpty) return null;
    if (lat == null || lon == null) return events.first;
    RadarEvent? best;
    var bestD = double.infinity;
    for (final e in events) {
      final d = feed_geo.distanceKm(
        lat1: lat,
        lon1: lon,
        lat2: e.latitude,
        lon2: e.longitude,
      );
      if (d < bestD) {
        bestD = d;
        best = e;
      }
    }
    return best;
  }

  List<RadarEvent> _applyFilter(List<RadarEvent> events) {
    final q = _searchCtrl.text.trim().toLowerCase();
    var list = events;
    if (q.isNotEmpty) {
      list = list
          .where((e) =>
              e.title.toLowerCase().contains(q) ||
              e.hostName.toLowerCase().contains(q) ||
              (e.areaName ?? '').toLowerCase().contains(q) ||
              (e.venueName ?? '').toLowerCase().contains(q))
          .toList();
    }
    List<RadarEvent> filtered;
    switch (_filter) {
      case 0:
        final soon = DateTime.now().add(const Duration(hours: 2));
        filtered = list
            .where((e) => e.isLive || e.startsAt.isBefore(soon))
            .toList();
      case 1:
        filtered = list.where((e) => e.isLive).toList();
      case 2:
        filtered = list.where((e) => (e.minAge ?? 0) <= 17).toList();
      case 3:
        filtered = list
            .where((e) => (e.minAge ?? 0) <= 19 && (e.maxAge ?? 99) >= 17)
            .toList();
      case 4:
        filtered = list
            .where((e) => e.positionsRequired
                .any((p) => const ['ST', 'LW', 'RW'].contains(p.toUpperCase())))
            .toList();
      case 5:
        filtered =
            list.where((e) => e.precision == GeoPrecision.exact).toList();
      default:
        filtered = list;
    }
    // A filter that matches nothing must not blank the radar: fall back to the
    // full set, soonest kick-off first, so pitches stay discoverable.
    if (filtered.isEmpty && list.isNotEmpty) {
      filtered = List<RadarEvent>.from(list)
        ..sort((a, b) => a.startsAt.compareTo(b.startsAt));
    }
    return filtered;
  }

  void _routeTo(RadarEvent? event) {
    if (event == null) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      behavior: SnackBarBehavior.floating,
      backgroundColor: RadarTheme.panelHighest,
      content: Text(
        'Route ready — ${event.safeLocationLabel()}',
        style: RadarType.bodySm.copyWith(color: RadarTheme.textPrimary),
      ),
      action: SnackBarAction(
        label: 'DISMISS',
        textColor: RadarTheme.radar,
        onPressed: () {},
      ),
    ));
  }

  static LatLng? _bountyPoint(StreamBounty b) {
    final lat = b.venueLatitude ?? b.latitude;
    final lon = b.venueLongitude ?? b.longitude;
    if (lat == null || lon == null) return null;
    return LatLng(lat, lon);
  }
}

// ---------------------------------------------------------------------------
// Floating header: search, filter pills, GPS / region HUD
// ---------------------------------------------------------------------------

class _MapHeader extends StatelessWidget {
  const _MapHeader({
    required this.controller,
    required this.onQuery,
    required this.onRecenter,
    required this.onSearch,
    required this.onAdd,
    required this.filter,
    required this.onFilter,
    required this.count,
    required this.regionLabel,
    required this.coordLabel,
  });

  final TextEditingController controller;
  final ValueChanged<String> onQuery;
  final VoidCallback onRecenter;
  final VoidCallback onSearch;
  final VoidCallback onAdd;
  final int filter;
  final ValueChanged<int> onFilter;
  final int count;
  final String regionLabel;
  final String coordLabel;

  @override
  Widget build(BuildContext context) {
    final dark = RadarTheme.current.isDark;
    final surface = dark
        ? RadarTheme.panelHighest.withValues(alpha: 0.78)
        : RadarTheme.panel.withValues(alpha: 0.88);
    final pillFill = dark
        ? RadarTheme.panelHighest.withValues(alpha: 0.72)
        : RadarTheme.panel.withValues(alpha: 0.88);

    return Container(
      padding: const EdgeInsets.only(top: 8, bottom: 6),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            RadarTheme.panelLowest.withValues(alpha: dark ? 0.82 : 0.72),
            RadarTheme.panelLowest.withValues(alpha: 0.0),
          ],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: RadarSpace.md),
            child: Row(
              children: [
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: BackdropFilter(
                      filter: ui.ImageFilter.blur(sigmaX: 14, sigmaY: 14),
                      child: Container(
                        height: 44,
                        decoration: BoxDecoration(
                          color: surface,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: RadarTheme.lineStrong),
                          boxShadow: [
                            BoxShadow(
                              color: dark
                                  ? const Color(0x99000000)
                                  : const Color(0x24000000),
                              blurRadius: 16,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: Row(
                          children: [
                            const SizedBox(width: 12),
                            Icon(Icons.explore_outlined,
                                size: 18, color: RadarTheme.radar),
                            const SizedBox(width: 6),
                            Expanded(
                              child: TextField(
                                controller: controller,
                                onChanged: onQuery,
                                textInputAction: TextInputAction.search,
                                style: RadarType.bodySm.copyWith(
                                  fontSize: 11.5,
                                  color: RadarTheme.textPrimary,
                                ),
                                decoration: InputDecoration(
                                  isDense: true,
                                  filled: false,
                                  border: InputBorder.none,
                                  enabledBorder: InputBorder.none,
                                  focusedBorder: InputBorder.none,
                                  contentPadding: EdgeInsets.zero,
                                  hintText:
                                      'Search pitch, player, or area...',
                                  hintStyle: RadarType.bodySm.copyWith(
                                    fontSize: 11.5,
                                    color: RadarTheme.textDim
                                        .withValues(alpha: 0.8),
                                  ),
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Recenter GPS',
                              onPressed: onRecenter,
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints.tightFor(
                                  width: 32, height: 32),
                              icon: Icon(Icons.my_location,
                                  size: 17, color: RadarTheme.info),
                            ),
                            const SizedBox(width: 4),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                _SquareAction(
                  icon: Icons.add_location_alt_outlined,
                  tooltip: 'Publish a live pitch',
                  onTap: onAdd,
                ),
                _SquareAction(
                  icon: Icons.search,
                  tooltip: 'Global search',
                  onTap: onSearch,
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          SizedBox(
            height: 36,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                spacing: 6,
                children: [
            RadarPill(
              key: const ValueKey('map-filter-0'),
              label: 'Starting Soon',
              selected: filter == 0,
              fill: filter == 0 ? null : pillFill,
              border: RadarTheme.lineStrong,
              onTap: () => onFilter(0),
            ),
            RadarPill(
              key: const ValueKey('map-filter-1'),
              label: 'Live Now',
              dot: true,
              color: RadarTheme.cyanDeep,
              selected: filter == 1,
              fill: filter == 1 ? null : pillFill,
              border: RadarTheme.lineStrong,
              onTap: () => onFilter(1),
            ),
            RadarPill(
              key: const ValueKey('map-filter-2'),
              label: 'U-17',
              selected: filter == 2,
              fill: filter == 2 ? null : pillFill,
              border: RadarTheme.lineStrong,
              onTap: () => onFilter(2),
            ),
            RadarPill(
              key: const ValueKey('map-filter-3'),
              label: 'U-19',
              selected: filter == 3,
              fill: filter == 3 ? null : pillFill,
              border: RadarTheme.lineStrong,
              onTap: () => onFilter(3),
            ),
            RadarPill(
              label: 'Strikers',
              icon: Icons.sports_soccer,
              selected: filter == 4,
              fill: filter == 4 ? null : pillFill,
              border: RadarTheme.lineStrong,
              onTap: () => onFilter(4),
            ),
            RadarPill(
              label: 'Verified Scouts Only',
              icon: Icons.verified_outlined,
              selected: filter == 5,
              fill: filter == 5 ? null : pillFill,
              border: RadarTheme.lineStrong,
              onTap: () => onFilter(5),
            ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 4),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: RadarSpace.md),
            child: Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: RadarTheme.panelLowest.withValues(alpha: 0.6),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: RadarTheme.info.withValues(alpha: 0.25),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.satellite_alt_outlined,
                      size: 11, color: RadarTheme.info),
                  const SizedBox(width: 4),
                  Flexible(
                    child: RadarCaps(
                      '${regionLabel.toUpperCase()} // $coordLabel',
                      size: 8,
                      color: RadarTheme.info.withValues(alpha: 0.9),
                      tracking: 0.7,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SquareAction extends StatelessWidget {
  const _SquareAction({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: RadarTheme.current.isDark
            ? RadarTheme.panelHighest.withValues(alpha: 0.78)
            : RadarTheme.panel.withValues(alpha: 0.88),
        shape: const CircleBorder(),
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: SizedBox(
            width: 38,
            height: 38,
            child: Icon(icon, size: 18, color: RadarTheme.textPrimary),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Full-viewport live map: real tiles, geofence circles, pitch + bounty pins
// ---------------------------------------------------------------------------

class _LiveRadarMap extends StatefulWidget {
  const _LiveRadarMap({
    required this.events,
    required this.bounties,
    required this.profiles,
    required this.selectedEventId,
    required this.selectedBountyId,
    required this.initialCenter,
    required this.initialZoom,
    required this.mapController,
    required this.onMapReady,
    required this.onSelectEvent,
    required this.onSelectBounty,
    required this.showGeofences,
  });

  final List<RadarEvent> events;
  final List<StreamBounty> bounties;
  final List<UserProfile> profiles;
  final String? selectedEventId;
  final String? selectedBountyId;
  final LatLng initialCenter;
  final double initialZoom;
  final MapController mapController;
  final VoidCallback onMapReady;
  final ValueChanged<RadarEvent> onSelectEvent;
  final ValueChanged<StreamBounty> onSelectBounty;
  final bool showGeofences;

  @override
  State<_LiveRadarMap> createState() => _LiveRadarMapState();
}

class _LiveRadarMapState extends State<_LiveRadarMap> {
  bool _tileLoadFailed = false;

  LatLng? _eventPoint(RadarEvent e) {
    if (e.latitude == 0 && e.longitude == 0) return null;
    final p = generalizeForMinor(e.latitude, e.longitude,
        isMinor: e.isMinorProtected);
    return LatLng(p.lat, p.lon);
  }

  LatLng? _bountyPoint(StreamBounty b) {
    final lat = b.venueLatitude ?? b.latitude;
    final lon = b.venueLongitude ?? b.longitude;
    if (lat == null || lon == null) return null;
    return LatLng(lat, lon);
  }

  (String, Color) _bountyStatus(StreamBounty b) {
    if (b.isFull) return ('Full for now', RadarTheme.textDim);
    if (b.isClaimed) return ('Claimed', RadarTheme.cyanDeep);
    return ('Most needed', RadarTheme.goldText);
  }

  @override
  Widget build(BuildContext context) {
    final dark = RadarTheme.current.isDark;
    // Esri Canvas basemaps: no API key, CORS-enabled, dark + light twins
    // that match the app theme (CARTO now watermarks keyless tiles).
    final tileUrl = dark
        ? 'https://server.arcgisonline.com/ArcGIS/rest/services/Canvas/World_Dark_Gray_Base/MapServer/tile/{z}/{y}/{x}'
        : 'https://server.arcgisonline.com/ArcGIS/rest/services/Canvas/World_Light_Gray_Base/MapServer/tile/{z}/{y}/{x}';

    final circles = <CircleMarker>[
      if (widget.showGeofences) ...[
        for (final e in widget.events)
          if (_eventPoint(e) != null)
            CircleMarker(
              point: _eventPoint(e)!,
              radius: 220,
              useRadiusInMeter: true,
              color: (e.isLive ? RadarTheme.radar : RadarTheme.cyanDeep)
                  .withValues(alpha: 0.10),
              borderColor:
                  (e.isLive ? RadarTheme.radar : RadarTheme.cyanDeep)
                      .withValues(alpha: 0.45),
              borderStrokeWidth: 1,
            ),
        for (final b in widget.bounties)
          if (_bountyPoint(b) != null)
            CircleMarker(
              point: _bountyPoint(b)!,
              radius: 150,
              useRadiusInMeter: true,
              color: _bountyStatus(b).$2.withValues(alpha: 0.10),
              borderColor: _bountyStatus(b).$2.withValues(alpha: 0.5),
              borderStrokeWidth: 1.2,
            ),
      ],
    ];

    final markers = <Marker>[
      for (final e in widget.events)
        if (_eventPoint(e) != null)
          Marker(
            key: ValueKey('map-event-marker-${e.id}'),
            point: _eventPoint(e)!,
            width: 56,
            height: 52,
            alignment: Alignment.topCenter,
            child: _EventMapPin(
              key: ValueKey('map-event-pin-${e.id}'),
              event: e,
              selected: e.id == widget.selectedEventId,
              onTap: () => widget.onSelectEvent(e),
            ),
          ),
      for (final b in widget.bounties)
        if (_bountyPoint(b) != null)
          Marker(
            key: ValueKey('map-bounty-marker-${b.id}'),
            point: _bountyPoint(b)!,
            width: 88,
            height: 78,
            alignment: Alignment.topCenter,
            child: _BountyMapPin(
              key: ValueKey('map-bounty-pin-${b.id}'),
              bounty: b,
              selected: b.id == widget.selectedBountyId,
              statusLabel: _bountyStatus(b).$1,
              color: _bountyStatus(b).$2,
              onTap: () => widget.onSelectBounty(b),
            ),
          ),
    ];

    return Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(
          color: dark ? RadarTheme.panelLowest : RadarTheme.panelLowest,
          child: CustomPaint(
            painter: TacticalGridPainter(
              spacing: 26,
              dot: true,
              color: dark ? Colors.white : RadarTheme.textDim,
            ),
          ),
        ),
        FlutterMap(
          mapController: widget.mapController,
          options: MapOptions(
            initialCenter: widget.initialCenter,
            initialZoom: widget.initialZoom,
            minZoom: 3,
            maxZoom: 18,
            backgroundColor: Colors.transparent,
            onMapReady: widget.onMapReady,
          ),
          children: [
            TileLayer(
              key: ValueKey('radar-tiles-${dark ? 'dark' : 'light'}'),
              urlTemplate: tileUrl,
              userAgentPackageName: 'dev.radar.app',
              tileProvider: NetworkTileProvider(
                silenceExceptions: true,
                cachingProvider: const DisabledMapCachingProvider(),
              ),
              errorTileCallback: (_, _, _) {
                if (!_tileLoadFailed && mounted) {
                  setState(() => _tileLoadFailed = true);
                }
              },
            ),
            if (circles.isNotEmpty) CircleLayer(circles: circles),
            MarkerLayer(markers: markers),
          ],
        ),
        if (_tileLoadFailed)
          Positioned(
            left: 12,
            bottom: 160,
            child: IgnorePointer(
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: RadarTheme.panelHighest.withValues(alpha: 0.88),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: RadarTheme.stroke),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.cloud_off_outlined,
                        size: 11, color: RadarTheme.goldText),
                    const SizedBox(width: 4),
                    RadarCaps(
                      'Offline tiles · pin view',
                      size: 8,
                      color: RadarTheme.textDim,
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _BountyMapPin extends StatelessWidget {
  const _BountyMapPin({
    super.key,
    required this.bounty,
    required this.selected,
    required this.statusLabel,
    required this.color,
    required this.onTap,
  });

  final StreamBounty bounty;
  final bool selected;
  final String statusLabel;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final icon = bounty.isFull
        ? Icons.block
        : (bounty.isClaimed
            ? Icons.person_pin_circle_outlined
            : Icons.videocam_rounded);
    return Tooltip(
      message: '${bounty.title} · $statusLabel · ${fmtPi(bounty.amountPi)} π',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              padding:
                  const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: RadarTheme.panelHighest.withValues(alpha: 0.95),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: selected
                      ? color
                      : color.withValues(alpha: 0.65),
                  width: selected ? 1.6 : 1,
                ),
                boxShadow: [
                  BoxShadow(
                    color: color.withValues(alpha: selected ? 0.5 : 0.25),
                    blurRadius: selected ? 14 : 8,
                    spreadRadius: -2,
                  ),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 13,
                    height: 13,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: RadarTheme.goldCoin,
                      shape: BoxShape.circle,
                    ),
                    child: Text(
                      'π',
                      style: RadarType.capsTight.copyWith(
                        fontSize: 8,
                        color: const Color(0xFF442B00),
                        height: 1,
                      ),
                    ),
                  ),
                  const SizedBox(width: 3),
                  Text(
                    '${fmtPi(bounty.amountPi)} π',
                    style: RadarType.capsTight.copyWith(
                      fontSize: 8.5,
                      color: RadarTheme.goldText,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 2),
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              width: selected ? 34 : 28,
              height: selected ? 34 : 28,
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
                border: Border.all(
                  color: RadarTheme.panelLowest.withValues(alpha: 0.85),
                  width: 1.5,
                ),
                boxShadow: [
                  BoxShadow(
                    color: color.withValues(alpha: selected ? 0.75 : 0.45),
                    blurRadius: selected ? 16 : 10,
                  ),
                ],
              ),
              child: Icon(
                icon,
                size: selected ? 17 : 14,
                color: RadarTheme.current.isDark
                    ? const Color(0xFF0A0E17)
                    : Colors.white,
              ),
            ),
            Container(
              width: 2,
              height: 6,
              decoration: BoxDecoration(
                color: color,
                borderRadius:
                    const BorderRadius.vertical(bottom: Radius.circular(999)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EventMapPin extends StatelessWidget {
  const _EventMapPin({
    super.key,
    required this.event,
    required this.selected,
    required this.onTap,
  });

  final RadarEvent event;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final live = event.isLive;
    final accent = live ? RadarTheme.radar : RadarTheme.cyanDeep;
    return Tooltip(
      message: '${event.venueName ?? event.areaName ?? event.title}'
          '${live ? ' · LIVE' : ''}',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              width: selected ? 32 : 26,
              height: selected ? 32 : 26,
              decoration: BoxDecoration(
                color: accent,
                shape: BoxShape.circle,
                border: Border.all(
                  color: RadarTheme.panelLowest.withValues(alpha: 0.9),
                  width: 1.5,
                ),
                boxShadow: [
                  BoxShadow(
                    color: accent.withValues(alpha: selected ? 0.75 : 0.45),
                    blurRadius: selected ? 16 : 10,
                  ),
                ],
              ),
              child: Icon(
                live ? Icons.sports_soccer : Icons.videocam_outlined,
                size: selected ? 16 : 13,
                color: live
                    ? RadarTheme.onAccent
                    : (RadarTheme.current.isDark
                        ? const Color(0xFF001F24)
                        : Colors.white),
              ),
            ),
            Container(
              width: 2,
              height: 6,
              decoration: BoxDecoration(
                color: accent,
                borderRadius:
                    const BorderRadius.vertical(bottom: Radius.circular(999)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MapTool extends StatelessWidget {
  const _MapTool({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: RadarTheme.panelHighest.withValues(alpha: 0.94),
        elevation: 3,
        shadowColor: const Color(0x66000000),
        shape: CircleBorder(
          side: BorderSide(color: RadarTheme.lineStrong),
        ),
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: SizedBox(
            width: 36,
            height: 36,
            child: Icon(icon, size: 18, color: RadarTheme.textPrimary),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Collapsed preview cards
// ---------------------------------------------------------------------------

class _BountyPreview extends StatelessWidget {
  const _BountyPreview({
    required this.bounty,
    required this.distanceKm,
    required this.actionLabel,
    required this.onOpen,
  });

  final StreamBounty bounty;
  final double? distanceKm;
  final String actionLabel;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final status = bounty.isFull
        ? 'Full for now'
        : (bounty.isClaimed ? 'Claimed' : 'Most needed');
    final statusColor = bounty.isFull
        ? RadarTheme.textDim
        : (bounty.isClaimed ? RadarTheme.cyanDeep : RadarTheme.goldText);
    final distance = distanceKm == null
        ? (bounty.areaName)
        : '${distanceKm!.toStringAsFixed(1)} km away';
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                bounty.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: RadarType.heading(
                  17,
                  weight: FontWeight.w700,
                  color: RadarTheme.textPrimary,
                  tracking: 0.3,
                  height: 1.1,
                ),
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Icon(Icons.navigation_outlined,
                      size: 12, color: RadarTheme.info),
                  const SizedBox(width: 3),
                  Flexible(
                    child: Text(
                      distance,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: RadarType.bodySm.copyWith(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        color: RadarTheme.info,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      status,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: RadarType.capsTight.copyWith(
                        fontSize: 8.5,
                        color: statusColor,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 16,
                    height: 16,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: RadarTheme.goldCoin,
                      shape: BoxShape.circle,
                    ),
                    child: Text(
                      'π',
                      style: RadarType.capsTight.copyWith(
                        fontSize: 9,
                        color: const Color(0xFF442B00),
                        height: 1,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '${fmtPi(bounty.amountPi)} π reward',
                    style: RadarType.capsTight.copyWith(
                      fontSize: 10,
                      color: RadarTheme.goldText,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(width: 10),
        _SheetCta(label: actionLabel, onPressed: onOpen),
      ],
    );
  }
}

class _BountyDetail extends StatelessWidget {
  const _BountyDetail({required this.bounty});

  final StreamBounty bounty;

  @override
  Widget build(BuildContext context) {
    final status = bounty.isFull
        ? 'Full for now'
        : (bounty.isClaimed ? 'Claimed' : 'Most needed');
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: RadarTheme.panelHigh,
        borderRadius: BorderRadius.circular(RadarRadius.sheet),
        border: Border.all(color: RadarTheme.stroke),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'BOUNTY BRIEF',
                  style: RadarType.heading(
                    13,
                    weight: FontWeight.w700,
                    color: RadarTheme.textPrimary,
                    tracking: 0.8,
                  ),
                ),
              ),
              RadarCaps(status, size: 8, color: RadarTheme.goldText),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            bounty.brief.trim().isEmpty
                ? 'No extra brief details. Open the task to begin filming.'
                : bounty.brief,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: RadarType.bodySm.copyWith(
              fontSize: 11.5,
              height: 1.35,
              color: RadarTheme.textDim,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              MetricChip(
                  code: 'AREA',
                  value: bounty.areaName,
                  accent: RadarTheme.info),
              MetricChip(
                  code: 'POSTED BY',
                  value: bounty.posterName,
                  accent: RadarTheme.radar),
              MetricChip(
                  code: 'LENGTH',
                  value: '${bounty.durationMinutes} min',
                  accent: RadarTheme.goldText),
            ],
          ),
        ],
      ),
    );
  }
}

class _EventPreview extends StatelessWidget {
  const _EventPreview({
    required this.event,
    required this.distanceKm,
    required this.expanded,
    required this.onOpen,
  });

  final RadarEvent event;
  final int? distanceKm;
  final bool expanded;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final title = (event.venueName ?? event.areaName ?? event.title);
    final sub = distanceKm == null
        ? (event.areaName ?? 'No GPS fix')
        : '$distanceKm km away · ${event.isLive ? 'LIVE NOW' : event.type.label}';
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      title.toUpperCase(),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: RadarType.heading(
                        18,
                        weight: FontWeight.w700,
                        color: RadarTheme.textPrimary,
                        tracking: 0.4,
                        height: 1.05,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: RadarTheme.radar,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      'MATCH RADAR',
                      style: RadarType.capsTight.copyWith(
                        fontSize: 7.5,
                        color: RadarTheme.onAccent,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Icon(Icons.navigation_outlined,
                      size: 12, color: RadarTheme.info),
                  const SizedBox(width: 3),
                  Expanded(
                    child: Text(
                      sub,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: RadarType.bodySm.copyWith(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        color: event.isLive
                            ? RadarTheme.radar
                            : RadarTheme.info,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                '${event.hostName} · ${event.precision == GeoPrecision.exact ? 'Exact venue' : 'Approximate area'}',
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
        const SizedBox(width: 10),
        _SheetCta(
          label: expanded ? 'Hide' : 'View pitch',
          onPressed: onOpen,
        ),
      ],
    );
  }
}

/// Compact sheet CTA sized to fit beside the preview text on 320 px screens.
class _SheetCta extends StatelessWidget {
  const _SheetCta({required this.label, required this.onPressed});

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 108,
      height: 40,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: RadarTheme.radar,
          borderRadius: BorderRadius.circular(10),
          boxShadow: [
            BoxShadow(
              color: RadarTheme.radar.withValues(alpha: 0.35),
              blurRadius: 14,
              spreadRadius: -3,
            ),
          ],
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Text(
                  label.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: RadarType.capsTight.copyWith(
                    fontSize: 8.8,
                    fontWeight: FontWeight.w800,
                    color: RadarTheme.onAccent,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PlayerTelemetry extends StatelessWidget {
  const _PlayerTelemetry({required this.event, required this.host});

  final RadarEvent event;
  final UserProfile? host;

  @override
  Widget build(BuildContext context) {
    final name = host?.bestName ?? event.hostName;
    final positions = host?.positions ?? const <String>[];
    final pos = positions.isNotEmpty ? positions.first : '—';
    final pac =
        ((host?.credibilityScore ?? 60) * 0.6 + 55).clamp(40, 99).round();
    final dri =
        ((host?.credibilityScore ?? 60) * 0.5 + 50).clamp(40, 99).round();
    final age = host?.age;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: RadarTheme.panelHigh,
        borderRadius: BorderRadius.circular(RadarRadius.sheet),
        boxShadow: [
          BoxShadow(
            color: RadarTheme.current.isDark
                ? const Color(0x59000000)
                : const Color(0x1A000000),
            blurRadius: 16,
          ),
        ],
      ),
      child: Row(
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(RadarRadius.card),
                child: RadarAvatar(name: name, url: host?.avatarUrl, size: 60),
              ),
              Positioned(
                right: -1,
                bottom: -1,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                  decoration: BoxDecoration(
                    color: RadarTheme.radar,
                    borderRadius: const BorderRadius.only(
                      topLeft: Radius.circular(4),
                      bottomRight: Radius.circular(8),
                    ),
                  ),
                  child: Text(
                    pos,
                    style: RadarType.capsTight.copyWith(
                      fontSize: 8,
                      color: RadarTheme.onAccent,
                      height: 1.2,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: RadarType.heading(
                          19,
                          weight: FontWeight.w600,
                          color: RadarTheme.textPrimary,
                          height: 1.0,
                        ),
                      ),
                    ),
                    if (age != null) ...[
                      const SizedBox(width: 6),
                      RadarCaps('AGE $age',
                          size: 9, color: RadarTheme.textDim),
                    ],
                    const Spacer(),
                    Text(
                      '$pac PAC',
                      style: RadarType.metricMd.copyWith(
                        fontSize: 15,
                        color: RadarTheme.greenDeep,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 5,
                  runSpacing: 4,
                  children: [
                    MetricChip(
                        code: 'DRI', value: '$dri', accent: RadarTheme.info),
                    MetricChip(
                      code: 'CRED',
                      value: (host?.credibilityScore ?? 0).toStringAsFixed(0),
                      accent: RadarTheme.radar,
                    ),
                    MetricChip(
                      code: 'FORM',
                      value: (host?.rating ?? 0).toStringAsFixed(1),
                      accent: RadarTheme.goldText,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _AccessProtocol extends StatelessWidget {
  const _AccessProtocol({required this.event});

  final RadarEvent event;

  @override
  Widget build(BuildContext context) {
    final text = (event.description ?? '').trim();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: RadarTheme.panelHigh.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(RadarRadius.card),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline, size: 17, color: RadarTheme.cyanDeep),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                RadarCaps(
                  'PITCHSIDE ACCESS PROTOCOL',
                  size: 9.5,
                  color: RadarTheme.cyanDeep,
                  tracking: 0.9,
                ),
                const SizedBox(height: 3),
                Text(
                  text.isEmpty
                      ? 'Venue instructions are shared by the host after registration. Bring club scout accreditation to reception.'
                      : text,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: RadarType.bodySm.copyWith(
                    fontSize: 11.5,
                    height: 1.35,
                    color: RadarTheme.textDim,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ScoutPresence extends StatelessWidget {
  const _ScoutPresence({required this.event, required this.trusted});

  final RadarEvent event;
  final bool trusted;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: RadarTheme.panel,
        borderRadius: BorderRadius.circular(RadarRadius.card),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 46,
            height: 24,
            child: Stack(
              children: [
                for (var i = 0; i < 3; i++)
                  Positioned(
                    left: i * 11,
                    child: Container(
                      padding: const EdgeInsets.all(1),
                      decoration: BoxDecoration(
                        color: RadarTheme.panel,
                        shape: BoxShape.circle,
                      ),
                      child: RadarAvatar(
                        name: trusted ? 'WH' : 'RA',
                        size: 20,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              '${event.attendingCount} Scouts Checked In',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: RadarType.bodySm.copyWith(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: RadarTheme.textPrimary,
              ),
            ),
          ),
          RadarCaps(
            trusted ? 'WEST HAM • BRENTFORD' : 'AREA ONLY',
            size: 8,
            color: RadarTheme.textFaint,
            tracking: 0.7,
          ),
        ],
      ),
    );
  }
}

