import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:the_radar/src/data/location_service.dart';
import 'package:the_radar/src/models/stream_bounty.dart';
import 'package:the_radar/src/ui/bounty_fulfillment_flow.dart';
import 'package:the_radar/src/ui/radar_theme.dart';

import 'helpers/mock_path_provider.dart';

/// The escrow workflow is the four steps from the spec, in order:
/// GPS Check-In -> Record -> Upload -> Request Payment. Each step unlocks
/// only after the one before it is done.
void main() {
  mockPathProviderForMapCache();
  tearDown(() => LocationService.overrideForTesting = null);

  StreamBounty pinnedBounty() => StreamBounty(
        id: 'b2',
        posterProfileId: 'poster',
        posterName: 'Poster',
        title: 'Pinned pitch job',
        brief: 'Film the match',
        areaName: 'Limbe — Middle Farms',
        venueName: 'Limbe Middle Farms Stadium',
        venueLatitude: 4.0175,
        venueLongitude: 9.2035,
        amountPi: 20,
        durationMinutes: 60,
        status: 'funded',
        createdAt: DateTime(2026, 10, 1),
      );

  StreamBounty bounty() => StreamBounty(
        id: 'b1',
        posterProfileId: 'poster',
        posterName: 'Poster',
        title: 'Saturday trial footage',
        brief: 'Film the match',
        areaName: 'Limbe — Omnisport Annex',
        amountPi: 20,
        durationMinutes: 60,
        status: 'open',
        createdAt: DateTime(2026, 10, 1),
      );

  Future<void> pumpFlow(WidgetTester tester, StreamBounty b) async {
    tester.view.physicalSize = const Size(412, 892);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        theme: RadarTheme.dark,
        home: BountyFulfillmentFlow(bounty: b),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('shows the four spec steps in order', (tester) async {
    await pumpFlow(tester, bounty());

    final titles = ['GPS Check-In', 'Record', 'Upload', 'Request Payment'];
    final rects = [
      for (final t in titles) tester.getRect(find.text(t.toUpperCase()).first)
    ];
    for (var i = 1; i < rects.length; i++) {
      expect(rects[i].left, greaterThan(rects[i - 1].left),
          reason: '${titles[i]} sits after ${titles[i - 1]} in the rail');
    }
  });

  testWidgets('a fresh gig starts on GPS Check-In with later steps locked',
      (tester) async {
    await pumpFlow(tester, bounty());

    expect(find.text('CONFIRM LOCATION'), findsOneWidget);

    // Jumping ahead to Request Payment is blocked: the rail only opens a step
    // once the one before it is done, so the payment step stays unreachable.
    await tester.tap(find.text('REQUEST PAYMENT').first);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Finish the first three steps'), findsNothing,
        reason: 'payment step does not open before steps 1-3 are done');
    expect(find.text('CONFIRM LOCATION'), findsOneWidget);
  });

  testWidgets('primary CTA advances from GPS check-in into the record step',
      (tester) async {
    LocationService.overrideForTesting =
        () async => (lat: 4.0176, lon: 9.2036);
    await pumpFlow(tester, pinnedBounty());

    expect(find.text('CONFIRM LOCATION'), findsOneWidget);
    final cta = find.byKey(const Key('bounty-primary-cta'));
    expect(cta, findsOneWidget);
    final ctaLabel = tester.widget<Text>(
      find.descendant(of: cta, matching: find.byType(Text)),
    );
    expect(ctaLabel.data, 'CHECK IN ON THE PITCH');

    await tester.tap(cta);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // The same always-reachable CTA now drives the record step, and the
    // file-picker fallback is available next to it.
    expect(cta, findsOneWidget);
    expect(tester.widget<Text>(
      find.descendant(of: cta, matching: find.byType(Text)),
    ).data, 'OPEN CAMERA');
    expect(find.byKey(const Key('bounty-secondary-cta')), findsOneWidget);
    expect(find.text('CHOOSE VIDEO FILE'), findsOneWidget);

    // Scroll the step list so the record panel is laid out and visible.
    await tester.drag(find.byType(ListView).first, const Offset(0, -600));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('CONFIRM LOCATION'), findsNothing);
    expect(find.text('RECORD OR STREAM VIDEO'), findsOneWidget);

    // Drain the snackbar timer before the test ends.
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 400));
  });

  testWidgets('outside the geofence the CTA shows distance and stays on check-in',
      (tester) async {
    LocationService.overrideForTesting =
        () async => (lat: 4.1527, lon: 9.2410);
    await pumpFlow(tester, pinnedBounty());

    await tester.tap(find.byKey(const Key('bounty-primary-cta')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.drag(find.byType(ListView).first, const Offset(0, -600));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('CONFIRM LOCATION'), findsOneWidget);
    expect(find.textContaining('m from the pitch'), findsWidgets);

    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 400));
  });
}
