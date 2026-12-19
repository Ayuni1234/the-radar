import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:intl/intl.dart';

import '../data/camera_recorder.dart';
import '../data/location_service.dart';
import '../data/media_upload_service.dart';
import '../data/radar_repository.dart';
import '../models/stream_bounty.dart';
import '../pi/pi_service.dart' show PiPaymentPhase;
import '../state/auth_controller.dart';
import '../state/radar_providers.dart';
import '../supabase/supabase_config.dart';
import 'design/radar_design.dart';
import 'design/radar_glow.dart';
import 'radar_theme.dart';
import 'review_room_screen.dart';

/// Bounty Fulfillment — the four-step escrow workflow, exactly as the bounty
/// cards and the design spec define it:
///
/// 1. **GPS Check-In**   — geofenced confirmation on the pitch.
/// 2. **Record**         — camera HUD, timestamp/GPS metadata tagged.
/// 3. **Upload**         — footage synced, preview generated for the scout.
/// 4. **Request Payment**— escrow release request; the scout approves from the
///                         Review tab and Pi lands in the operator wallet.
///
/// Steps are strictly sequential: each gate unlocks only once the previous
/// one is recorded, and re-opening a part-finished gig restores its progress.
class BountyFulfillmentFlow extends ConsumerStatefulWidget {
  const BountyFulfillmentFlow({
    super.key,
    required this.bounty,
    this.onOpenReview,
  });

  final StreamBounty bounty;

  /// Opens the Review room. When null, the flow pushes the Review room on
  /// its own route.
  final VoidCallback? onOpenReview;

  @override
  ConsumerState<BountyFulfillmentFlow> createState() =>
      _BountyFulfillmentFlowState();
}

class _BountyFulfillmentFlowState extends ConsumerState<BountyFulfillmentFlow> {
  static const _titles = [
    'GPS Check-In',
    'Record',
    'Upload',
    'Request Payment',
  ];
  static const _subtitles = [
    'Geofenced pitch lock',
    'Record or stream',
    'Upload clip',
    'Escrow payout in Pi',
  ];
  static const _icons = [
    Icons.my_location,
    Icons.videocam_outlined,
    Icons.cloud_upload_outlined,
    Icons.account_balance_wallet_outlined,
  ];

  /// Maximum distance from the pinned pitch that still counts as on the pitch.
  static const _geofenceMeters = 150.0;

  final Set<int> _done = {};
  final GlobalKey<_UploadStepState> _uploadKey = GlobalKey<_UploadStepState>();
  int _active = 1;
  bool _locating = false;
  bool _busy = false;
  bool _uploading = false;
  double _uploadProgress = 0;
  Timer? _ticker;
  Timer? _progressTimer;
  int _seconds = 0;
  String? _gpsFeedback;

  // Real camera recording state (web getUserMedia + MediaRecorder).
  CameraRecorder? _camera;
  bool _cameraBusy = false;
  bool _viewfinderOpen = false;
  String? _cameraError;
  bool _recording = false;
  CameraRecording? _clip;
  String? _uploadedUrl;
  bool _released = false;
  bool _releaseRequested = false;
  String? _releaseMessage;

  StreamBounty get b => widget.bounty;

  /// Live operator claiming someone else's bounty: request release instead
  /// of calling the poster-only release RPC.
  bool get _isLiveOperator {
    if (!RadarRepository.instance.bountiesLive) return false;
    final profileId = ref.watch(sessionProvider)?.profileId;
    return profileId != null && profileId != b.posterProfileId;
  }

  @override
  void initState() {
    super.initState();
    if (b.streamUrl != null) {
      _done
        ..add(1)
        ..add(2)
        ..add(3);
    }
    if (b.hasRequestedRelease) {
      _done.add(4);
      _releaseRequested = true;
    }
    if (b.status == 'completed') {
      _done.add(4);
      _releaseRequested = false;
      _released = true;
    }
    _active = _done.isEmpty ? 1 : (_done.reduce((a, b) => a > b ? a : b) + 1);
    if (_active > 4) _active = 4;
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _progressTimer?.cancel();
    final cam = _camera;
    _camera = null;
    unawaited(cam?.dispose());
    super.dispose();
  }

  bool get _allDone => _done.containsAll(const [1, 2, 3]);

