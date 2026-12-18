import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../supabase/supabase_config.dart';
import 'media_duration_probe.dart';
import 'read_file_bytes.dart';
import 'video_duration_probe.dart';
import 'video_thumbnail.dart';

/// The strict highlight-reel cap: videos longer than this are rejected so
/// scouts can review concise clips before committing to a live session.
const Duration maxVideoDuration = Duration(minutes: 3);

/// Outcome of a successful media pick + upload.
class MediaUploadResult {
  const MediaUploadResult({
    required this.publicUrl,
    required this.platform,
    required this.mediaKind,
    this.durationSeconds,
    this.previewBytes,
    this.posterUrl,
  });

  /// Public CDN URL stored into `feed_posts.media_url`.
  final String publicUrl;

  /// Storage tag persisted into `feed_posts.media_platform`
  /// ('radar-video' / 'radar-image').
  final String platform;

  /// Persisted into `feed_posts.media_kind`
  /// ('device_video' / 'device_photo').
  final String mediaKind;

  /// Video length in seconds (≤ 180). Null for images.
  final int? durationSeconds;

  /// Public CDN URL of the video's persisted poster frame — rendered by
  /// the feed hero as the video's thumbnail. Null for photos, for clips
  /// whose poster could not be captured, or when the poster upload failed
  /// (best-effort; the clip itself is the content).
  final String? posterUrl;

  /// Decoded image bytes for the composer's visual preview card — the
  /// picked image itself, or a poster frame grabbed from the video. Null
  /// when no preview could be produced (VM video probe, demo mode); the
  /// UI then falls back to an icon placeholder. Never persisted — the feed
  /// renders the uploaded CDN URL instead.
  final Uint8List? previewBytes;
}

/// A media file the user picked, validated and read — everything needed
/// for the composer's visual preview and the subsequent storage upload.
class PickedMedia {
  const PickedMedia({
    required this.file,
    required this.bytes,
    required this.isVideo,
    required this.durationSeconds,
    required this.previewBytes,
  });

  /// The platform file handle (name, extension, size).
  final PlatformFile file;

  /// The full file payload to push to Supabase Storage.
  final Uint8List bytes;

  /// True for device video, false for device photo.
  final bool isVideo;

  /// Video length in seconds (≤ 180) — probed exactly on web (DOM metadata)
  /// and on IO (MP4 mvhd box). Null for images and only when the platform
  /// could not decode the length (the IO size guard applies instead).
  final int? durationSeconds;

  /// Decoded image bytes for the composer's preview card — the picked
  /// image, or a poster frame from the video. Null when none was captured.
  final Uint8List? previewBytes;
}

/// Exception carrying a user-facing reason (e.g. the 3-minute rule).
class MediaUploadException implements Exception {
  MediaUploadException(this.reason);
  final String reason;
  @override
  String toString() => reason;
}

/// A validated media upload that could not reach storage because of a
/// transport failure — kept intact for the outbox so the whole publish
/// (media + post) replays automatically when connectivity returns.
class PendingMediaUpload {
  const PendingMediaUpload({
    required this.media,
    required this.objectName,
    required this.mediaPlatform,
    required this.mediaKind,
    required this.durationSeconds,
  });

  /// The picked file + bytes, still in memory from the pick.
  final PickedMedia media;

  /// Deterministic storage path from the failed attempt — reused on replay
  /// so a timed-out-but-landed upload collides (upsert) instead of
  /// duplicating.
  final String objectName;
  final String mediaPlatform;
  final String mediaKind;
  final int? durationSeconds;
}

/// Transport-class upload failure carrying the pending upload for the
/// outbox. The composer treats it as "the publish can still queue" rather
/// than a hard error.
class MediaUploadRetryableException extends MediaUploadException {
  MediaUploadRetryableException(super.reason, this.pending);
  final PendingMediaUpload pending;
}

/// Device media uploads → Supabase Storage (`feed-media` bucket, public).
///
/// * Video: hard [maxVideoDuration] limit of 3 minutes, probed exactly on
///   every platform — web decodes the blob's DOM metadata, IO reads the
///   MP4 `moov/mvhd` box — plus a 200 MB IO size guard for containers the
///   probe cannot read.
/// * Images: jpg/png/webp up to 10 MB.
/// * Offline/demo mode: no storage backend — the caller posts caption-only.
///
/// Every failure path throws [MediaUploadException] with an actionable,
/// user-facing reason — never a bare transport dump and never a silent
/// fallthrough to a caption-only post.
class MediaUploadService {
  MediaUploadService._();
  static final MediaUploadService instance = MediaUploadService._();

