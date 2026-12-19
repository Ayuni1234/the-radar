import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import 'camera_recorder_stub.dart'
    if (dart.library.io) 'camera_recorder_mobile.dart'
    if (dart.library.js_interop) 'camera_recorder_web.dart' as impl;

/// Which way the active camera lens points.
enum CameraFacing {
  /// Rear / environment camera. The default for filming a pitch.
  back,

  /// Front / selfie camera.
  front,
}

/// A finished in-app camera recording ready for upload or local playback.
class CameraRecording {
  const CameraRecording({
    required this.bytes,
    required this.mimeType,
    required this.extension,
    required this.durationSeconds,
    this.posterBytes,
  });

  /// Encoded video bytes produced by the browser recorder.
  final Uint8List bytes;

  /// Container MIME type, e.g. `video/webm` or `video/mp4`.
  final String mimeType;

  /// File extension matching the container (`webm`, `mp4`, `mov`).
  final String extension;

  /// Length of the clip in seconds.
  final int durationSeconds;

  /// JPEG poster frame grabbed from the live preview when recording stopped
  /// (null when the frame grab failed).
  final Uint8List? posterBytes;
}

/// User-facing camera failure (permission denied, no device, busy, …).
class CameraException implements Exception {
  CameraException(this.reason);

  final String reason;

  @override
  String toString() => reason;
}

/// Platform camera recorder: live preview, record, stop, flip, release.
///
/// Web builds use `getUserMedia` + `MediaRecorder` (rear camera requested by
/// default via `facingMode`); mobile builds use the device camera plugin and
/// pick [CameraLensDirection.back] first; other VM builds compile a stub
/// whose [openPreview] throws a [CameraException] so the UI offers the
/// file-pick fallback instead.
abstract class CameraRecorder {
  /// Requests camera access and starts the live preview, rear camera first.
  Future<void> openPreview();

  /// Starts recording the open preview into a clip.
  Future<void> startRecording();

  /// Stops recording and returns the clip (null when nothing was captured).
  Future<CameraRecording?> stopRecording();

  /// Flutter widget hosting the live preview.
  Widget buildPreview();

  /// Whether this device has a second camera the user can flip to.
  bool get canFlip;

  /// Which lens the preview and recording currently use.
  CameraFacing get facing;

  /// Switches between the rear and front camera.
  Future<void> flipCamera();

  /// Stops the recorder, releases the camera and microphone.
  Future<void> dispose();
}

/// Test hook: when set, [createCameraRecorder] returns this recorder instead
/// of the platform implementation.
@visibleForTesting
CameraRecorder Function()? cameraRecorderFactoryForTesting;

/// Creates the platform camera recorder.
CameraRecorder createCameraRecorder() =>
    (cameraRecorderFactoryForTesting ?? impl.createCameraRecorder)();

/// Creates a local `blob:` URL for a recording so demo/offline mode can
/// play it back in the same session. Empty string on platforms without
/// object URLs.
String createLocalVideoUrl(Uint8List bytes, String mimeType) =>
    impl.createLocalVideoUrl(bytes, mimeType);
