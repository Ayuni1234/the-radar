import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import 'camera_recorder.dart';

/// VM / non-web stub: there is no browser camera API here, so the UI offers
/// the "Choose video file" fallback instead.
class _UnsupportedCameraRecorder implements CameraRecorder {
  @override
  Future<void> openPreview() async {
    throw CameraException(
      'In-app recording needs the web build / Pi Browser — choose a video '
      'file instead.',
    );
  }

  @override
  Future<void> startRecording() async {
    throw CameraException('Camera recording is not available on this device.');
  }

  @override
  Future<CameraRecording?> stopRecording() async => null;

  @override
  Widget buildPreview() => const SizedBox.shrink();

  @override
  bool get canFlip => false;

  @override
  CameraFacing get facing => CameraFacing.back;

  @override
  Future<void> flipCamera() async {
    throw CameraException('This device has no camera to flip.');
  }

  @override
  Future<void> dispose() async {}
}

CameraRecorder createCameraRecorder() => _UnsupportedCameraRecorder();

String createLocalVideoUrl(Uint8List bytes, String mimeType) => '';
