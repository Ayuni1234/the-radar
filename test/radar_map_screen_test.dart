import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:the_radar/src/data/location_service.dart';
import 'package:the_radar/src/models/enums.dart';
import 'package:the_radar/src/models/radar_event.dart';
import 'package:the_radar/src/models/stream_bounty.dart';
import 'package:the_radar/src/models/user_profile.dart';
import 'package:the_radar/src/state/auth_controller.dart';
import 'package:the_radar/src/state/bounty_selection.dart';
import 'package:the_radar/src/state/radar_providers.dart';
import 'package:the_radar/src/ui/bounty_fulfillment_flow.dart';
import 'package:the_radar/src/ui/radar_map_screen.dart';
import 'package:the_radar/src/ui/radar_theme.dart';

import 'helpers/mock_path_provider.dart';

List<StreamBounty> _bounties() => <StreamBounty>[
      StreamBounty(
        id: 'b-nearest-open',
        posterProfileId: 'p-poster',
        posterName: 'Ndi Scouts',
        title: 'Mile 4 Stadium · U17 Winger footage',
        brief: 'Film the U17 winger.',
        areaName: 'Limbe — Mile 4',
        venueName: 'Mile 4 Stadium',
        latitude: 4.0227,
        longitude: 9.1992,
        amountPi: 8,
        durationMinutes: 15,
        status: 'funded',
        maxSubmissions: 3,
        createdAt: DateTime.now().subtract(const Duration(hours: 1)),
      ),
      StreamBounty(
        id: 'b-claimed',
        posterProfileId: 'p-poster',
        posterName: 'Ayuni · Limbe',
        title: 'Bota Pitch · Central Midfield',
        brief: 'In progress.',
        areaName: 'Limbe — Bota',
        venueName: 'Bota Pitch',
        latitude: 4.0500,
        longitude: 9.2300,
        amountPi: 5,
        durationMinutes: 90,
        status: 'accepted',
        streamerName: 'Ayuni',
        createdAt: DateTime.now().subtract(const Duration(hours: 2)),
      ),
      StreamBounty(
        id: 'b-full',
        posterProfileId: 'p-poster',
        posterName: 'Coastline FC',
        title: 'Bonanjo Arena · Goalkeeper Clips',
        brief: 'Slots filled.',
        areaName: 'Douala — Bonanjo',
        venueName: 'Bonanjo Arena',
        latitude: 4.0000,
        longitude: 9.1600,
        amountPi: 15,
        durationMinutes: 20,
        status: 'funded',
        maxSubmissions: 1,
        submissionCount: 1,
        createdAt: DateTime.now().subtract(const Duration(hours: 3)),
      ),
    ];

List<RadarEvent> _events() => <RadarEvent>[
      RadarEvent(
        id: 'e-limbe',
        type: RadarEventType.trainingSession,
        title: 'Limbe technical session',
        hostProfileId: 'p-host',
        hostName: 'Limbe Academy',
        latitude: 4.0450,
        longitude: 9.1750,
        startsAt: DateTime.now().add(const Duration(hours: 1)),
        endsAt: DateTime.now().add(const Duration(hours: 3)),
        precision: GeoPrecision.exact,
        venueName: 'Limbe Stadium',
        areaName: 'Limbe — Town',
        attendingCount: 12,
      ),
    ];

const _limbeSession = RadarSession(
  piUid: 'test-uid',
  username: 'Ayuni',
  kycVerified: true,
  isDemo: true,
  profileId: 'p-ayuni',
  viewerLatitude: 4.0227,
  viewerLongitude: 9.1992,
  regionLabel: 'Limbe, Cameroon',
);

class _FixedAuth extends AuthController {
  _FixedAuth(this.session);

  final RadarSession session;

  @override
  Future<AuthState> build() async => AuthSignedIn(session);
}

class _FixedBounties extends StreamBountiesController {
  @override
  Future<List<StreamBounty>> build() async => _bounties();

  @override
  Future<void> refresh() async {}

  @override
  Future<bool> acceptBounty(String bountyId) async => true;
}

class _FixedEvents extends RadarEventsController {
  @override
  Future<List<RadarEvent>> build() async => _events();
}

class _FixedProfiles extends ProfilesController {
  @override
  Future<List<UserProfile>> build() async => <UserProfile>[];
}

