import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/widgets.dart';

import 'camera_lens.dart';
import 'camera_recorder.dart' as iface;

iface.CameraRecorder createCameraRecorder() => _MobileCameraRecorder();

String createLocalVideoUrl(Uint8List bytes, String mimeType) => '';

/// Mobile (Android / iOS) camera recorder backed by the device camera plugin.
/// Opens the rear camera by default and supports flipping to the front lens.
class _MobileCameraRecorder implements iface.CameraRecorder {
  List<CameraDescription> _cameras = const [];
  CameraDescription? _current;
  CameraController? _controller;
  bool _recording = false;
  DateTime? _startedAt;

  @override
  bool get canFlip => _cameras.length > 1;

  @override
  iface.CameraFacing get facing =>
      _current?.lensDirection == CameraLensDirection.front
          ? iface.CameraFacing.front
          : iface.CameraFacing.back;

  @override
  Future<void> openPreview() async {
    if (_controller != null) return;
    try {
      _cameras = await availableCameras();
    } catch (e) {
      throw iface.CameraException(_cameraErrorMessage(e));
    }
    if (_cameras.isEmpty) {
      throw iface.CameraException(
        'No camera was found on this device — choose a video file instead.',
      );
    }
    await _initController(pickDefaultCamera(_cameras));
  }

  Future<void> _initController(CameraDescription description) async {
    final controller = CameraController(
      description,
      ResolutionPreset.high,
      enableAudio: true,
    );
    try {
      await controller.initialize();
    } catch (e) {
      try {
        await controller.dispose();
      } catch (_) {}
      throw iface.CameraException(_cameraErrorMessage(e));
    }
    _controller = controller;
    _current = description;
  }

  @override
  Future<void> startRecording() async {
    final controller = _controller;
    if (controller == null) {
      throw iface.CameraException('Open the camera before recording.');
    }
    try {
      await controller.startVideoRecording();
    } catch (_) {
      throw iface.CameraException('Recording could not start — try again.');
    }
    _startedAt = DateTime.now();
    _recording = true;
  }

  @override
  Future<iface.CameraRecording?> stopRecording() async {
    final controller = _controller;
    if (controller == null || !_recording) return null;
    _recording = false;
    try {
      final file = await controller.stopVideoRecording();
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) return null;
      final elapsed = DateTime.now()
          .difference(_startedAt ?? DateTime.now())
          .inMilliseconds;
      var seconds = (elapsed / 1000).round();
      if (seconds < 1) seconds = 1;
      final ext = _extensionFor(file.path);
      return iface.CameraRecording(
        bytes: bytes,
        mimeType: _mimeTypeFor(ext),
        extension: ext,
        durationSeconds: seconds,
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> flipCamera() async {
    if (_recording) {
      throw iface.CameraException('Stop recording before flipping the camera.');
    }
    final current = _current;
    final controller = _controller;
    if (current == null || controller == null) {
      throw iface.CameraException('Open the camera before flipping.');
    }
    final next = pickFlipCamera(_cameras, current);
    if (next == null) {
      throw iface.CameraException('This device has only one camera to use.');
    }
    _controller = null;
    _current = null;
    try {
      await controller.dispose();
    } catch (_) {}
    await _initController(next);
  }

  @override
  Widget buildPreview() {
    final controller = _controller;
    if (controller == null) return const SizedBox.shrink();
    // Fill the viewfinder without stretching: scale the preview up until it
    // covers the screen and crop the overflow (BoxFit.cover behaviour).
    return LayoutBuilder(
      builder: (context, constraints) {
        final landscape =
            MediaQuery.orientationOf(context) == Orientation.landscape;
        final sensorAspect = controller.value.aspectRatio;
        final aspect = landscape ? sensorAspect : 1 / sensorAspect;
        if (aspect <= 0 || !aspect.isFinite) {
          return CameraPreview(controller);
        }
        var width = constraints.maxWidth;
        var height = width / aspect;
        if (height < constraints.maxHeight) {
          height = constraints.maxHeight;
          width = height * aspect;
        }
        return ClipRect(
          child: OverflowBox(
            minWidth: width,
            maxWidth: width,
            minHeight: height,
            maxHeight: height,
            child: CameraPreview(controller),
          ),
        );
      },
    );
  }

  @override
  Future<void> dispose() async {
    _recording = false;
    final controller = _controller;
    _controller = null;
    _current = null;
    if (controller != null) {
      try {
        await controller.dispose();
      } catch (_) {}
    }
  }

  static String _extensionFor(String path) {
    final lower = path.toLowerCase();
    if (lower.endsWith('.mov')) return 'mov';
    return 'mp4';
  }

  static String _mimeTypeFor(String extension) =>
      extension == 'mov' ? 'video/quicktime' : 'video/mp4';

  static String _cameraErrorMessage(Object error) {
    final text = error.toString();
    if (text.contains('CameraAccessDenied') ||
        text.contains('Permission') ||
        text.contains('NotAllowed') ||
        text.contains('Security')) {
      return 'Camera access was blocked. Allow camera permission for this '
          'app, or choose a video file instead.';
    }
    if (text.contains('not found') ||
        text.contains('NotFound') ||
        text.contains('no camera')) {
      return 'No camera was found on this device — choose a video file '
          'instead.';
    }
    if (text.contains('in use') ||
        text.contains('NotReadable') ||
        text.contains('TrackStart')) {
      return 'The camera is busy in another app. Close it and try again, or '
          'choose a video file instead.';
    }
    return 'Could not start the camera — choose a video file instead.';
  }
}