  @override
  Widget build(BuildContext context) {
    final flow = ref.watch(paymentFlowProvider);
    final escrowed = flow.phase != PiPaymentPhase.idle;

    final scaffold = Scaffold(
      backgroundColor: RadarTheme.ink,
      bottomNavigationBar: _ActionBar(
        action: _primaryAction(),
        gateReason: _gateReason(),
        secondaryLabel:
            (_active == 2 && !_done.contains(2) && !_recording)
                ? 'Choose video file'
                : null,
        secondaryIcon: Icons.folder_open,
        onSecondary: _cameraBusy ? null : _pickClip,
      ),
      body: RadarAtmosphere(
        child: Column(
        children: [
          _HudHeader(bounty: b, onBack: () => Navigator.of(context).maybePop()),
          _StepRail(
            titles: _titles,
            subtitles: _subtitles,
            icons: _icons,
            done: _done,
            active: _active,
            onTap: (i) {
              if (i == 1 || _done.contains(i - 1)) {
                setState(() => _active = i);
              }
            },
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
              children: [
                _BountyDetailCard(bounty: b),
                const SizedBox(height: 12),
                const HowToFilmPanel(initiallyExpanded: true),
                const SizedBox(height: 12),
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 220),
                  child: switch (_active) {
                    1 => _GpsStep(
                        key: const ValueKey('gps'),
                        bounty: b,
                        done: _done.contains(1),
                        feedback: _gpsFeedback,
                      ),
                    2 => _RecordStep(
                        key: const ValueKey('record'),
                        done: _done.contains(2),
                        seconds: _seconds,
                        recording: _recording,
                        cameraBusy: _cameraBusy,
                        cameraError: _cameraError,
                        clip: _clip,
                        onReset: _resetClip,
                      ),
                    3 => _UploadStep(
                        key: _uploadKey,
                        bounty: b,
                        done: _done.contains(3),
                        uploading: _uploading,
                        progress: _uploadProgress,
                        recording: _clip,
                        onUpload: _upload,
                        onChanged: _onUploadFormChanged,
                      ),
                    _ => _PaymentStep(
                        key: const ValueKey('pay'),
                        bounty: b,
                        escrowed: escrowed,
                        paid: _done.contains(4),
                        released: _released,
                        requested: _releaseRequested,
                        statusMessage: _releaseMessage,
                        ready: _allDone,
                        busy: _busy,
                        onRequest: _requestPayment,
                        onReview: () =>
                            widget.onOpenReview ?? _openReviewRoom(),
                      ),
                  },
                ),
                const SizedBox(height: 16),
                _EscrowFooter(bounty: b),
              ],
            ),
          ),
        ],
      ),
      ),
    );

    final cam = _camera;
    if (!_viewfinderOpen || cam == null) return scaffold;
    return Stack(
      children: [
        scaffold,
        Positioned.fill(
          child: _CameraViewfinder(
            preview: cam.buildPreview(),
            recording: _recording,
            seconds: _seconds,
            busy: _cameraBusy,
            facing: cam.facing,
            canFlip: cam.canFlip,
            error: _cameraError,
            onExit: _exitViewfinder,
            onFlip: _flipCamera,
            onToggle: _toggleRecording,
            onChooseFile: _chooseFileFromViewfinder,
          ),
        ),
      ],
    );
  }

  void _onUploadFormChanged() {
    if (mounted) setState(() {});
  }

  /// Always-available bottom CTA: it either performs the current step or
  /// explains why the step is still gated. It is never a silent no-op.
  ({String label, IconData icon, VoidCallback? onPressed}) _primaryAction() {
    switch (_active) {
      case 1:
        if (_done.contains(1)) {
          return (
            label: 'Continue to recording',
            icon: Icons.videocam_outlined,
            onPressed: () => setState(() => _active = 2),
          );
        }
        if (_locating) {
          return (
            label: 'Locating…',
            icon: Icons.my_location,
            onPressed: null,
          );
        }
        if (b.venueLatitude == null || b.venueLongitude == null) {
          return (
            label: 'Continue to recording',
            icon: Icons.videocam_outlined,
            onPressed: () => setState(() {
              _done.add(1);
              _active = 2;
            }),
          );
        }
        return (
          label: 'Check in on the pitch',
          icon: Icons.my_location,
          onPressed: _confirmGps,
        );
      case 2:
        if (_done.contains(2)) {
          return (
            label: 'Continue to upload',
            icon: Icons.cloud_upload_outlined,
            onPressed: () => setState(() => _active = 3),
          );
        }
        if (_cameraBusy) {
          return (
            label: 'Preparing…',
            icon: Icons.hourglass_empty,
            onPressed: null,
          );
        }
        if (_clip != null) {
          return (
            label: 'Finish recording',
            icon: Icons.stop_circle_outlined,
            onPressed: _finishRecording,
          );
        }
        if (_recording) {
          return (
            label: 'Stop recording',
            icon: Icons.stop,
            onPressed: _toggleRecording,
          );
        }
        if (_camera != null) {
          return (
            label: 'Start recording',
            icon: Icons.fiber_manual_record,
            onPressed: _toggleRecording,
          );
        }
        return (
          label: 'Open camera',
          icon: Icons.videocam,
          onPressed: _openCamera,
        );
      case 3:
        if (_done.contains(3)) {
          return (
            label: 'Continue to claim bounty',
            icon: Icons.account_balance_wallet_outlined,
            onPressed: () => setState(() => _active = 4),
          );
        }
        if (_uploading) {
          return (
            label: 'Uploading ${(_uploadProgress * 100).round()}%',
            icon: Icons.sync,
            onPressed: null,
          );
        }
        final form = _uploadKey.currentState;
        final ready = _clip != null && (form?.formComplete ?? false);
        return (
          label: 'Confirm & upload to Pi storage',
          icon: Icons.cloud_upload_outlined,
          onPressed: ready ? () => form?.submitUpload() : null,
        );
      default:
        if (_done.contains(4)) {
          return (
            label: 'Open the review room',
            icon: Icons.verified_outlined,
            onPressed: () => widget.onOpenReview ?? _openReviewRoom(),
          );
        }
        if (_busy) {
          return (
            label: _isLiveOperator ? 'Requesting release…' : 'Claiming…',
            icon: Icons.hourglass_empty,
            onPressed: null,
          );
        }
        return (
          label: _isLiveOperator ? 'Request release' : 'Claim bounty',
          icon: _isLiveOperator ? Icons.outbox_outlined : Icons.payment,
          onPressed: _allDone ? _requestPayment : null,
        );
    }
  }

  /// Concise reason shown right above the CTA when the current step is gated.
  String? _gateReason() {
    switch (_active) {
      case 1:
        if (!_done.contains(1) &&
            !_locating &&
            (b.venueLatitude == null || b.venueLongitude == null)) {
          return 'The poster has not pinned the pitch — GPS check-in is skipped.';
        }
        return null;
      case 2:
        if (_done.contains(2) ||
            _recording ||
            _clip != null ||
            _camera != null ||
            _cameraBusy) {
          return null;
        }
        if (_cameraError != null) {
          return 'Camera unavailable — choose a video file instead.';
        }
        return null;
      case 3:
        if (_done.contains(3) || _uploading) return null;
        if (_clip == null) {
          return 'Record a clip or choose a video file first.';
        }
        final form = _uploadKey.currentState;
        if (form == null) {
          return 'Confirm the capture details below before uploading.';
        }
        return form.missingReason;
      default:
        if (_done.contains(4)) {
          if (_releaseRequested && !_released) {
            return 'Release requested — waiting for the scout to approve in the Review tab.';
          }
          return null;
        }
        if (_allDone) return null;
        return 'Finish GPS check-in, recording and upload first.';
    }
  }

  void _openReviewRoom() {
    Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
      builder: (_) => const ReviewRoomScreen(),
    ));
  }

  // ------------------------------------------------------------- step actions

  Future<void> _confirmGps() async {
    final venueLat = b.venueLatitude;
    final venueLon = b.venueLongitude;
    if (venueLat == null || venueLon == null) {
      setState(() => _gpsFeedback =
          'The poster has not pinned the pitch yet — GPS check-in is unavailable.');
      return;
    }
    setState(() {
      _locating = true;
      _gpsFeedback = null;
    });
    try {
      final here = await LocationService.instance.getCurrent();
      final meters = Geolocator.distanceBetween(
        here.lat,
        here.lon,
        venueLat,
        venueLon,
      );
      if (!mounted) return;
      if (meters > _geofenceMeters) {
        final message =
            'You are ${meters.round()} m from the pitch — move within ${_geofenceMeters.round()} m to check in.';
        setState(() => _gpsFeedback = message);
        _toast(message);
        return;
      }
      setState(() {
        _gpsFeedback = null;
        _done.add(1);
        _active = 2;
      });
      _toast('GPS verified — you are on ${b.venueName ?? b.areaName}');
    } on LocationException catch (e) {
      if (mounted) {
        setState(() => _gpsFeedback = e.reason);
        _toast(e.reason);
      }
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Future<void> _openCamera() async {
    if (_cameraBusy || _camera != null || _done.contains(2)) return;
    setState(() {
      _cameraBusy = true;
      _cameraError = null;
    });
    final cam = createCameraRecorder();
    try {
      await cam.openPreview();
      if (!mounted) {
        await cam.dispose();
        return;
      }
      setState(() {
        _camera = cam;
        _cameraBusy = false;
        _viewfinderOpen = true;
      });
    } on CameraException catch (e) {
      await cam.dispose();
      if (!mounted) return;
      setState(() {
        _cameraBusy = false;
        _cameraError = e.reason;
      });
    } catch (_) {
      await cam.dispose();
      if (!mounted) return;
      setState(() {
        _cameraBusy = false;
        _cameraError =
            'Could not start the camera — choose a video file instead.';
      });
    }
  }

  Future<void> _flipCamera() async {
    final cam = _camera;
    if (cam == null || _cameraBusy || _recording) return;
    setState(() {
      _cameraBusy = true;
      _cameraError = null;
    });
    try {
      await cam.flipCamera();
      if (!mounted) return;
      setState(() => _cameraBusy = false);
    } on CameraException catch (e) {
      if (!mounted) return;
      setState(() {
        _cameraBusy = false;
        _cameraError = e.reason;
      });
      _toast(e.reason);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _cameraBusy = false;
        _cameraError = 'Could not flip the camera — try again.';
      });
      _toast('Could not flip the camera — try again.');
    }
  }

  Future<void> _exitViewfinder() async {
    if (_cameraBusy) return;
    _ticker?.cancel();
    _ticker = null;
    final wasRecording = _recording;
    final cam = _camera;
    _camera = null;
    setState(() {
      _viewfinderOpen = false;
      _recording = false;
      _seconds = 0;
    });
    if (cam == null) return;
    if (wasRecording) {
      try {
        await cam.stopRecording();
      } catch (_) {}
    }
    await cam.dispose();
  }

  Future<void> _chooseFileFromViewfinder() async {
    if (_cameraBusy) return;
    _ticker?.cancel();
    _ticker = null;
    final cam = _camera;
    if (_recording) {
      setState(() => _recording = false);
      if (cam != null) {
        try {
          await cam.stopRecording();
        } catch (_) {}
      }
    }
    setState(() => _viewfinderOpen = false);
    await _pickClip();
  }

  Future<void> _pickClip() async {
    if (_cameraBusy || _done.contains(2) || _recording) return;
    setState(() {
      _cameraBusy = true;
      _cameraError = null;
    });
    try {
      final picked = await MediaUploadService.instance
          .pick(video: true, allowOffline: true);
      if (!mounted) return;
      if (picked == null) {
        setState(() {
          _cameraBusy = false;
          if (_camera != null) _viewfinderOpen = true;
        });
        return;
      }
      final ext = (picked.file.extension ?? 'mp4').toLowerCase();
      final clip = CameraRecording(
        bytes: picked.bytes,
        mimeType: _mimeForExtension(ext),
        extension: ext,
        durationSeconds: picked.durationSeconds ?? 1,
        posterBytes: picked.previewBytes,
      );
      final cam = _camera;
      _camera = null;
      await cam?.dispose();
      if (!mounted) return;
      setState(() {
        _cameraBusy = false;
        _viewfinderOpen = false;
        _recording = false;
        _seconds = clip.durationSeconds;
        _clip = clip;
        _done.add(2);
        _active = 3;
      });
      _toast('Tape locked — ${_clock(clip.durationSeconds)} of footage');
    } on MediaUploadException catch (e) {
      if (!mounted) return;
      setState(() {
        _cameraBusy = false;
        _cameraError = e.reason;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _cameraBusy = false;
        _cameraError = 'Could not prepare that video — try another file.';
      });
    }
  }

  Future<void> _toggleRecording() async {
    if (_done.contains(2) || _cameraBusy) return;
    final cam = _camera;
    if (cam == null) {
      await _openCamera();
      return;
    }
    if (!_recording) {
      setState(() {
        _clip = null;
        _uploadedUrl = null;
        _cameraError = null;
        _seconds = 0;
      });
      try {
        await cam.startRecording();
      } on CameraException catch (e) {
        if (mounted) setState(() => _cameraError = e.reason);
        return;
      } catch (_) {
        if (mounted) {
          setState(
              () => _cameraError = 'Recording could not start — try again.');
        }
        return;
      }
      if (!mounted) return;
      setState(() {
        _recording = true;
        _ticker?.cancel();
        _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
          if (!mounted) return;
          setState(() => _seconds++);
          if (_seconds >= maxVideoDuration.inSeconds) {
            unawaited(_stopRecording());
          }
        });
      });
    } else {
      await _stopRecording();
    }
  }

  Future<void> _stopRecording() async {
    if (!_recording) return;
    final cam = _camera;
    _ticker?.cancel();
    _ticker = null;
    setState(() => _recording = false);
    if (cam == null) return;
    try {
      final clip = await cam.stopRecording();
      if (!mounted) return;
      if (clip == null || clip.bytes.isEmpty) {
        _toast('No video was captured — try recording again.');
        return;
      }
      _camera = null;
      await cam.dispose();
      if (!mounted) return;
      setState(() {
        _viewfinderOpen = false;
        _clip = clip;
        _seconds = clip.durationSeconds;
      });
      _toast('Clip recorded — ${_clock(clip.durationSeconds)}');
    } on CameraException catch (e) {
      if (mounted) _toast(e.reason);
    } catch (_) {
      if (mounted) _toast('Recording could not be saved — try again.');
    }
  }

  void _resetClip() {
    if (_recording) return;
    setState(() {
      _clip = null;
      _uploadedUrl = null;
      _seconds = 0;
      _cameraError = null;
    });
  }

  void _finishRecording() {
    if (_done.contains(2)) return;
    final clip = _clip;
    if (clip == null) {
      _toast('Record a clip first, or choose a video file.');
      return;
    }
    if (clip.durationSeconds < 5) {
      _toast('Record at least 5 seconds before finishing.');
      return;
    }
    _ticker?.cancel();
    _ticker = null;
    final cam = _camera;
    _camera = null;
    unawaited(cam?.dispose());
    setState(() {
      _recording = false;
      _seconds = clip.durationSeconds;
      _done.add(2);
      _active = 3;
    });
    _toast(
        'Tape locked — ${_clock(clip.durationSeconds)} of footage ready to upload');
  }

  Future<void> _upload(
    String jerseyColor,
    String jerseyNumber,
    String matchPeriod,
  ) async {
    if (_uploading || _done.contains(3)) return;
    final clip = _clip;
    if (clip == null) {
      _toast('Record a clip before uploading.');
      return;
    }
    if (jerseyColor.trim().isEmpty ||
        jerseyNumber.trim().isEmpty ||
        matchPeriod.trim().isEmpty) {
      _toast('Confirm jersey color/number and match period before upload.');
      return;
    }
    setState(() {
      _uploading = true;
      _uploadProgress = 0.05;
    });
    _progressTimer?.cancel();
    _progressTimer = Timer.periodic(const Duration(milliseconds: 300), (_) {
      if (!mounted) return;
      setState(() {
        _uploadProgress = (_uploadProgress + 0.06).clamp(0.05, 0.9);
      });
    });
    try {
      var url = _uploadedUrl;
      if (url == null) {
        // Demo sessions have no Supabase auth session — keep the clip on a
        // local object URL instead of attempting an authenticated upload.
        final liveUpload = SupabaseConfig.available &&
            SupabaseConfig.auth.currentSession != null;
        if (liveUpload) {
          final ext = clip.extension.isEmpty ? 'webm' : clip.extension;
          final safeId = b.id.replaceAll(RegExp(r'[^A-Za-z0-9]'), '');
          final picked = PickedMedia(
            file: PlatformFile(
              name: 'bounty-$safeId-'
                  '${DateTime.now().millisecondsSinceEpoch}.$ext',
              size: clip.bytes.length,
              bytes: clip.bytes,
            ),
            bytes: clip.bytes,
            isVideo: true,
            durationSeconds: clip.durationSeconds,
            previewBytes: clip.posterBytes,
          );
          final res = await MediaUploadService.instance.upload(picked);
          url = res.publicUrl;
        } else {
          url = createLocalVideoUrl(clip.bytes, clip.mimeType);
          if (url.isEmpty) {
            throw MediaUploadException(
              'Local playback is not available on this platform.',
            );
          }
        }
        _uploadedUrl = url;
      }
      final ok = await ref
          .read(streamBountiesProvider.notifier)
          .goLive(
            b.id,
            url,
            jerseyColor: jerseyColor,
            jerseyNumber: jerseyNumber,
            matchPeriod: matchPeriod,
          );
      if (!ok) {
        throw Exception('bounty status update failed');
      }
      if (!mounted) return;
      _progressTimer?.cancel();
      _progressTimer = null;
      setState(() {
        _uploading = false;
        _uploadProgress = 1;
        _done.add(3);
        _active = 4;
      });
      _toast('Upload complete — the scout can now watch the footage');
    } on MediaUploadException catch (e) {
      if (!mounted) return;
      _progressTimer?.cancel();
      _progressTimer = null;
      setState(() {
        _uploading = false;
        _uploadProgress = 0;
      });
      _toast(e.reason);
    } catch (_) {
      if (!mounted) return;
      _progressTimer?.cancel();
      _progressTimer = null;
      setState(() {
        _uploading = false;
        _uploadProgress = 0;
      });
      _toast('Upload failed — check your connection and try again.');
    }
  }

  Future<void> _requestPayment() async {
    if (!_allDone || _busy || _done.contains(4)) return;
    setState(() => _busy = true);
    final res =
        await ref.read(streamBountiesProvider.notifier).claimBounty(b);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _releaseMessage = res.message;
      if (res.ok) {
        _done.add(4);
        _released = res.released;
        _releaseRequested = !res.released;
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      behavior: SnackBarBehavior.floating,
      backgroundColor: res.ok ? RadarTheme.panelHighest : RadarTheme.alert,
      content: Text(res.message,
          style: RadarType.bodySm.copyWith(color: RadarTheme.textPrimary)),
    ));
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      behavior: SnackBarBehavior.floating,
      backgroundColor: RadarTheme.panelHighest,
      content: Text(message,
          style: RadarType.bodySm.copyWith(color: RadarTheme.textPrimary)),
    ));
  }
}

