import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:the_radar/src/data/camera_lens.dart';
import 'package:the_radar/src/data/camera_recorder.dart';
import 'package:the_radar/src/data/location_service.dart';
import 'package:the_radar/src/models/stream_bounty.dart';
import 'package:the_radar/src/ui/bounty_fulfillment_flow.dart';
import 'package:the_radar/src/ui/radar_theme.dart';

import 'helpers/mock_path_provider.dart';

CameraDescription _cam(String name, CameraLensDirection dir) => CameraDescription(
      name: name,
      lensDirection: dir,
      sensorOrientation: 0,
    );

class _FakeCameraRecorder implements CameraRecorder {
  CameraFacing _facing = CameraFacing.back;
  int flipCalls = 0;
  bool opened = false;
  bool disposed = false;
  bool canFlipDevices = true;

  @override
  Future<void> openPreview() async {
    opened = true;
  }

  @override
  Future<void> startRecording() async {}

  @override
  Future<CameraRecording?> stopRecording() async => null;

  @override
  Widget buildPreview() => const ColoredBox(color: Colors.black);

  @override
  bool get canFlip => canFlipDevices;

  @override
  CameraFacing get facing => _facing;

  @override
  Future<void> flipCamera() async {
    flipCalls++;
    _facing =
        _facing == CameraFacing.back ? CameraFacing.front : CameraFacing.back;
  }

  @override
  Future<void> dispose() async {
    disposed = true;
  }
}

void main() {
  mockPathProviderForMapCache();
  tearDown(() {
    cameraRecorderFactoryForTesting = null;
    LocationService.overrideForTesting = null;
  });

  group('camera lens selection', () {
    test('picks the rear camera first even when the front is listed first',
        () {
      final front = _cam('front', CameraLensDirection.front);
      final back = _cam('back', CameraLensDirection.back);

      expect(pickDefaultCamera([front, back]), same(back));
      expect(pickDefaultCamera([back, front]), same(back));
    });

    test('falls back to cameras.first only when no rear camera exists', () {
      final front = _cam('front', CameraLensDirection.front);
      final external = _cam('external', CameraLensDirection.external);

      expect(pickDefaultCamera([front, external]), same(front));
      expect(pickDefaultCamera([external]), same(external));
    });

    test('flip picks the opposite lens and returns null with one camera', () {
      final back = _cam('back', CameraLensDirection.back);
      final front = _cam('front', CameraLensDirection.front);

      expect(pickFlipCamera([back, front], back), same(front));
      expect(pickFlipCamera([back, front], front), same(back));
      expect(pickFlipCamera([back], back), isNull);
    });
  });

  testWidgets(
      'viewfinder opens full screen on the rear camera and flip toggles front/back',
      (tester) async {
    final fake = _FakeCameraRecorder();
    cameraRecorderFactoryForTesting = () => fake;
    LocationService.overrideForTesting = () async => (lat: 4.0176, lon: 9.2036);

    tester.view.physicalSize = const Size(412, 892);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final bounty = StreamBounty(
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

    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        theme: RadarTheme.dark,
        home: BountyFulfillmentFlow(bounty: bounty),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // GPS check-in moves to the record step.
    final cta = find.byKey(const Key('bounty-primary-cta'));
    await tester.tap(cta);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // Open the camera: the full-screen viewfinder replaces the inline card.
    await tester.tap(cta);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(fake.opened, isTrue);
    expect(find.byKey(const Key('viewfinder-facing')), findsOneWidget);
    expect(find.text('REAR CAMERA'), findsOneWidget);
    expect(find.byKey(const Key('viewfinder-record')), findsOneWidget);
    expect(find.byKey(const Key('viewfinder-exit')), findsOneWidget);
    expect(find.byKey(const Key('viewfinder-choose-file')), findsOneWidget);
    expect(find.text('Choose video file'), findsOneWidget);
    expect(fake.facing, CameraFacing.back);

    // The exit button sits at the top of the viewport: the overlay covers the
    // whole screen, not the old inline 16:10 card.
    final exitRect =
        tester.getRect(find.byKey(const Key('viewfinder-exit')));
    expect(exitRect.top, lessThan(60));
    final recordRect =
        tester.getRect(find.byKey(const Key('viewfinder-record')));
    expect(recordRect.bottom, greaterThan(700));

    // Flip to front, then back again.
    await tester.tap(find.byKey(const Key('viewfinder-flip')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(fake.flipCalls, 1);
    expect(fake.facing, CameraFacing.front);
    expect(find.text('FRONT CAMERA'), findsOneWidget);

    await tester.tap(find.byKey(const Key('viewfinder-flip')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(fake.flipCalls, 2);
    expect(fake.facing, CameraFacing.back);
    expect(find.text('REAR CAMERA'), findsOneWidget);

    // Exit closes the viewfinder and releases the camera.
    await tester.tap(find.byKey(const Key('viewfinder-exit')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const Key('viewfinder-facing')), findsNothing);
    expect(fake.disposed, isTrue);

    // Drain the snackbar timer before the test ends.
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 400));
  });
}
