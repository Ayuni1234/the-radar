import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import 'camera_recorder_stub.dart'
    if (dart.library.js_interop) 'camera_recorder_web.dart' as impl;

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

/// Platform camera recorder: live preview, record, stop, release.
///
/// Web builds use `getUserMedia` + `MediaRecorder`; VM builds compile a
/// stub whose [openPreview] throws a [CameraException] so the UI offers the
/// file-pick fallback instead.
abstract class CameraRecorder {
  /// Requests camera access and starts the live preview.
  Future<void> openPreview();

  /// Starts recording the open preview into a clip.
  Future<void> startRecording();

  /// Stops recording and returns the clip (null when nothing was captured).
  Future<CameraRecording?> stopRecording();

  /// Flutter widget hosting the live preview.
  Widget buildPreview();

  /// Stops the recorder, releases the camera and microphone.
  Future<void> dispose();
}

/// Creates the platform camera recorder.
CameraRecorder createCameraRecorder() => impl.createCameraRecorder();

/// Creates a local `blob:` URL for a recording so demo/offline mode can
/// play it back in the same session. Empty string on platforms without
/// object URLs.
String createLocalVideoUrl(Uint8List bytes, String mimeType) =>
    impl.createLocalVideoUrl(bytes, mimeType);
