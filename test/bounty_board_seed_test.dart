import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:the_radar/src/data/location_service.dart';
import 'package:the_radar/src/models/stream_bounty.dart';
import 'package:the_radar/src/state/auth_controller.dart';
import 'package:the_radar/src/state/radar_providers.dart';
import 'package:the_radar/src/ui/bounty_board_screen.dart';
import 'package:the_radar/src/ui/bounty_fulfillment_flow.dart';
import 'package:the_radar/src/ui/radar_theme.dart';

import 'helpers/mock_path_provider.dart';

/// Mirrors the qa_bounty_board seed batch plus the existing accepted
/// "Ayuni • Limbe" bounty, so the board's GPS sort, status badges and
/// tap-through flow are checked without a live backend.
List<StreamBounty> _seedBounties() => <StreamBounty>[
      StreamBounty(
        id: '7736aa22-ee4a-4698-a56d-8487f3f84c02',
        posterProfileId: 'p-ayuni',
        posterName: 'Ayuni',
        title: '90 mins',
        brief: 'Existing claimed bounty.',
        areaName: 'Limbe',
        latitude: 4.0227,
        longitude: 9.1992,
        amountPi: 5,
        durationMinutes: 90,
        kickoffAt: DateTime.now().add(const Duration(hours: 20)),
        status: 'accepted',
        streamerName: 'Ayuni',
        createdAt: DateTime.now().subtract(const Duration(hours: 2)),
      ),
      StreamBounty(
        id: '7a000001-0000-4000-8000-000000000001',
        posterProfileId: 'p-ayuni',
        posterName: 'Ngwa Delphine',
        title: 'Buea derby — pitch-side stream of #10',
        brief: 'Stream the full Buea derby.',
        areaName: 'Buea — Molyko',
        venueName: 'Buea Municipal Stadium, pitch 1',
        latitude: 4.1527,
        longitude: 9.2410,
        venueLatitude: 4.1560,
        venueLongitude: 9.2380,
        amountPi: 25,
        durationMinutes: 90,
        kickoffAt: DateTime.now().add(const Duration(days: 2, hours: 4)),
        status: 'funded',
        maxSubmissions: 3,
        createdAt: DateTime.now().subtract(const Duration(hours: 5)),
      ),
      StreamBounty(
        id: '7a000002-0000-4000-8000-000000000002',
        posterProfileId: 'p-ayuni',
        posterName: 'Fon Alfred',
        title: 'Limbe youth cup — 60 min match tape',
        brief: 'Need a clean 60-minute capture.',
        areaName: 'Limbe — Middle Farms',
        venueName: 'Limbe Middle Farms Stadium',
        latitude: 4.0227,
        longitude: 9.1992,
        venueLatitude: 4.0175,
        venueLongitude: 9.2035,
        amountPi: 18,
        durationMinutes: 60,
        kickoffAt: DateTime.now().add(const Duration(days: 1, hours: 6)),
        status: 'funded',
        maxSubmissions: 3,
        createdAt: DateTime.now().subtract(const Duration(hours: 4)),
      ),
      StreamBounty(
        id: '7a000003-0000-4000-8000-000000000003',
        posterProfileId: 'p-ayuni',
        posterName: 'Ewane Grace',
        title: 'Tiko league fixture — tactical camera',
        brief: 'Accepted by a local operator.',
        areaName: 'Tiko — Town Green',
        venueName: 'Tiko Town Green, centre pitch',
        latitude: 4.0786,
        longitude: 9.3600,
        venueLatitude: 4.0760,
        venueLongitude: 9.3570,
        amountPi: 32,
        durationMinutes: 75,
        kickoffAt: DateTime.now().add(const Duration(days: 1, hours: 9)),
        status: 'accepted',
        streamerName: 'Ewane Grace',
        jerseyColor: 'Yellow',
        jerseyNumber: '8',
        matchPeriod: 'Second half',
        maxSubmissions: 3,
        submissionCount: 1,
        createdAt: DateTime.now().subtract(const Duration(hours: 6)),
      ),
      StreamBounty(
        id: '7a000004-0000-4000-8000-000000000004',
        posterProfileId: 'p-ayuni',
        posterName: 'Mballa Jean-Pierre',
        title: 'Douala U19 showcase — two camera slots filled',
        brief: 'Both camera slots are filled.',
        areaName: 'Douala — Bepanda',
        venueName: 'Stade Bepanda, annex pitch',
        latitude: 4.0511,
        longitude: 9.7679,
        venueLatitude: 4.0570,
        venueLongitude: 9.7560,
        amountPi: 45,
        durationMinutes: 90,
        kickoffAt: DateTime.now().add(const Duration(days: 3, hours: 2)),
        status: 'funded',
        maxSubmissions: 2,
        submissionCount: 2,
        createdAt: DateTime.now().subtract(const Duration(hours: 7)),
      ),
      StreamBounty(
        id: '7a000005-0000-4000-8000-000000000005',
        posterProfileId: 'p-ayuni',
        posterName: 'Ashu Collins',
        title: 'Kumba regional final — full 120 min broadcast',
        brief: 'The single camera slot is taken for now.',
        areaName: 'Kumba — Fiango',
        venueName: 'Kumba Municipal Stadium',
        latitude: 4.6363,
        longitude: 9.4390,
        venueLatitude: 4.6400,
        venueLongitude: 9.4380,
        amountPi: 55,
        durationMinutes: 120,
        kickoffAt: DateTime.now().add(const Duration(days: 4, hours: 3)),
        status: 'funded',
        maxSubmissions: 1,
        submissionCount: 1,
        createdAt: DateTime.now().subtract(const Duration(hours: 8)),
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
  Future<List<StreamBounty>> build() async => _seedBounties();

  @override
  Future<void> refresh() async {}

  @override
  Future<bool> acceptBounty(String bountyId) async => true;
}

void main() {
  mockPathProviderForMapCache();

  tearDown(() => LocationService.overrideForTesting = null);

  testWidgets(
    'OPEN BOUNTIES sorts the QA seed closest-first from Limbe GPS and '
    'taps a Most needed card without colliding with the claimed task',
    (tester) async {
      LocationService.overrideForTesting =
          () async => (lat: 4.0227, lon: 9.1992);

      // Tall surface so every card in the sorted list is laid out at once.
      tester.view.physicalSize = const Size(412, 2600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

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
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('OPEN BOUNTIES'), findsOneWidget);

      // Closest-first: Limbe (0.0 km), Limbe youth cup, Buea, Tiko, Douala,
      // Kumba. The card titles must appear in that vertical order.
      final titles = <String>[
        '90 mins',
        'Limbe youth cup — 60 min match tape',
        'Buea derby — pitch-side stream of #10',
        'Tiko league fixture — tactical camera',
        'Douala U19 showcase — two camera slots filled',
        'Kumba regional final — full 120 min broadcast',
      ];
      final tops = <double>[];
      for (final t in titles) {
        final f = find.text(t);
        expect(f, findsOneWidget, reason: '$t is on the board');
        tops.add(tester.getRect(f).top);
      }
      for (var i = 1; i < tops.length; i++) {
        expect(tops[i], greaterThan(tops[i - 1]),
            reason: '${titles[i]} sits below ${titles[i - 1]}');
      }
      expect(find.text('0.0 km away'), findsOneWidget);

      // Status mix: 2 Most needed, 2 Claimed (Ayuni + Tiko), 2 Full.
      expect(find.text('Most needed'), findsNWidgets(2));
      expect(find.text('Claimed'), findsNWidgets(2));
      // Full cards show the badge plus the muted action label.
      expect(find.text('Full for now'), findsNWidgets(4));

      // Full cards are visually muted with Opacity 0.68.
      final muted = tester
          .widgetList<Opacity>(find.byType(Opacity))
          .where((o) => o.opacity == 0.68)
          .length;
      expect(muted, 2);

      // Tapping a Most needed card opens its own detail flow.
      final mostNeeded = find.text('Limbe youth cup — 60 min match tape');
      await tester.tap(mostNeeded);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      final flow = find.byType(BountyFulfillmentFlow);
      expect(flow, findsOneWidget);
      expect(
        find.descendant(
          of: flow,
          matching: find.text('Limbe youth cup — 60 min match tape'),
        ),
        findsWidgets,
      );
      expect(
        find.descendant(
          of: flow,
          matching: find.textContaining('Limbe Middle Farms Stadium'),
        ),
        findsWidgets,
      );
      expect(
        find.descendant(of: flow, matching: find.textContaining('90 mins')),
        findsNothing,
        reason: 'the claimed Ayuni task is not opened by mistake',
      );
    },
  );
}
