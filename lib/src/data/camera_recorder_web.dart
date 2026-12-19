import 'dart:async';
import 'dart:convert' show base64Decode;
import 'dart:js_interop';
import 'dart:typed_data';
import 'dart:ui_web' as ui_web;

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

import 'camera_recorder.dart' as iface;

/// Single platform-view slot for the live camera preview. The factory is
/// registered once for the lifetime of the page and returns whichever
/// `<video>` element the active recorder just created.
const String _previewViewType = 'radar-live-camera-preview';
bool _previewFactoryRegistered = false;
web.HTMLVideoElement? _previewVideo;

const List<String> _mimeCandidates = [
  // VP8 first: VP9 reports as supported in Chrome but can emit zero bytes
  // (observed on Windows Chrome), leaving the recorder with an empty clip.
  'video/webm;codecs=vp8,opus',
  'video/webm;codecs=vp9,opus',
  'video/webm;codecs=vp8',
  'video/webm',
  'video/mp4',
];

iface.CameraRecorder createCameraRecorder() => _WebCameraRecorder();

String createLocalVideoUrl(Uint8List bytes, String mimeType) {
  try {
    final blob = web.Blob(
      [bytes.toJS].toJS,
      web.BlobPropertyBag(type: mimeType),
    );
    return web.URL.createObjectURL(blob);
  } catch (_) {
    return '';
  }
}

class _WebCameraRecorder implements iface.CameraRecorder {
  web.MediaStream? _stream;
  web.MediaRecorder? _recorder;
  web.HTMLVideoElement? _video;
  final List<web.Blob> _chunks = [];
  String _mimeType = 'video/webm';
  DateTime? _startedAt;
  iface.CameraFacing _facing = iface.CameraFacing.back;
  bool _canFlip = false;

  @override
  iface.CameraFacing get facing => _facing;

  @override
  bool get canFlip => _canFlip;

  @override
  Future<void> openPreview() async {
    if (_stream != null) return;
    web.MediaStream stream;
    try {
      // Rear camera first (`facingMode: { ideal: 'environment' }`), with
      // fallbacks for devices without a rear camera or a microphone.
      stream = await _requestStream(iface.CameraFacing.back);
    } catch (e) {
      throw iface.CameraException(_cameraErrorMessage(e));
    }
    _facing = _detectFacing(stream, iface.CameraFacing.back);
    _canFlip = await _detectCanFlip();

    final video = web.HTMLVideoElement()
      ..autoplay = true
      ..muted = true
      ..playsInline = true;
    video.setAttribute('playsinline', '');
    video.setAttribute('muted', '');
    video.style
      ..width = '100%'
      ..height = '100%'
      ..objectFit = 'cover'
      ..backgroundColor = '#000000'
      ..borderRadius = '0';
    video.srcObject = stream;
    _applyMirror(video);

    _video = video;
    _previewVideo = video;
    if (!_previewFactoryRegistered) {
      _previewFactoryRegistered = true;
      ui_web.platformViewRegistry.registerViewFactory(
        _previewViewType,
        (int viewId) =>
            _previewVideo ?? (web.document.createElement('div')),
      );
    }
    _stream = stream;
    try {
      await video.play().toDart;
    } catch (_) {
      // Autoplay can be deferred until the next gesture; the stream stays
      // attached and starts painting on the first frame.
    }
  }

  /// Requests a camera stream for [facing].
  ///
  /// Tries, in order: preferred lens with microphone → preferred lens without
  /// microphone (silent clip) → any camera without a facing constraint.
  Future<web.MediaStream> _requestStream(iface.CameraFacing wanted) async {
    final devices = web.window.navigator.mediaDevices;
    Object? lastError;
    for (final audio in const [true, false]) {
      try {
        return await _getUserMedia(devices, wanted, withAudio: audio);
      } catch (e) {
        lastError = e;
      }
    }
    // Some browsers reject a `facingMode` constraint outright. Fall back to a
    // plain video request so the camera still opens.
    try {
      return await _getUserMedia(devices, wanted,
          withAudio: false, constrainFacing: false);
    } catch (e) {
      lastError = e;
    }
    throw lastError;
  }

