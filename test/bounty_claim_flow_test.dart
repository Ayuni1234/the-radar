import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:the_radar/src/data/radar_repository.dart';
import 'package:the_radar/src/models/stream_bounty.dart';
import 'package:the_radar/src/state/auth_controller.dart';
import 'package:the_radar/src/state/radar_providers.dart';
import 'package:the_radar/src/ui/bounty_fulfillment_flow.dart';
import 'package:the_radar/src/ui/radar_theme.dart';

import 'helpers/mock_path_provider.dart';

class _SessionAuth extends AuthController {
  _SessionAuth(this.profileId);

  final String profileId;

  @override
  Future<AuthState> build() async => AuthSignedIn(RadarSession(
        piUid: 'uid-$profileId',
        username: 'operator',
        kycVerified: true,
        isDemo: false,
        profileId: profileId,
      ));
}

class _RecordingBounties extends StreamBountiesController {
  _RecordingBounties(this.items);

  final List<StreamBounty> items;
  int releaseCalls = 0;

  @override
  Future<List<StreamBounty>> build() async => items;

  @override
  Future<void> refresh() async {}

  @override
  Future<(bool, String)> releaseEscrow(String bountyId) async {
    releaseCalls++;
    return (true, "Escrow released — payout settled to the streamer's Pi wallet");
  }
}

class _FixedClaimBounties extends StreamBountiesController {
  _FixedClaimBounties(this.items, this.result);

  final List<StreamBounty> items;
  final ({bool ok, bool released, String message}) result;
  int claimCalls = 0;

  @override
  Future<List<StreamBounty>> build() async => items;

  @override
  Future<void> refresh() async {}

  @override
  Future<({bool ok, bool released, String message})> claimBounty(
    StreamBounty bounty,
  ) async {
    claimCalls++;
    return result;
  }
}

StreamBounty _bounty({
  String poster = 'poster-id',
  String? streamer = 'operator-id',
  String status = 'live',
  String? streamUrl = 'https://example.com/clip.webm',
  DateTime? releaseRequestedAt,
}) =>
    StreamBounty(
      id: 'b-claim',
      posterProfileId: poster,
      posterName: 'Scout Poster',
      title: 'Bounty claim test',
      brief: 'Film the match',
      areaName: 'Limbe — Omnisport Annex',
      amountPi: 20,
      durationMinutes: 60,
      status: status,
      streamerProfileId: streamer,
      streamerName: 'operator',
      streamUrl: streamUrl,
      releaseRequestedAt: releaseRequestedAt,
      createdAt: DateTime(2026, 10, 1),
    );