String _clock(int seconds) =>
    '${(seconds ~/ 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}';

String _megabytes(int bytes) => (bytes / (1024 * 1024)).toStringAsFixed(1);

String _mimeForExtension(String ext) {
  switch (ext.toLowerCase()) {
    case 'mp4':
      return 'video/mp4';
    case 'mov':
    case 'qt':
      return 'video/quicktime';
    default:
      return 'video/webm';
  }
}

// ---------------------------------------------------------------------------
// Bounty details
// ---------------------------------------------------------------------------

/// Summary of the task a camera operator is about to film: match details,
/// pitch location, Pi reward and the target player to track.
class _BountyDetailCard extends StatelessWidget {
  const _BountyDetailCard({required this.bounty});

  final StreamBounty bounty;

  static String _targetPlayer(StreamBounty b) {
    final text = '${b.title} ${b.brief}';
    final match = RegExp(
      r'Player\s*#\d+(?:\s*\([^)]*\))?',
      caseSensitive: false,
    ).firstMatch(text);
    if (match != null) {
      return match
          .group(0)!
          .replaceFirst(RegExp(r'^player', caseSensitive: false), 'Player');
    }
    return 'Whole match — track standout plays';
  }

  @override
  Widget build(BuildContext context) {
    final venueParts = <String>[
      if ((bounty.venueName ?? '').trim().isNotEmpty)
        bounty.venueName!.trim(),
      bounty.areaName.trim(),
    ];
    final kickoff = bounty.kickoffAt == null
        ? 'Not scheduled'
        : DateFormat('EEE d MMM • HH:mm').format(bounty.kickoffAt!);
    final brief = bounty.brief.trim();

    return RadarPanel(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: RadarCaps(
                  'BOUNTY DETAILS',
                  size: 8.5,
                  color: RadarTheme.radar,
                  tracking: 1.0,
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: RadarTheme.gold.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: RadarTheme.gold.withValues(alpha: 0.45),
                  ),
                ),
                child: Text(
                  '${fmtPi(bounty.amountPi)} π reward',
                  style: RadarType.capsTight.copyWith(
                    fontSize: 9,
                    fontWeight: FontWeight.w700,
                    color: RadarTheme.goldText,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            bounty.title,
            style: RadarType.heading(
              18,
              weight: FontWeight.w600,
              color: RadarTheme.textPrimary,
              height: 1.15,
            ),
          ),
          if (brief.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              brief,
              style: RadarType.bodySm.copyWith(
                fontSize: 10.5,
                height: 1.4,
                color: RadarTheme.textDim,
              ),
            ),
          ],
          const SizedBox(height: 10),
          _DetailLine(
            icon: Icons.sports_soccer,
            label: 'Target player',
            value: _targetPlayer(bounty),
          ),
          _DetailLine(
            icon: Icons.place_outlined,
            label: 'Pitch location',
            value: venueParts.isEmpty
                ? 'Location not set'
                : venueParts.join(' • '),
          ),
          _DetailLine(
            icon: Icons.schedule,
            label: 'Match details',
            value: '$kickoff · ${bounty.durationMinutes} min uncut tape',
          ),
          _DetailLine(
            icon: Icons.workspace_premium_outlined,
            label: 'Pi reward',
            value: '${fmtPi(bounty.amountPi)} π held in escrow',
          ),
        ],
      ),
    );
  }
}