  Future<web.MediaStream> _getUserMedia(
    web.MediaDevices devices,
    iface.CameraFacing wanted, {
    required bool withAudio,
    bool constrainFacing = true,
  }) {
    final video = constrainFacing
        ? web.MediaTrackConstraints(
            facingMode: {
              'ideal': wanted == iface.CameraFacing.front
                  ? 'user'
                  : 'environment',
            }.jsify()!,
          )
        : true.toJS;
    return devices
        .getUserMedia(web.MediaStreamConstraints(
          video: video,
          audio: withAudio.toJS,
        ))
        .toDart;
  }

  iface.CameraFacing _detectFacing(
    web.MediaStream stream,
    iface.CameraFacing requested,
  ) {
    try {
      final tracks = stream.getVideoTracks().toDart;
      if (tracks.isNotEmpty) {
        final mode = tracks.first.getSettings().facingMode;
        if (mode == 'user') return iface.CameraFacing.front;
        if (mode == 'environment') return iface.CameraFacing.back;
      }
    } catch (_) {
      // Settings unavailable — trust what we asked for.
    }
    return requested;
  }

  Future<bool> _detectCanFlip() async {
    try {
      final list =
          (await web.window.navigator.mediaDevices.enumerateDevices().toDart)
              .toDart;
      var videoInputs = 0;
      for (final device in list) {
        if (device.kind == 'videoinput') videoInputs++;
      }
      return videoInputs > 1;
    } catch (_) {
      return false;
    }
  }

  /// Front previews are mirrored like a native selfie camera. Recorded bytes
  /// stay un-mirrored.
  void _applyMirror(web.HTMLVideoElement video) {
    video.style.transform =
        _facing == iface.CameraFacing.front ? 'scaleX(-1)' : '';
  }

  @override
  Future<void> flipCamera() async {
    if (_stream == null) {
      throw iface.CameraException('Open the camera before flipping.');
    }
    if (_recorder != null) {
      throw iface.CameraException('Stop recording before flipping the camera.');
    }
    final target = _facing == iface.CameraFacing.back
        ? iface.CameraFacing.front
        : iface.CameraFacing.back;
    final previous = _stream;
    web.MediaStream stream;
    try {
      stream = await _requestStream(target);
    } catch (e) {
      throw iface.CameraException(_cameraErrorMessage(e));
    }
    _facing = _detectFacing(stream, target);
    final video = _video;
    if (video != null) {
      try {
        video.srcObject = stream;
        _applyMirror(video);
        await video.play().toDart;
      } catch (_) {}
    }
    _stream = stream;
    _stopStream(previous);
  }

  void _stopStream(web.MediaStream? stream) {
    if (stream == null) return;
    try {
      final tracks = stream.getTracks().toDart;
      for (final track in tracks) {
        track.stop();
      }
    } catch (_) {}
  }

  @override
  Future<void> startRecording() async {
    final stream = _stream;
    if (stream == null) {
      throw iface.CameraException('Open the camera before recording.');
    }
    final mime = _pickMimeType();
    final options = mime.isEmpty
        ? web.MediaRecorderOptions()
        : web.MediaRecorderOptions(mimeType: mime);
    web.MediaRecorder recorder;
    try {
      recorder = web.MediaRecorder(stream, options);
    } catch (_) {
      throw iface.CameraException(
        'Recording is not supported in this browser — choose a video file '
        'instead.',
      );
    }
    _chunks.clear();
    _mimeType = mime.isEmpty ? 'video/webm' : mime;
    recorder.ondataavailable = (web.BlobEvent event) {
      if (event.data.size > 0) _chunks.add(event.data);
    }.toJS;
    _recorder = recorder;
    _startedAt = DateTime.now();
    try {
      recorder.start(1000);
    } catch (_) {
      _recorder = null;
      throw iface.CameraException('Recording could not start — try again.');
    }
  }

