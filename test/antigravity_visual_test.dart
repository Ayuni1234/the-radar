import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:the_radar/main.dart';
import 'package:the_radar/src/data/location_service.dart';
import 'package:the_radar/src/models/stream_bounty.dart';
import 'package:the_radar/src/state/auth_controller.dart';
import 'package:the_radar/src/state/radar_providers.dart';
import 'package:the_radar/src/ui/bounty_board_screen.dart';
import 'package:the_radar/src/ui/bounty_fulfillment_flow.dart';
import 'package:the_radar/src/ui/design/radar_glow.dart';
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
        kickoffAt: DateTime.now().add(const Duration(minutes: 45)),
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
        latitude: 4.0300,
        longitude: 9.2050,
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
        latitude: 4.0511,
        longitude: 9.7679,
        amountPi: 15,
        durationMinutes: 20,
        status: 'funded',
        maxSubmissions: 1,
        submissionCount: 1,
        createdAt: DateTime.now().subtract(const Duration(hours: 3)),
      ),
    ];

class _FixedAuth extends AuthController {
  @override
  Future<AuthState> build() async => const AuthSignedIn(RadarSession(
        piUid: 'test-uid',
        username: 'Ayuni',
        kycVerified: true,
        isDemo: true,
        profileId: 'p-ayuni',
        viewerLatitude: 4.0227,
        viewerLongitude: 9.1992,
      ));
}

class _FixedBounties extends StreamBountiesController {
  @override
  Future<List<StreamBounty>> build() async => _bounties();

  @override
  Future<void> refresh() async {}
}

void main() {
  mockPathProviderForMapCache();

  setUp(() {
    RadarTheme.current = RadarPalette.dark;
    LocationService.overrideForTesting = () async => (lat: 4.0227, lon: 9.1992);
  });

  tearDown(() {
    RadarTheme.current = RadarPalette.dark;
    LocationService.overrideForTesting = null;
  });

  Future<void> pumpBoard(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    await tester.binding.setSurfaceSize(size);
    addTearDown(tester.view.reset);
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(ProviderScope(
      overrides: [
        authProvider.overrideWith(_FixedAuth.new),
        streamBountiesProvider.overrideWith(_FixedBounties.new),
      ],
      child: MaterialApp(
        theme: RadarTheme.dark,
        home: const BountyBoardScreen(),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('header theme toggle switches dark default to light and back',
      (tester) async {
    await pumpBoard(tester, const Size(412, 892));

    expect(RadarTheme.current.isDark, isTrue);
    expect(find.byTooltip('Switch to light theme'), findsOneWidget);

    await tester.tap(find.byTooltip('Switch to light theme'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(RadarTheme.current.isDark, isFalse);
    expect(RadarTheme.light.scaffoldBackgroundColor, const Color(0xFFF5F7F2));
    expect(find.byTooltip('Switch to dark theme'), findsOneWidget);
    expect(find.byType(RadarAtmosphere), findsWidgets);

    await tester.tap(find.byTooltip('Switch to dark theme'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(RadarTheme.current.isDark, isTrue);
  });

  testWidgets('board fits 360x800: glowing top task, pi pill and nav unclipped',
      (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(tester.view.reset);
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(ProviderScope(
      overrides: [
        authProvider.overrideWith(_FixedAuth.new),
        streamBountiesProvider.overrideWith(_FixedBounties.new),
      ],
      child: MaterialApp(theme: RadarTheme.dark, home: const HomeShell()),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    while (tester.takeException() != null) {}

    await tester.tap(find.text('π Bounties'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.takeException(), isNull);

    expect(find.byType(BountyBoardScreen), findsOneWidget);

    final pillRect =
        tester.getRect(find.byKey(const ValueKey('pi-balance-chip')));
    expect(pillRect.left, greaterThanOrEqualTo(0));
    expect(pillRect.right, lessThanOrEqualTo(360));

    final navRect = tester.getRect(find.text('π Bounties'));
    expect(navRect.left, greaterThanOrEqualTo(0));
    expect(navRect.right, lessThanOrEqualTo(360));

    // Closest open task is highlighted with the direct CTA.
    expect(find.text('Record & Earn'), findsOneWidget);
    final filmRow = tester.getRect(find.text('How to film'));
    final topTask = tester.getRect(find.text('Mile 4 Stadium · U17 Winger footage'));
    expect(filmRow.top, lessThan(topTask.top),
        reason: 'How to film stays a single row above the card list');

    // Scroll down to the operator explainer below the cards.
    await tester.drag(find.byType(ListView).first, const Offset(0, -900));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    expect(find.text('HOW OPERATOR BOUNTIES WORK'), findsOneWidget);
  });

  testWidgets('fulfilment flow fits 360x800 and keeps its sticky CTA visible',
      (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(tester.view.reset);
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final b = _bounties().first;
    await tester.pumpWidget(ProviderScope(
      overrides: [
        authProvider.overrideWith(_FixedAuth.new),
        streamBountiesProvider.overrideWith(_FixedBounties.new),
      ],
      child: MaterialApp(
        theme: RadarTheme.dark,
        home: BountyFulfillmentFlow(bounty: b),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull);

    expect(find.byType(RadarAtmosphere), findsOneWidget);
    final cta = find.byKey(const Key('bounty-primary-cta'));
    expect(cta, findsOneWidget);
    final rect = tester.getRect(cta);
    expect(rect.left, greaterThanOrEqualTo(0));
    expect(rect.right, lessThanOrEqualTo(360));
    expect(rect.bottom, lessThanOrEqualTo(800));
  });
}