void main() {
  mockPathProviderForMapCache();

  setUp(() {
    RadarTheme.current = RadarPalette.dark;
    // No device GPS in the map tests: the regional base drives the HUD.
    LocationService.overrideForTesting = () async =>
        throw const LocationException('no gps');
  });

  tearDown(() {
    RadarTheme.current = RadarPalette.dark;
    LocationService.overrideForTesting = null;
  });

  Future<ProviderContainer> pumpMap(
    WidgetTester tester,
    Size size, {
    RadarSession session = _limbeSession,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    await tester.binding.setSurfaceSize(size);
    addTearDown(tester.view.reset);
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(ProviderScope(
      overrides: [
        authProvider.overrideWith(() => _FixedAuth(session)),
        streamBountiesProvider.overrideWith(_FixedBounties.new),
        radarEventsProvider.overrideWith(_FixedEvents.new),
        profilesProvider.overrideWith(_FixedProfiles.new),
      ],
      child: MaterialApp(
        theme: RadarTheme.dark,
        home: const RadarMapScreen(),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    while (tester.takeException() != null) {}
    return ProviderScope.containerOf(tester.element(find.byType(RadarMapScreen)));
  }

  testWidgets('Radar Map renders a full-height live map with floating controls',
      (tester) async {
    await pumpMap(tester, const Size(360, 800));

    expect(find.byType(FlutterMap), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Full-viewport map fills the tab area below the top bar.
    final map = tester.getRect(find.byType(FlutterMap));
    final topBar = tester.getRect(find.byKey(const ValueKey('radar-top-bar')));
    expect(map.top, greaterThanOrEqualTo(topBar.bottom - 1));
    expect(map.width, 360);
    expect(map.height, greaterThan(480));

    // Floating search and filter pills over the map.
    expect(find.text('Search pitch, player, or area...'), findsOneWidget);
    expect(find.text('STARTING SOON'), findsOneWidget);
    expect(find.text('LIVE NOW'), findsOneWidget);
    expect(find.text('U-17'), findsOneWidget);
    expect(find.text('U-19'), findsOneWidget);

    // Dynamic regional coordinates, no London placeholder strings.
    expect(find.textContaining('LIMBE, CAMEROON'), findsOneWidget);
    expect(find.textContaining('HACKNEY'), findsNothing);
    expect(find.textContaining('EAST LONDON'), findsNothing);

    // Status-coloured bounty pins with π badges and pitch marker.
    expect(find.byKey(const ValueKey('map-bounty-pin-b-nearest-open')),
        findsOneWidget);
    expect(find.byKey(const ValueKey('map-bounty-pin-b-claimed')),
        findsOneWidget);
    expect(find.byKey(const ValueKey('map-bounty-pin-b-full')),
        findsOneWidget);
    expect(find.byKey(const ValueKey('map-event-pin-e-limbe')),
        findsOneWidget);
    expect(find.text('8 π'), findsOneWidget);

    // Bottom sheet starts collapsed and compact.
    final sheet =
        tester.getRect(find.byKey(const ValueKey('map-bottom-sheet')));
    expect(sheet.bottom, 800);
    expect(sheet.height, lessThan(140));
    expect(find.text('NO PITCH SELECTED'), findsOneWidget);
  });

  testWidgets('map centres on the regional base, not stale session coords',
      (tester) async {
    // Onboarding sets the region label but the session coordinates can still
    // hold the old fallback (Accra) until the next sign-in. The map must use
    // the region base so Limbe pins stay in view.
    await pumpMap(
      tester,
      const Size(360, 800),
      session: const RadarSession(
        piUid: 'test-uid',
        username: 'Ayuni',
        kycVerified: true,
        isDemo: true,
        profileId: 'p-ayuni',
        viewerLatitude: 5.6037,
        viewerLongitude: -0.1870,
        regionLabel: 'Limbe, Cameroon',
      ),
    );

    expect(find.textContaining('4.0227° N'), findsOneWidget);
    expect(find.textContaining('0.1870° W'), findsNothing);
    final pin = tester.getRect(
        find.byKey(const ValueKey('map-bounty-pin-b-nearest-open')));
    expect(pin.left, greaterThanOrEqualTo(0));
    expect(pin.right, lessThanOrEqualTo(360));
    expect(pin.top, greaterThanOrEqualTo(0));
    expect(pin.bottom, lessThanOrEqualTo(800));

    // Keyless Esri basemap tiles (CARTO now watermarks keyless tiles).
    final layers = tester
        .widgetList<TileLayer>(find.byType(TileLayer))
        .toList();
    expect(layers, isNotEmpty);
    expect(layers.first.urlTemplate, contains('arcgisonline.com'));
    expect(layers.first.urlTemplate, isNot(contains('cartocdn')));
    expect(find.textContaining('Esri'), findsOneWidget);
  });

  testWidgets('tapping a bounty pin selects it, syncs board and opens flow',
      (tester) async {
    final container = await pumpMap(tester, const Size(360, 800));

    await tester.tap(find.byKey(const ValueKey('map-bounty-pin-b-nearest-open')));
    await tester.pump(const Duration(milliseconds: 300));

    expect(container.read(selectedBountyProvider), 'b-nearest-open');
    expect(find.text('Mile 4 Stadium · U17 Winger footage'), findsOneWidget);
    // Long bounty names wrap to two lines instead of being clipped.
    expect(
      tester
          .widget<Text>(find.text('Mile 4 Stadium · U17 Winger footage'))
          .maxLines,
      2,
    );
    expect(find.textContaining('0.0 km away'), findsOneWidget);
    expect(find.text('8 π reward'), findsOneWidget);
    expect(find.text('RECORD & EARN'), findsOneWidget);

    // Collapsed preview stays compact after selecting a pin.
    final sheet =
        tester.getRect(find.byKey(const ValueKey('map-bottom-sheet')));
    expect(sheet.height, lessThan(170));

    await tester.tap(find.text('RECORD & EARN'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(BountyFulfillmentFlow), findsOneWidget);
  });

  testWidgets('tapping a pitch pin shows its preview and the sheet drags open',
      (tester) async {
    final container = await pumpMap(tester, const Size(360, 800));

    await tester.tap(find.byKey(const ValueKey('map-event-pin-e-limbe')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(container.read(selectedBountyProvider), isNull);
    expect(find.text('LIMBE STADIUM'), findsOneWidget);
    expect(find.text('VIEW PITCH'), findsOneWidget);

    final collapsed =
        tester.getRect(find.byKey(const ValueKey('map-bottom-sheet')));
    await tester.drag(
        find.byKey(const ValueKey('map-sheet-handle')), const Offset(0, -120));
    await tester.pump(const Duration(milliseconds: 350));
    final expanded =
        tester.getRect(find.byKey(const ValueKey('map-bottom-sheet')));
    expect(expanded.height, greaterThan(collapsed.height));
    expect(find.text('Limbe Academy'), findsWidgets);
  });
}