  @override
  Future<iface.CameraRecording?> stopRecording() async {
    final recorder = _recorder;
    if (recorder == null) return null;
    _recorder = null;

    final poster = _grabPoster();
    final stopped = Completer<void>();
    recorder.onstop = (web.Event _) {
      if (!stopped.isCompleted) stopped.complete();
    }.toJS;
    try {
      if (recorder.state != 'inactive') recorder.stop();
    } catch (_) {
      if (!stopped.isCompleted) stopped.complete();
    }
    await stopped.future
        .timeout(const Duration(seconds: 5), onTimeout: () {});

    final type = recorder.mimeType.isNotEmpty ? recorder.mimeType : _mimeType;
    if (_chunks.isEmpty) return null;
    final parts = <JSAny>[];
    for (final chunk in _chunks) {
      parts.add(chunk);
    }
    _chunks.clear();
    final blob = web.Blob(
      parts.toJS,
      web.BlobPropertyBag(type: type),
    );
    final buffer = await blob.arrayBuffer().toDart;
    final bytes = buffer.toDart.asUint8List();
    final elapsed = DateTime.now()
        .difference(_startedAt ?? DateTime.now())
        .inMilliseconds;
    var seconds = (elapsed / 1000).round();
    if (seconds < 1) seconds = 1;
    final baseMime = type.split(';').first.trim();
    return iface.CameraRecording(
      bytes: bytes,
      mimeType: baseMime.isEmpty ? 'video/webm' : baseMime,
      extension: _extensionFor(type),
      durationSeconds: seconds,
      posterBytes: poster,
    );
  }

  @override
  Widget buildPreview() => const HtmlElementView(viewType: _previewViewType);

  @override
  Future<void> dispose() async {
    try {
      final recorder = _recorder;
      if (recorder != null && recorder.state != 'inactive') {
        recorder.stop();
      }
    } catch (_) {
      // Recorder already inactive.
    }
    _recorder = null;
    _chunks.clear();
    final video = _video;
    if (video != null) {
      try {
        video.srcObject = null;
        video.pause();
      } catch (_) {}
    }
    _video = null;
    if (identical(_previewVideo, video)) _previewVideo = null;
    final stream = _stream;
    _stream = null;
    _stopStream(stream);
    _facing = iface.CameraFacing.back;
    _canFlip = false;
  }

  String _pickMimeType() {
    for (final candidate in _mimeCandidates) {
      try {
        if (web.MediaRecorder.isTypeSupported(candidate)) return candidate;
      } catch (_) {}
    }
    return '';
  }

  Uint8List? _grabPoster() {
    final video = _video;
    if (video == null || video.videoWidth == 0) return null;
    try {
      final canvas =
          web.document.createElement('canvas') as web.HTMLCanvasElement;
      canvas.width = video.videoWidth;
      canvas.height = video.videoHeight;
      final ctx = canvas.getContext('2d');
      if (ctx == null) return null;
      (ctx as web.CanvasRenderingContext2D).drawImage(video, 0, 0);
      final dataUrl = canvas.toDataURL('image/jpeg', 0.72.toJS);
      return base64Decode(dataUrl.split(',').last);
    } catch (_) {
      return null;
    }
  }

  static String _extensionFor(String mimeType) {
    final lower = mimeType.toLowerCase();
    if (lower.contains('mp4')) return 'mp4';
    if (lower.contains('quicktime')) return 'mov';
    return 'webm';
  }

  static String _cameraErrorMessage(Object error) {
    final text = error.toString();
    if (text.contains('NotAllowed') ||
        text.contains('Permission') ||
        text.contains('Security')) {
      return 'Camera access was blocked. Allow camera permission for this '
          'site, or choose a video file instead.';
    }
    if (text.contains('NotFound') || text.contains('DevicesNotFound')) {
      return 'No camera was found on this device — choose a video file '
          'instead.';
    }
    if (text.contains('NotReadable') || text.contains('TrackStart')) {
      return 'The camera is busy in another app. Close it and try again, or '
          'choose a video file instead.';
    }
    return 'Could not start the camera — choose a video file instead.';
  }
}
