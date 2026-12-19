import 'package:camera/camera.dart';

/// Picks the default camera for recording: the rear (`back`) lens first.
///
/// Falls back to the first available camera only when the device reports no
/// back-facing camera at all.
CameraDescription pickDefaultCamera(List<CameraDescription> cameras) {
  if (cameras.isEmpty) {
    throw ArgumentError.value(cameras, 'cameras', 'must not be empty');
  }
  for (final camera in cameras) {
    if (camera.lensDirection == CameraLensDirection.back) return camera;
  }
  return cameras.first;
}

/// Picks the camera to use after the user taps Flip.
///
/// Prefers the opposite lens direction from [current]. Returns null when the
/// device has no other camera to switch to.
CameraDescription? pickFlipCamera(
  List<CameraDescription> cameras,
  CameraDescription current,
) {
  final wantFront = current.lensDirection != CameraLensDirection.front;
  for (final camera in cameras) {
    if (camera.name == current.name) continue;
    if (wantFront && camera.lensDirection == CameraLensDirection.front) {
      return camera;
    }
    if (!wantFront && camera.lensDirection == CameraLensDirection.back) {
      return camera;
    }
  }
  // Devices with only external/unknown lenses: use any other camera.
  for (final camera in cameras) {
    if (camera.name != current.name) return camera;
  }
  return null;
}