class _DetailLine extends StatelessWidget {
  const _DetailLine({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 15, color: RadarTheme.cyanDeep),
          const SizedBox(width: 7),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                RadarCaps(label, size: 7.5, tracking: 0.6),
                const SizedBox(height: 1),
                Text(
                  value,
                  style: RadarType.bodySm.copyWith(
                    fontSize: 10.5,
                    height: 1.3,
                    color: RadarTheme.textPrimary,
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

// ---------------------------------------------------------------------------
// How to film
// ---------------------------------------------------------------------------

/// Collapsible capture guide shown on the active bounty and in the hunter's
/// empty uploads state. It follows the Strata pattern: a 4-point football
/// capture checklist plus a 3-step filming sequence.
class HowToFilmPanel extends StatelessWidget {
  const HowToFilmPanel({super.key, this.initiallyExpanded = false});

  final bool initiallyExpanded;

  static const _checks = <(IconData, String)>[
    (Icons.stay_current_landscape, 'Landscape orientation'),
    (Icons.videocam_outlined, 'Steady camera (tripod or braced)'),
    (Icons.sports_soccer, 'Target player and ball visible'),
    (Icons.wb_sunny_outlined, 'Good lighting'),
  ];

  static const _steps = <String>[
    'Intro jersey color/number and pitch',
    'Uncut match or skill play',
    'Confirm clip before upload',
  ];

  @override
  Widget build(BuildContext context) {
    return RadarGlowCard(
      radius: RadarRadius.card,
      glowColor: RadarTheme.info,
      padding: EdgeInsets.zero,
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          initiallyExpanded: initiallyExpanded,
          backgroundColor: Colors.transparent,
          collapsedBackgroundColor: Colors.transparent,
          shape: const Border(),
          collapsedShape: const Border(),
          dense: true,
          visualDensity: const VisualDensity(vertical: -2),
          tilePadding: const EdgeInsets.symmetric(horizontal: 12),
          childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          iconColor: RadarTheme.radar,
          collapsedIconColor: RadarTheme.textDim,
          leading: Icon(Icons.movie_filter_outlined,
              size: 18, color: RadarTheme.cyanDeep),
          title: Text(
            'How to film',
            style: RadarType.heading(
              14.5,
              weight: FontWeight.w600,
              color: RadarTheme.textPrimary,
              tracking: 0.4,
            ),
          ),
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: RadarTheme.panelLowest,
                borderRadius: BorderRadius.circular(RadarRadius.card),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  RadarCaps('Capture checklist',
                      size: 8, color: RadarTheme.cyanDeep),
                  const SizedBox(height: 6),
                  for (final (icon, label) in _checks)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 5),
                      child: Row(
                        children: [
                          Icon(icon, size: 14, color: RadarTheme.radar),
                          const SizedBox(width: 7),
                          Expanded(
                            child: Text(
                              label,
                              style: RadarType.bodySm.copyWith(
                                fontSize: 10.5,
                                color: RadarTheme.textPrimary,
                              ),
                            ),
                          ),
                          Icon(Icons.check_circle,
                              size: 13, color: RadarTheme.radar),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: RadarTheme.panelLowest,
                borderRadius: BorderRadius.circular(RadarRadius.card),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  RadarCaps('3-step guide',
                      size: 8, color: RadarTheme.cyanDeep),
                  const SizedBox(height: 6),
                  for (var i = 0; i < _steps.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 5),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: 18,
                            height: 18,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: RadarTheme.panelHighest,
                              shape: BoxShape.circle,
                            ),
                            child: Text(
                              '${i + 1}',
                              style: RadarType.capsTight.copyWith(
                                fontSize: 8.5,
                                color: RadarTheme.radar,
                              ),
                            ),
                          ),
                          const SizedBox(width: 7),
                          Expanded(
                            child: Text(
                              _steps[i],
                              style: RadarType.bodySm.copyWith(
                                fontSize: 10.5,
                                height: 1.3,
                                color: RadarTheme.textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Sticky action bar
// ---------------------------------------------------------------------------

/// Always-reachable bottom bar: one primary CTA for the active step, a
/// one-line gate reason when the step cannot run yet, and an optional
/// secondary fallback action.
class _ActionBar extends StatelessWidget {
  const _ActionBar({
    required this.action,
    required this.gateReason,
    required this.secondaryLabel,
    required this.secondaryIcon,
    required this.onSecondary,
  });

  final ({String label, IconData icon, VoidCallback? onPressed}) action;
  final String? gateReason;
  final String? secondaryLabel;
  final IconData secondaryIcon;
  final VoidCallback? onSecondary;

  @override
  Widget build(BuildContext context) {
    final dark = RadarTheme.current.isDark;
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: dark
              ? [
                  const Color(0xFF0B1424).withValues(alpha: 0.94),
                  const Color(0xFF070B16).withValues(alpha: 0.98),
                ]
              : [
                  const Color(0xFFEEF3F5).withValues(alpha: 0.96),
                  const Color(0xFFF5F7F2).withValues(alpha: 0.98),
                ],
        ),
        border: Border(
          top: BorderSide(
            color: dark
                ? RadarTheme.info.withValues(alpha: 0.28)
                : RadarTheme.stroke,
          ),
        ),
        boxShadow: [
          BoxShadow(
            color: (dark ? RadarTheme.info : const Color(0xFF5B6CFF))
                .withValues(alpha: dark ? 0.14 : 0.06),
            blurRadius: 22,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (gateReason != null) ...[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.info_outline,
                        size: 14, color: RadarTheme.goldText),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        gateReason!,
                        key: const Key('bounty-gate-reason'),
                        style: RadarType.bodySm.copyWith(
                          fontSize: 10.5,
                          height: 1.3,
                          color: RadarTheme.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
              ],
              RadarPrimaryButton(
                key: const Key('bounty-primary-cta'),
                label: action.label,
                icon: action.icon,
                onPressed: action.onPressed,
              ),
              if (secondaryLabel != null) ...[
                const SizedBox(height: 8),
                RadarGhostButton(
                  key: const Key('bounty-secondary-cta'),
                  label: secondaryLabel!,
                  icon: secondaryIcon,
                  height: 40,
                  tone: RadarGhostTone.cyan,
                  onPressed: onSecondary,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Chrome
// ---------------------------------------------------------------------------

class _HudHeader extends StatelessWidget {
  const _HudHeader({required this.bounty, required this.onBack});

  final StreamBounty bounty;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final dark = RadarTheme.current.isDark;
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: dark
              ? [
                  const Color(0xFF070B16).withValues(alpha: 0.98),
                  const Color(0xFF0B1424).withValues(alpha: 0.86),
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
      ),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 16, 8),
          child: Row(
            children: [
              IconButton(
                tooltip: 'Back',
                onPressed: onBack,
                icon: Icon(Icons.arrow_back,
                    size: 21, color: RadarTheme.textDim),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    RadarCaps('Escrow fulfilment',
                        size: 9, color: RadarTheme.radar, tracking: 1.0),
                    Text(
                      bounty.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: RadarType.heading(
                        17,
                        weight: FontWeight.w600,
                        color: RadarTheme.textPrimary,
                        height: 1.1,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                decoration: BoxDecoration(
                  color: RadarTheme.current.isDark
                      ? RadarTheme.gold.withValues(alpha: 0.15)
                      : const Color(0xFFFFF8E6),
                  borderRadius: BorderRadius.circular(999),
                  border:
                      Border.all(color: RadarTheme.gold.withValues(alpha: 0.55)),
                  boxShadow: [
                    BoxShadow(
                      color: RadarTheme.gold.withValues(alpha: 0.26),
                      blurRadius: 14,
                      spreadRadius: -3,
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    Text(
                      '${fmtPi(bounty.amountPi)} π',
                      style: RadarType.metricMd.copyWith(
                        fontSize: 12,
                        height: 1,
                        color: RadarTheme.goldText,
                      ),
                    ),
                    const SizedBox(width: 3),
                    Icon(Icons.lock_outline,
                        size: 12, color: RadarTheme.goldText),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StepRail extends StatelessWidget {
  const _StepRail({
    required this.titles,
    required this.subtitles,
    required this.icons,
    required this.done,
    required this.active,
    required this.onTap,
  });

  final List<String> titles;
  final List<String> subtitles;
  final List<IconData> icons;
  final Set<int> done;
  final int active;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final dark = RadarTheme.current.isDark;
    return Container(
      decoration: BoxDecoration(
        color: dark
            ? const Color(0xFF0B1424).withValues(alpha: 0.55)
            : const Color(0xFFEEF3F5).withValues(alpha: 0.72),
        border: Border(
          bottom: BorderSide(
            color: dark
                ? RadarTheme.info.withValues(alpha: 0.10)
                : RadarTheme.stroke,
          ),
        ),
      ),
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
      child: Row(
        children: [
          for (var i = 0; i < titles.length; i++) ...[
            Expanded(
              child: GestureDetector(
                onTap: () => onTap(i + 1),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Container(
                            height: 2,
                            color: i == 0
                                ? Colors.transparent
                                : (done.contains(i) || active > i
                                    ? RadarTheme.radar
                                    : RadarTheme.stroke),
                          ),
                        ),
                        Container(
                          width: 24,
                          height: 24,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: done.contains(i + 1)
                                ? RadarTheme.radar
                                : (active == i + 1
                                    ? RadarTheme.panelHighest
                                    : RadarTheme.panelLowest),
                            border: Border.all(
                              color: done.contains(i + 1)
                                  ? RadarTheme.radar
                                  : (active == i + 1
                                      ? RadarTheme.radar
                                      : RadarTheme.stroke),
                            ),
                            boxShadow: active == i + 1 || done.contains(i + 1)
                                ? [
                                    BoxShadow(
                                      color: RadarTheme.radar.withValues(
                                          alpha: active == i + 1 ? 0.42 : 0.24),
                                      blurRadius: active == i + 1 ? 14 : 8,
                                      spreadRadius: -2,
                                    ),
                                  ]
                                : null,
                          ),
                          child: done.contains(i + 1)
                              ? Icon(Icons.check,
                                  size: 14, color: RadarTheme.onAccent)
                              : Icon(
                                  icons[i],
                                  size: 13,
                                  color: active == i + 1
                                      ? RadarTheme.radar
                                      : RadarTheme.textFaint,
                                ),
                        ),
                        Expanded(
                          child: Container(
                            height: 2,
                            color: i == titles.length - 1
                                ? Colors.transparent
                                : (done.contains(i + 1)
                                    ? RadarTheme.radar
                                    : RadarTheme.stroke),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      titles[i].toUpperCase(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: RadarType.capsTight.copyWith(
                        fontSize: 7.5,
                        color: active == i + 1 || done.contains(i + 1)
                            ? RadarTheme.textPrimary
                            : RadarTheme.textFaint,
                      ),
                    ),
                    Text(
                      subtitles[i],
                      maxLines: 2,
                      textAlign: TextAlign.center,
                      overflow: TextOverflow.ellipsis,
                      style: RadarType.bodySm.copyWith(
                        fontSize: 8,
                        height: 1.2,
                        color: RadarTheme.textDim,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (i != titles.length - 1) const SizedBox(width: 2),
          ],
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Steps
// ---------------------------------------------------------------------------

class _GpsStep extends StatelessWidget {
  const _GpsStep({
    super.key,
    required this.bounty,
    required this.done,
    required this.feedback,
  });

  final StreamBounty bounty;
  final bool done;
  final String? feedback;

  @override
  Widget build(BuildContext context) {
    return _StepCard(
      index: 1,
      title: 'Confirm location',
      caption: 'GPS Check-In · geofenced to the pitch',
      done: done,
      child: Column(
        children: [
          Container(
            height: 150,
            decoration: BoxDecoration(
              color: RadarTheme.panelLowest,
              borderRadius: BorderRadius.circular(RadarRadius.card),
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                CustomPaint(painter: TacticalGridPainter(spacing: 22, dot: true)),
                Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      LiveDot(size: 10, animate: false),
                      const SizedBox(height: 8),
                      Text(
                        bounty.venueName ?? bounty.areaName,
                        textAlign: TextAlign.center,
                        style: RadarType.heading(
                          19,
                          weight: FontWeight.w600,
                          color: RadarTheme.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      RadarCaps(
                        bounty.venueLatitude == null || bounty.venueLongitude == null
                            ? 'Pitch not pinned'
                            : '${bounty.venueLatitude!.abs().toStringAsFixed(4)}° ${bounty.venueLatitude! >= 0 ? 'N' : 'S'} • ${bounty.venueLongitude!.abs().toStringAsFixed(4)}° ${bounty.venueLongitude! >= 0 ? 'E' : 'W'}',
                        size: 8,
                        color: RadarTheme.cyanDeep,
                      ),
                    ],
                  ),
                ),
                Positioned(
                  top: 8,
                  left: 8,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: RadarTheme.panelHighest,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: RadarCaps('GEOFENCE 150 M',
                        size: 7, color: RadarTheme.radar),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          _FactRow(
            icon: Icons.schedule,
            label: 'Kick-off',
            value: bounty.kickoffAt == null
                ? 'Not scheduled'
                : DateFormat('EEE d MMM • HH:mm').format(bounty.kickoffAt!),
          ),
          _FactRow(
            icon: Icons.videocam_outlined,
            label: 'Requested tape',
            value: '${bounty.durationMinutes} min uncut',
          ),
          if (feedback != null) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: RadarTheme.alert.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(RadarRadius.card),
                border:
                    Border.all(color: RadarTheme.alert.withValues(alpha: 0.4)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.location_off_outlined,
                      size: 15, color: RadarTheme.goldText),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      feedback!,
                      style: RadarType.bodySm.copyWith(
                        fontSize: 10.5,
                        height: 1.35,
                        color: RadarTheme.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _RecordStep extends StatelessWidget {
  const _RecordStep({
    super.key,
    required this.done,
    required this.seconds,
    required this.recording,
    required this.cameraBusy,
    required this.cameraError,
    required this.clip,
    required this.onReset,
  });

  final bool done;
  final int seconds;
  final bool recording;
  final bool cameraBusy;
  final String? cameraError;
  final CameraRecording? clip;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    final locked = done;
    final ready = clip != null && !done;
    return _StepCard(
      index: 2,
      title: 'Record or stream video',
      caption: 'Live camera · timestamp + GPS tagged automatically',
      done: done,
      child: Column(
        children: [
          Row(
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: RadarTheme.panelHighest,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 5,
                      height: 5,
                      decoration: BoxDecoration(
                        color: recording
                            ? RadarTheme.alert
                            : RadarTheme.textFaint,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      recording
                          ? 'REC ${_clock(seconds)}'
                          : (locked ? 'TAPE LOCKED' : 'STANDBY'),
                      style: RadarType.capsTight.copyWith(
                        fontSize: 7.5,
                        color: RadarTheme.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                decoration: BoxDecoration(
                  color: RadarTheme.panelHighest,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: RadarCaps(
                  ready ? 'CLIP READY' : 'TAPE',
                  size: 6.5,
                  color: RadarTheme.cyanDeep,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(RadarRadius.sheet),
            child: AspectRatio(
              aspectRatio: 16 / 10,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ColoredBox(
                    color: RadarTheme.panelLowest,
                    child: CustomPaint(
                        painter: TacticalGridPainter(spacing: 26)),
                  ),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: RadialGradient(
                        center: const Alignment(0, -0.3),
                        radius: 1.1,
                        colors: [
                          RadarTheme.radar.withValues(alpha: 0.14),
                          RadarTheme.panelLowest,
                        ],
                      ),
                    ),
                  ),
                  if (ready && clip!.posterBytes != null)
                    Image.memory(
                      clip!.posterBytes!,
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                    ),
                  if (cameraBusy)
                    const Center(
                      child: SizedBox(
                        width: 28,
                        height: 28,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  else if (locked || ready)
                    Center(
                      child: Icon(
                        locked ? Icons.check_circle : Icons.movie_outlined,
                        size: 34,
                        color: locked ? RadarTheme.radar : RadarTheme.cyanDeep,
                      ),
                    )
                  else
                    Center(
                      child: Icon(
                        Icons.videocam_outlined,
                        size: 34,
                        color: RadarTheme.textFaint,
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (cameraError != null) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: RadarTheme.alert.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(RadarRadius.card),
                border:
                    Border.all(color: RadarTheme.alert.withValues(alpha: 0.4)),
              ),
              child: Text(
                cameraError!,
                style: RadarType.bodySm.copyWith(
                  fontSize: 10,
                  height: 1.35,
                  color: RadarTheme.textPrimary,
                ),
              ),
            ),
          ],
          const SizedBox(height: 10),
          if (locked)
            Row(
              children: [
                Icon(Icons.check_circle, size: 16, color: RadarTheme.radar),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Tape locked — ready to upload',
                    style: RadarType.bodySm.copyWith(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: RadarTheme.textPrimary,
                    ),
                  ),
                ),
              ],
            )
          else if (ready) ...[
            Row(
              children: [
                Icon(Icons.movie_outlined,
                    size: 16, color: RadarTheme.cyanDeep),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Clip ready · ${_clock(clip!.durationSeconds)} · '
                    '${_megabytes(clip!.bytes.length)} MB',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: RadarType.bodySm.copyWith(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: RadarTheme.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            RadarGhostButton(
              label: 'Re-record',
              icon: Icons.refresh,
              height: 40,
              tone: RadarGhostTone.cyan,
              onPressed: onReset,
            ),
          ] else ...[
            const SizedBox(height: 6),
            Text(
              'Opens in a full-screen viewfinder, rear camera first. Five '
              'seconds minimum. If the camera is blocked, use Choose video '
              'file below.',
              textAlign: TextAlign.center,
              style: RadarType.bodySm.copyWith(
                fontSize: 9.5,
                color: RadarTheme.textDim,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Full-screen native-like viewfinder shown while the camera is open.
///
/// The preview fills the screen and keeps its own aspect ratio (cover crop,
/// never stretched). Only the essential HUD controls sit on top: exit, camera
/// label + timer, flip, record/stop, and a low-key file fallback.
class _CameraViewfinder extends StatelessWidget {
  const _CameraViewfinder({
    required this.preview,
    required this.recording,
    required this.seconds,
    required this.busy,
    required this.facing,
    required this.canFlip,
    required this.error,
    required this.onExit,
    required this.onFlip,
    required this.onToggle,
    required this.onChooseFile,
  });

  final Widget preview;
  final bool recording;
  final int seconds;
  final bool busy;
  final CameraFacing facing;
  final bool canFlip;
  final String? error;
  final VoidCallback onExit;
  final VoidCallback onFlip;
  final VoidCallback onToggle;
  final VoidCallback onChooseFile;

  @override
  Widget build(BuildContext context) {
    final rear = facing == CameraFacing.back;
    return Material(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(child: preview),
          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.black.withValues(alpha: 0.55),
                    Colors.transparent,
                    Colors.transparent,
                    Colors.black.withValues(alpha: 0.72),
                  ],
                  stops: const [0, 0.2, 0.66, 1],
                ),
              ),
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 18),
              child: Column(
                children: [
                  Row(
                    children: [
                      _HudCircleButton(
                        key: const Key('viewfinder-exit'),
                        tooltip: 'Exit camera',
                        icon: Icons.close,
                        onTap: busy ? null : onExit,
                      ),
                      const Spacer(),
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _HudPill(
                            key: const Key('viewfinder-facing'),
                            text: rear ? 'REAR CAMERA' : 'FRONT CAMERA',
                            dotColor: RadarTheme.radar,
                          ),
                          if (recording) ...[
                            const SizedBox(height: 6),
                            _HudPill(
                              key: const Key('viewfinder-timer'),
                              text: 'REC ${_clock(seconds)}',
                              dotColor: RadarTheme.alert,
                            ),
                          ],
                        ],
                      ),
                      const Spacer(),
                      // Balance the row so the pills stay centred.
                      const SizedBox(width: 44, height: 44),
                    ],
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 10),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.6),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                            color: RadarTheme.alert.withValues(alpha: 0.6)),
                      ),
                      child: Text(
                        error!,
                        textAlign: TextAlign.center,
                        style: RadarType.bodySm.copyWith(
                          fontSize: 10.5,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ],
                  const Spacer(),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _HudCircleButton(
                        key: const Key('viewfinder-flip'),
                        tooltip: canFlip
                            ? 'Flip camera'
                            : 'Only one camera on this device',
                        icon: Icons.flip_camera_ios_outlined,
                        onTap: (canFlip && !busy && !recording) ? onFlip : null,
                      ),
                      const SizedBox(width: 36),
                      _RecordShutterButton(
                        key: const Key('viewfinder-record'),
                        recording: recording,
                        onTap: busy ? null : onToggle,
                      ),
                      const SizedBox(width: 36),
                      // Keep the shutter centred.
                      const SizedBox(width: 44, height: 44),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextButton.icon(
                    key: const Key('viewfinder-choose-file'),
                    onPressed: busy ? null : onChooseFile,
                    icon: const Icon(Icons.folder_open, size: 15),
                    label: const Text('Choose video file'),
                    style: TextButton.styleFrom(
                      foregroundColor: Colors.white70,
                      textStyle: RadarType.bodySm.copyWith(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                      ),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 4),
                      minimumSize: const Size(0, 32),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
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

class _HudPill extends StatelessWidget {
  const _HudPill({super.key, required this.text, required this.dotColor});

  final String text;
  final Color dotColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
          ),
          const SizedBox(width: 5),
          Text(
            text,
            style: RadarType.capsTight.copyWith(
              fontSize: 9,
              fontWeight: FontWeight.w700,
              color: Colors.white,
              letterSpacing: 0.8,
            ),
          ),
        ],
      ),
    );
  }
}

class _HudCircleButton extends StatelessWidget {
  const _HudCircleButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.onTap,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.black.withValues(alpha: 0.45),
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: SizedBox(
            width: 44,
            height: 44,
            child: Icon(
              icon,
              size: 22,
              color: enabled ? Colors.white : Colors.white38,
            ),
          ),
        ),
      ),
    );
  }
}

class _RecordShutterButton extends StatelessWidget {
  const _RecordShutterButton({
    super.key,
    required this.recording,
    required this.onTap,
  });

  final bool recording;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return Semantics(
      button: true,
      label: recording ? 'Stop recording' : 'Start recording',
      child: Tooltip(
        message: recording ? 'Stop recording' : 'Start recording',
        child: GestureDetector(
          onTap: onTap,
          behavior: HitTestBehavior.opaque,
          child: Container(
            width: 78,
            height: 78,
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.black.withValues(alpha: 0.25),
              border: Border.all(color: Colors.white, width: 3),
            ),
            child: Center(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                width: recording ? 30 : 58,
                height: recording ? 30 : 58,
                decoration: BoxDecoration(
                  color: enabled
                      ? RadarTheme.alert
                      : RadarTheme.alert.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(recording ? 8 : 999),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _UploadStep extends StatefulWidget {
  const _UploadStep({
    super.key,
    required this.bounty,
    required this.done,
    required this.uploading,
    required this.progress,
    required this.recording,
    required this.onUpload,
    required this.onChanged,
  });

  final StreamBounty bounty;
  final bool done;
  final bool uploading;
  final double progress;
  final CameraRecording? recording;
  final void Function(
    String jerseyColor,
    String jerseyNumber,
    String matchPeriod,
  ) onUpload;
  final VoidCallback onChanged;

  @override
  State<_UploadStep> createState() => _UploadStepState();
}

class _UploadStepState extends State<_UploadStep> {
  late final TextEditingController _jerseyColor;
  late final TextEditingController _jerseyNumber;
  String? _matchPeriod;
  bool _confirmed = false;

  static const _periods = <String>[
    'First half',
    'Second half',
    'Full match',
    'Extra time',
    'Skill session',
  ];

  @override
  void initState() {
    super.initState();
    _jerseyColor =
        TextEditingController(text: widget.bounty.jerseyColor ?? '');
    _jerseyNumber =
        TextEditingController(text: widget.bounty.jerseyNumber ?? '');
    _matchPeriod = widget.bounty.matchPeriod;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onChanged();
    });
  }

  @override
  void dispose() {
    _jerseyColor.dispose();
    _jerseyNumber.dispose();
    super.dispose();
  }

  String? get missingReason {
    if (_jerseyColor.text.trim().isEmpty ||
        _jerseyNumber.text.trim().isEmpty ||
        (_matchPeriod ?? '').trim().isEmpty) {
      return 'Enter jersey color, jersey number and match period.';
    }
    if (!_confirmed) {
      return 'Tick the box to confirm the clip details.';
    }
    return null;
  }

  bool get formComplete => missingReason == null;

  bool get _complete => formComplete;

  void submitUpload() {
    if (!_complete || widget.done || widget.uploading) return;
    widget.onUpload(
      _jerseyColor.text.trim(),
      _jerseyNumber.text.trim(),
      _matchPeriod!.trim(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bounty = widget.bounty;
    final done = widget.done;
    final uploading = widget.uploading;
    final progress = widget.progress;
    final recording = widget.recording;
    final periods = <String>[
      ..._periods,
      if (_matchPeriod != null && !_periods.contains(_matchPeriod))
        _matchPeriod!,
    ];
    final locked = done || uploading;
    return _StepCard(
      index: 3,
      title: 'Upload clip',
      caption: 'Recorded clip → Pi storage → scout preview',
      done: done,
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: RadarTheme.panelLowest,
              borderRadius: BorderRadius.circular(RadarRadius.card),
            ),
            child: Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: RadarTheme.panelHigh,
                    borderRadius: BorderRadius.circular(RadarRadius.card),
                  ),
                  child: Icon(Icons.movie_outlined,
                      size: 20, color: RadarTheme.cyanDeep),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        recording == null
                            ? '${bounty.durationMinutes}-min requested tape'
                            : '${_clock(recording.durationSeconds)} recorded clip',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: RadarType.bodySm.copyWith(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: RadarTheme.textPrimary,
                        ),
                      ),
                      RadarCaps(
                        recording == null
                            ? 'NO CLIP YET'
                            : '${_megabytes(recording.bytes.length)} MB • '
                                '${recording.extension.toUpperCase()} • GPS EMBEDDED',
                        size: 7,
                        color: RadarTheme.textDim,
                      ),
                    ],
                  ),
                ),
                Icon(
                  done ? Icons.check_circle : Icons.cloud_upload_outlined,
                  size: 19,
                  color: done ? RadarTheme.radar : RadarTheme.textFaint,
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: RadarTheme.panelLowest,
              borderRadius: BorderRadius.circular(RadarRadius.card),
              border: Border.all(
                color: _complete
                    ? RadarTheme.radar.withValues(alpha: 0.4)
                    : RadarTheme.stroke,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.fact_check_outlined,
                        size: 15, color: RadarTheme.cyanDeep),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'CONFIRM CAPTURE DETAILS',
                        style: RadarType.capsTight.copyWith(
                          fontSize: 8.5,
                          color: RadarTheme.textPrimary,
                        ),
                      ),
                    ),
                    RadarCaps(
                      _complete ? 'READY' : 'REQUIRED',
                      size: 7.5,
                      color: _complete
                          ? RadarTheme.radar
                          : RadarTheme.goldText,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      flex: 3,
                      child: TextField(
                        controller: _jerseyColor,
                        enabled: !locked,
                        textCapitalization: TextCapitalization.words,
                        onChanged: (_) {
                          setState(() {});
                          widget.onChanged();
                        },
                        style: RadarType.bodySm.copyWith(
                          fontSize: 11.5,
                          color: RadarTheme.textPrimary,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Jersey color',
                          hintText: 'e.g. Red',
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 2,
                      child: TextField(
                        controller: _jerseyNumber,
                        enabled: !locked,
                        keyboardType: TextInputType.number,
                        onChanged: (_) {
                          setState(() {});
                          widget.onChanged();
                        },
                        style: RadarType.bodySm.copyWith(
                          fontSize: 11.5,
                          color: RadarTheme.textPrimary,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Jersey no.',
                          hintText: '7',
                          isDense: true,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: _matchPeriod,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Match period / half',
                    isDense: true,
                  ),
                  style: RadarType.bodySm.copyWith(
                    fontSize: 11.5,
                    color: RadarTheme.textPrimary,
                  ),
                  dropdownColor: RadarTheme.panelHigh,
                  items: [
                    for (final period in periods)
                      DropdownMenuItem<String>(
                        value: period,
                        child: Text(
                          period,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: locked
                      ? null
                      : (value) {
                          setState(() => _matchPeriod = value);
                          widget.onChanged();
                        },
                ),
                const SizedBox(height: 6),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    SizedBox(
                      width: 24,
                      height: 24,
                      child: Checkbox(
                        value: _confirmed,
                        onChanged: locked
                            ? null
                            : (value) {
                                setState(() => _confirmed = value ?? false);
                                widget.onChanged();
                              },
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: GestureDetector(
                        onTap: locked
                            ? null
                            : () {
                                setState(() => _confirmed = !_confirmed);
                                widget.onChanged();
                              },
                        child: Text(
                          'I confirm the jersey color/number and match period '
                          'match this clip.',
                          style: RadarType.bodySm.copyWith(
                            fontSize: 9.5,
                            height: 1.3,
                            color: RadarTheme.textDim,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: done ? 1 : progress,
              minHeight: 6,
              backgroundColor: RadarTheme.panelHigh,
              valueColor: AlwaysStoppedAnimation(RadarTheme.radar),
            ),
          ),
          const SizedBox(height: 5),
          Row(
            children: [
              RadarCaps(
                done
                    ? 'SYNCED • PREVIEW READY'
                    : (uploading
                        ? 'UPLOADING ${(progress * 100).round()}%'
                        : 'READY TO SYNC'),
                size: 7.5,
                color: done ? RadarTheme.radar : RadarTheme.textDim,
              ),
              const Spacer(),
              RadarCaps('PI STORAGE', size: 7.5),
            ],
          ),
        ],
      ),
    );
  }
}

class _PaymentStep extends StatelessWidget {
  const _PaymentStep({
    super.key,
    required this.bounty,
    required this.escrowed,
    required this.paid,
    required this.released,
    required this.requested,
    required this.statusMessage,
    required this.ready,
    required this.busy,
    required this.onRequest,
    required this.onReview,
  });

  final StreamBounty bounty;
  final bool escrowed;
  final bool paid;
  final bool released;
  final bool requested;
  final String? statusMessage;
  final bool ready;
  final bool busy;
  final VoidCallback onRequest;
  final VoidCallback onReview;

  @override
  Widget build(BuildContext context) {
    return _StepCard(
      index: 4,
      title: 'Claim bounty / escrow payout in Pi',
      caption: 'Scout approves in the Review tab • Pi escrow releases',
      done: paid,
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: RadarTheme.gold.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(RadarRadius.card),
              border:
                  Border.all(color: RadarTheme.gold.withValues(alpha: 0.3)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.workspace_premium,
                        size: 17, color: RadarTheme.goldText),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text('Scout escrow confirmed',
                          style: RadarType.bodySm.copyWith(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: RadarTheme.textPrimary,
                          )),
                    ),
                    RadarCaps(escrowed ? 'FUNDED' : 'PENDING',
                        size: 7.5,
                        color: escrowed
                            ? RadarTheme.radar
                            : RadarTheme.textDim),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text(
                      fmtPi(bounty.amountPi),
                      style: RadarType.metricLg.copyWith(
                        fontSize: 30,
                        color: RadarTheme.goldText,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text('π',
                        style: RadarType.heading(18,
                            weight: FontWeight.w700,
                            color: RadarTheme.goldText)),
                    const SizedBox(width: 8),
                    Text('ESCROWED AMOUNT',
                        style: RadarType.capsTight.copyWith(
                            fontSize: 7, color: RadarTheme.textDim)),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  'Release is authorised by the scout from the Review tab and '
                  'lands in your Pi wallet. GPS timestamp and the uploaded '
                  'tape are attached to the request.',
                  style: RadarType.bodySm.copyWith(
                    fontSize: 10,
                    height: 1.4,
                    color: RadarTheme.textDim,
                  ),
                ),
              ],
            ),
          ),
          if (released || requested) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: (released ? RadarTheme.radar : RadarTheme.gold)
                    .withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(RadarRadius.card),
                border: Border.all(
                  color: (released ? RadarTheme.radar : RadarTheme.gold)
                      .withValues(alpha: 0.4),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    released ? Icons.verified : Icons.hourglass_top,
                    size: 16,
                    color: released
                        ? RadarTheme.radar
                        : RadarTheme.goldText,
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      statusMessage ??
                          (released
                              ? 'Escrow released — payout settled to the streamer\'s Pi wallet.'
                              : 'Release requested — waiting for the scout to approve in the Review tab.'),
                      style: RadarType.bodySm.copyWith(
                        fontSize: 10.5,
                        height: 1.35,
                        color: RadarTheme.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 10),
          RadarGhostButton(
            label: 'Open the review room',
            icon: Icons.verified_outlined,
            height: 40,
            onPressed: onReview,
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Shared pieces
// ---------------------------------------------------------------------------

class _StepCard extends StatelessWidget {
  const _StepCard({
    required this.index,
    required this.title,
    required this.caption,
    required this.done,
    required this.child,
  });

  final int index;
  final String title;
  final String caption;
  final bool done;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return RadarPanel(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 24,
                height: 24,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: done
                      ? RadarTheme.radar
                      : RadarTheme.panelHighest,
                  shape: BoxShape.circle,
                ),
                child: done
                    ? Icon(Icons.check, size: 14, color: RadarTheme.onAccent)
                    : Text('$index',
                        style: RadarType.caps
                            .copyWith(fontSize: 10, color: RadarTheme.radar)),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title.toUpperCase(),
                      style: RadarType.heading(
                        18,
                        weight: FontWeight.w600,
                        color: RadarTheme.textPrimary,
                        tracking: 0.5,
                        height: 1.05,
                      ),
                    ),
                    Text(
                      caption,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: RadarType.bodySm.copyWith(
                          fontSize: 9.5, color: RadarTheme.textDim),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }
}

class _FactRow extends StatelessWidget {
  const _FactRow({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          Icon(icon, size: 14, color: RadarTheme.textFaint),
          const SizedBox(width: 6),
          RadarCaps(label, size: 8, tracking: 0.5),
          const Spacer(),
          Flexible(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: RadarType.bodySm.copyWith(
                fontSize: 10,
                color: RadarTheme.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EscrowFooter extends StatelessWidget {
  const _EscrowFooter({required this.bounty});

  final StreamBounty bounty;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: RadarTheme.panelLowest,
        borderRadius: BorderRadius.circular(RadarRadius.card),
        border: Border.all(color: RadarTheme.stroke),
      ),
      child: Row(
        children: [
          Icon(Icons.lock_outline, size: 15, color: RadarTheme.goldText),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              'Escrow held on Pi Network — ${fmtPi(bounty.amountPi)} π is released '
              'only after scout approval.',
              style: RadarType.bodySm.copyWith(
                fontSize: 9.5,
                height: 1.35,
                color: RadarTheme.textDim,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