  static const _bucket = 'feed-media';
  static const _maxImageBytes = 10 * 1024 * 1024;
  static const _maxIoVideoBytes = 200 * 1024 * 1024;

  /// Hard deadline for one storage round-trip. A hung upload must fail
  /// with a clear message instead of spinning the composer forever.
  static const _uploadTimeout = Duration(seconds: 60);

  /// Opens the device picker, applies the validation rules and uploads.
  /// Returns null only when the user cancels the picker or demo mode is
  /// active; every failure surfaces as [MediaUploadException].
  Future<MediaUploadResult?> pickAndUpload({bool video = true}) async {
    final picked = await pick(video: video);
    if (picked == null) return null;
    return upload(picked);
  }

  /// Stage 1 of the upload flow: opens the device picker, applies the
  /// validation rules, reads the bytes and captures a preview image for
  /// the composer's visual card. The upload has NOT happened yet.
  ///
  /// Returns null when the user cancels the picker, or in demo mode (no
  /// storage backend to upload to — the caller posts caption-only, so the
  /// picker is not even opened); every failure surfaces as
  /// [MediaUploadException].
  Future<PickedMedia?> pick({bool video = true, bool allowOffline = false}) async {
    if (!SupabaseConfig.available && !allowOffline) {
      // Demo mode: keep the post local-only (no storage backend).
      debugPrint('[Media] demo mode — skipping media pick');
      return null;
    }
    final List<PlatformFile> pickedFiles;
    try {
      final picked = await FilePicker.platform.pickFiles(
        type: video ? FileType.video : FileType.image,
        // Web must hold the bytes (probe + upload); IO streams from the path.
        withData: kIsWeb,
      );
      pickedFiles = picked?.files ?? const <PlatformFile>[];
    } catch (e) {
      // e.g. MissingPluginException in a wrapper webview — the picker is
      // unavailable, which previously fell through as a silent cancel.
      debugPrint('[Media] picker failed: $e');
      throw MediaUploadException(
        'The file picker is unavailable on this device/browser — paste a '
        'video or image link instead.',
      );
    }
    final file = pickedFiles.isEmpty ? null : pickedFiles.first;
    if (file == null) return null; // User cancelled.

    if (video) {
      if (kIsWeb) {
        // Duration is validated during the byte-read step below (single
        // probe shared between validation and metadata).
      } else if (file.size > _maxIoVideoBytes) {
        // Mobile/desktop fallback: 200 MB at typical phone bitrates ≈ >3 min.
        throw MediaUploadException(
          'That video is too large — keep highlight reels to '
          '${maxVideoDuration.inMinutes} minutes or less.',
        );
      }
    } else {
      if (file.size > _maxImageBytes) {
        throw MediaUploadException('Images must be under 10 MB.');
      }
    }

    Uint8List? bytes;
    try {
      bytes = await readFileBytes(file);
    } catch (e) {
      debugPrint('[Media] reading "${file.name}" failed: $e');
      throw MediaUploadException(
          'Could not read "${file.name}" — the file may have moved. '
          'Pick it again.');
    }
    if (bytes == null) {
      throw MediaUploadException(
          'Could not read "${file.name}" (${(file.size / (1024 * 1024))
                  .toStringAsFixed(1)} MB) — the file may have moved. '
          'Pick it again.');
    }

    // Visual preview for the composer card: the image itself, or a poster
    // frame from the video — canvas frame-grab on web, native extraction on
    // mobile (null → UI shows a video placeholder).
    Uint8List? previewBytes;
    double? probed;
    if (video && kIsWeb) {
      final probe = await probeWebVideo(file);
      probed = probe.durationSeconds;
      previewBytes = probe.frameBytes;
      if (probed == null) {
        throw MediaUploadException(
            'Could not read the video length — please pick it again.');
      }
      if (probed > maxVideoDuration.inSeconds) {
        throw MediaUploadException(
          'Videos must be ${maxVideoDuration.inMinutes} minutes or shorter '
          '— scouts review quick highlights first. This clip is '
          '${(probed / 60).toStringAsFixed(1)} min.',
        );
      }
    } else if (video) {
      // Mobile/desktop: exact duration from the MP4 container metadata —
      // previously the 3-minute rule was only enforced on web and long
      // clips silently uploaded from phones. Null (unparsable container,
      // e.g. WebM) → keep the 200 MB size guard as the fallback check.
      probed = mp4DurationSeconds(bytes);
      if (probed != null && probed > maxVideoDuration.inSeconds) {
        throw MediaUploadException(
          'Videos must be ${maxVideoDuration.inMinutes} minutes or shorter '
          '— scouts review quick highlights first. This clip is '
          '${(probed / 60).toStringAsFixed(1)} min.',
        );
      }
      // Native poster-frame extractor (null → placeholder card).
      previewBytes = await extractNativeVideoFrame(file);
    } else {
      previewBytes = bytes;
    }

    return PickedMedia(
      file: file,
      bytes: bytes,
      isVideo: video,
      durationSeconds: probed?.ceil(),
      previewBytes: previewBytes,
    );
  }

  /// Stage 2 of the upload flow: pushes a previously [pick]ed media file to
  /// Supabase Storage and returns the CDN URL the feed card renders.
  ///
  /// Throws [MediaUploadException] on every failure path with an actionable
  /// user-facing reason.
  Future<MediaUploadResult> upload(PickedMedia media) async {
    final bytes = media.bytes;
    final file = media.file;
    final video = media.isVideo;
    final probedSeconds = media.durationSeconds?.toDouble();
    final previewBytes = media.previewBytes;

    final client = SupabaseConfig.client;
    final ext = (file.extension ?? (video ? 'mp4' : 'jpg')).toLowerCase();
    final uid = client.auth.currentUser?.id ?? 'anon';
    final objectName = '$uid/${DateTime.now().millisecondsSinceEpoch}.$ext';
    final durationSeconds = video ? probedSeconds?.ceil() : null;
    final platformLabel = video
        ? (durationSeconds != null
            ? 'device video · ${durationSeconds ~/ 60}:${(durationSeconds % 60).toString().padLeft(2, '0')}'
            : 'device video')
        : 'device photo';
    PendingMediaUpload pendingFor(String reason) => PendingMediaUpload(
          media: media,
          objectName: objectName,
          mediaPlatform: platformLabel,
          mediaKind: video ? 'device_video' : 'device_photo',
          durationSeconds: durationSeconds,
        );

    try {
      await client.storage.from(_bucket).uploadBinary(
            objectName,
            bytes,
            fileOptions: const FileOptions(cacheControl: '3600', upsert: false),
          ).timeout(_uploadTimeout, onTimeout: () {
        throw MediaUploadException(
          'The upload took too long — check your connection (or switch to '
          'Wi-Fi) and try a shorter clip.',
        );
      });
    } on MediaUploadException catch (e) {
      // The only MediaUploadException thrown in this scope is the timeout
      // above — a transport failure, so the publish can still queue.
      throw MediaUploadRetryableException(e.reason, pendingFor(e.reason));
    } on StorageException catch (e) {
      final reason = _storageFailureMessage(e, file.size);
      if (_storageFailureIsRetryable(e)) {
        throw MediaUploadRetryableException(reason, pendingFor(reason));
      }
      throw MediaUploadException(reason);
    } catch (e) {
      // Transport-level failure (SocketException, ClientException, …) —
      // previously this escaped as a bare dump or vanished silently.
      debugPrint('[Media] upload of "$objectName" failed: $e');
      throw MediaUploadRetryableException(
        'Upload failed — the server could not be reached. Check your '
        'connection and try again; the post text is kept.',
        pendingFor('transport failure'),
      );
    }

    // Poster frame alongside the clip — best-effort, never fatal.
    final posterUploaded = await _uploadPoster(objectName, media);

    return MediaUploadResult(
      publicUrl: client.storage.from(_bucket).getPublicUrl(objectName),
      platform: video ? 'radar-video' : 'radar-image',
      mediaKind: video ? 'device_video' : 'device_photo',
      durationSeconds: durationSeconds,
      previewBytes: previewBytes,
      posterUrl: video && posterUploaded
          ? client.storage.from(_bucket).getPublicUrl(
              posterObjectNameFor(objectName))
          : null,
    );
  }

  /// Outbox replay leg: pushes a previously failed upload to its
  /// pre-computed storage path. Upsert semantics — a timed-out-but-landed
  /// first attempt collides on the same object instead of duplicating.
  /// Throws [MediaUploadRetryableException] (carrying [pending] back) while
  /// the transport is still down so the caller keeps everything staged;
  /// [MediaUploadException] for definitive rejections (drop from the
  /// outbox — replaying would fail identically).
  Future<MediaUploadResult> uploadPending(PendingMediaUpload pending) async {
    final media = pending.media;
    final client = SupabaseConfig.client;
    var posterUploaded = false;
    try {
      await client.storage.from(_bucket).uploadBinary(
            pending.objectName,
            media.bytes,
            fileOptions: const FileOptions(cacheControl: '3600', upsert: true),
          ).timeout(_uploadTimeout, onTimeout: () {
        throw MediaUploadException(
          'The upload took too long — check your connection (or switch to '
          'Wi-Fi) and try a shorter clip.',
        );
      });
      // Poster frame (same object name the live path computes — see
      // [posterObjectNameFor] — so replay lands on the exact same object).
      posterUploaded = await _uploadPoster(pending.objectName, media);
    } on MediaUploadException catch (e) {
      throw MediaUploadRetryableException(e.reason, pending);
    } on StorageException catch (e) {
      final reason = _storageFailureMessage(e, media.file.size);
      if (_storageFailureIsRetryable(e)) {
        throw MediaUploadRetryableException(reason, pending);
      }
      throw MediaUploadException(reason);
    } catch (e) {
      debugPrint(
          '[Media] pending upload of "${pending.objectName}" failed: $e');
      throw MediaUploadRetryableException(
        'Upload failed — the server could not be reached. Check your '
        'connection and try again; the post text is kept.',
        pending,
      );
    }
    return MediaUploadResult(
      publicUrl: client.storage.from(_bucket).getPublicUrl(pending.objectName),
      platform: media.isVideo ? 'radar-video' : 'radar-image',
      mediaKind: pending.mediaKind,
      durationSeconds: pending.durationSeconds,
      previewBytes: media.previewBytes,
      posterUrl: media.isVideo && posterUploaded
          ? client.storage.from(_bucket).getPublicUrl(
              posterObjectNameFor(pending.objectName))
          : null,
    );
  }

  /// Deterministic storage path of a video's poster frame, derived from the
  /// clip's object name. Shared by the live upload and the outbox replay so
  /// both legs land on the same object. Exposed for tests.
  @visibleForTesting
  static String posterObjectNameFor(String videoObjectName) =>
      '$videoObjectName.jpg';

  /// Pushes the captured poster frame next to its clip. Best-effort by
  /// design: a failed poster must never fail the post — the clip itself is
  /// the content, the poster is a rendering optimization (the hero falls
  /// back to the placeholder treatment). Returns whether the poster is
  /// actually in storage, so callers never persist a URL for a missing
  /// object.
  Future<bool> _uploadPoster(
      String videoObjectName, PickedMedia media) async {
    final posterBytes = media.previewBytes;
    if (!media.isVideo || posterBytes == null || posterBytes.isEmpty) {
      return false;
    }
    final posterName = posterObjectNameFor(videoObjectName);
    try {
      await SupabaseConfig.client.storage.from(_bucket).uploadBinary(
            posterName,
            posterBytes,
            fileOptions: const FileOptions(
                cacheControl: '31536000', contentType: 'image/jpeg'),
          ).timeout(_uploadTimeout, onTimeout: () {
        throw MediaUploadException('poster upload timed out');
      });
      return true;
    } catch (e) {
      debugPrint('[Media] poster upload for "$videoObjectName" failed: $e');
      return false;
    }
  }

  /// Maps a Supabase Storage failure to a specific, actionable message —
  /// never a bare "Upload failed: status" dump. Exposed for tests.
  @visibleForTesting
  static String storageFailureMessage(StorageException e, int fileSizeBytes) =>
      instance._storageFailureMessage(e, fileSizeBytes);

  /// Whether a storage failure is a transport-class problem worth queuing
  /// (offline/stalled → status 0, or a 5xx). 4xx rejections (size, storage
  /// rules, conflicts) would fail identically on retry. Exposed for tests.
  @visibleForTesting
  static bool storageFailureIsRetryable(StorageException e) =>
      instance._storageFailureIsRetryable(e);

  bool _storageFailureIsRetryable(StorageException e) {
    final status = int.tryParse(e.statusCode ?? '') ?? 0;
    return status == 0 || status >= 500;
  }

  String _storageFailureMessage(StorageException e, int fileSizeBytes) {
    // storage_client surfaces the HTTP status as a string (or null when
    // the request never got a response — i.e. offline / stalled).
    final status = int.tryParse(e.statusCode ?? '') ?? 0;
    if (status == 413) {
      return 'That file is too large for the server '
              '(${(fileSizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB) — '
              'use a shorter clip or smaller image.';
    }
    if (status == 403) {
      return 'Upload rejected: the media storage rules denied it. Your '
              'session may have expired — reopen the app and try again.';
    }
    if (status == 409 || e.message.toLowerCase().contains('exists')) {
      return 'An upload with that name already exists — wait a second and '
              'try again.';
    }
    if (status == 0) {
      return 'Upload failed — the media server could not be reached. Check '
              'your connection and try again.';
    }
    return 'Upload failed (${e.statusCode ?? 'unknown status'}): '
        '${e.message}';
  }
}