void main() {
  mockPathProviderForMapCache();

  setUp(() {
    RadarRepository.instance.debugBountiesLive = null;
    RadarRepository.instance.debugUpdateBounty = null;
  });

  tearDown(() {
    RadarRepository.instance.debugBountiesLive = null;
    RadarRepository.instance.debugUpdateBounty = null;
  });

  test('live operator requests release instead of calling release_bounty',
      () async {
    final b = _bounty();
    Map<String, Object?>? captured;
    RadarRepository.instance.debugBountiesLive = true;
    RadarRepository.instance.debugUpdateBounty = (id, patch) async {
      captured = patch;
      return true;
    };
    final notifier = _RecordingBounties([b]);
    final container = ProviderContainer(overrides: [
      authProvider.overrideWith(() => _SessionAuth('operator-id')),
      streamBountiesProvider.overrideWith(() => notifier),
    ]);
    addTearDown(container.dispose);
    await container.read(authProvider.future);
    await container.read(streamBountiesProvider.future);

    final res = await container
        .read(streamBountiesProvider.notifier)
        .claimBounty(b);

    expect(res.ok, isTrue);
    expect(res.released, isFalse);
    expect(res.message, contains('scout must approve'));
    expect(captured, isNotNull);
    expect(captured!.containsKey('release_requested_at'), isTrue,
        reason: 'the operator stamps a release request, not a release');
    expect((container.read(streamBountiesProvider.notifier) as _RecordingBounties)
        .releaseCalls, 0);
  });

  test('live poster still releases the escrow directly', () async {
    final b = _bounty(poster: 'poster-id', streamer: 'operator-id');
    Map<String, Object?>? captured;
    RadarRepository.instance.debugBountiesLive = true;
    RadarRepository.instance.debugUpdateBounty = (id, patch) async {
      captured = patch;
      return true;
    };
    final notifier = _RecordingBounties([b]);
    final container = ProviderContainer(overrides: [
      authProvider.overrideWith(() => _SessionAuth('poster-id')),
      streamBountiesProvider.overrideWith(() => notifier),
    ]);
    addTearDown(container.dispose);
    await container.read(authProvider.future);
    await container.read(streamBountiesProvider.future);

    final res = await container
        .read(streamBountiesProvider.notifier)
        .claimBounty(b);

    expect(res.ok, isTrue);
    expect(res.released, isTrue);
    expect(captured, isNull);
    expect((container.read(streamBountiesProvider.notifier) as _RecordingBounties)
        .releaseCalls, 1);
  });

  test('demo mode still releases immediately', () async {
    final b = _bounty();
    Map<String, Object?>? captured;
    RadarRepository.instance.debugBountiesLive = false;
    RadarRepository.instance.debugUpdateBounty = (id, patch) async {
      captured = patch;
      return true;
    };
    final notifier = _RecordingBounties([b]);
    final container = ProviderContainer(overrides: [
      authProvider.overrideWith(() => _SessionAuth('operator-id')),
      streamBountiesProvider.overrideWith(() => notifier),
    ]);
    addTearDown(container.dispose);
    await container.read(authProvider.future);
    await container.read(streamBountiesProvider.future);

    final res = await container
        .read(streamBountiesProvider.notifier)
        .claimBounty(b);

    expect(res.ok, isTrue);
    expect(res.released, isTrue);
    expect(res.message, contains('Escrow released'));
    expect(captured, isNull);
    expect((container.read(streamBountiesProvider.notifier) as _RecordingBounties)
        .releaseCalls, 1);
  });

  testWidgets('live operator claim shows waiting-for-scout status',
      (tester) async {
    RadarRepository.instance.debugBountiesLive = true;
    final b = _bounty();
    final notifier = _FixedClaimBounties(
      [b],
      (
        ok: true,
        released: false,
        message:
            'Release requested — the scout must approve it in the Review tab. Pi payout follows approval.',
      ),
    );
    tester.view.physicalSize = const Size(412, 2000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(ProviderScope(
      overrides: [
        authProvider.overrideWith(() => _SessionAuth('operator-id')),
        streamBountiesProvider.overrideWith(() => notifier),
      ],
      child: MaterialApp(
        theme: RadarTheme.dark,
        home: BountyFulfillmentFlow(bounty: b),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final cta = find.byKey(const Key('bounty-primary-cta'));
    expect(cta, findsOneWidget);
    expect(
      tester
          .widget<Text>(find.descendant(of: cta, matching: find.byType(Text)))
          .data,
      'REQUEST RELEASE',
    );

    await tester.tap(cta);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.textContaining('Release requested'), findsWidgets);
    expect(
      tester
          .widget<Text>(find.descendant(of: cta, matching: find.byType(Text)))
          .data,
      'OPEN THE REVIEW ROOM',
    );

    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 400));
  });

  testWidgets(
      'floating snackbar stays above the sticky CTA and claim stays tappable',
      (tester) async {
    RadarRepository.instance.debugBountiesLive = false;
    final b = _bounty();
    final notifier = _FixedClaimBounties(
      [b],
      (
        ok: true,
        released: true,
        message: "Escrow released — payout settled to the streamer's Pi wallet",
      ),
    );
    tester.view.physicalSize = const Size(412, 2000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(ProviderScope(
      overrides: [
        authProvider.overrideWith(() => _SessionAuth('operator-id')),
        streamBountiesProvider.overrideWith(() => notifier),
      ],
      child: MaterialApp(
        theme: RadarTheme.dark,
        home: BountyFulfillmentFlow(bounty: b),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final cta = find.byKey(const Key('bounty-primary-cta'));
    expect(cta, findsOneWidget);
    expect(
      tester
          .widget<Text>(find.descendant(of: cta, matching: find.byType(Text)))
          .data,
      'CLAIM BOUNTY',
    );

    // Simulate the upload toast that used to sit over the sticky CTA.
    final messenger = ScaffoldMessenger.of(
      tester.element(find.byType(BountyFulfillmentFlow)),
    );
    messenger.showSnackBar(const SnackBar(
      behavior: SnackBarBehavior.floating,
      content: Text('Upload complete — the scout can now watch the footage'),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final snack = find.byType(SnackBar);
    expect(snack, findsOneWidget);
    final snackRect = tester.getRect(snack);
    final ctaRect = tester.getRect(cta);
    expect(snackRect.bottom, lessThanOrEqualTo(ctaRect.top),
        reason: 'the floating snackbar must not cover the sticky CTA');

    // The claim button is tappable while the toast is still visible.
    await tester.tap(cta);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(notifier.claimCalls, 1);
    expect(find.textContaining('Escrow released'), findsWidgets);

    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 400));
  });
}
