/// A Pi-backed "Talent Watcher" bounty: a scout posts escrowed Pi for a
/// live tactical stream; a local videographer accepts and gets released
/// the escrow upon broadcast completion.
///
/// Lifecycle: open → funded (escrow paid) → accepted (streamer assigned)
/// → live → completed. Cancelled/disputed are terminal failure paths.
/// The state machine is enforced by the `enforce_bounty_lifecycle` trigger
/// and release is poster-only via the `release_bounty` SECURITY DEFINER RPC.
class StreamBounty {
  StreamBounty({
    required this.id,
    required this.posterProfileId,
    required this.posterName,
    required this.title,
    required this.brief,
    required this.areaName,
    required this.amountPi,
    required this.durationMinutes,
    required this.status,
    required this.createdAt,
    this.venueName,
    this.latitude,
    this.longitude,
    this.venueLatitude,
    this.venueLongitude,
    this.kickoffAt,
    this.streamerProfileId,
    this.streamerName,
    this.streamUrl,
    this.watchedMinutes = 0,
    this.completedAt,
    this.jerseyColor,
    this.jerseyNumber,
    this.matchPeriod,
    this.maxSubmissions = 3,
    this.submissionCount = 0,
    this.releaseRequestedAt,
  });

  final String id;
  final String posterProfileId;
  final String posterName;
  final String title;
  final String brief;

  /// Coarse area label (e.g. "Limbe — Omnisport Annex").
  final String areaName;
  final String? venueName;
  final double? latitude;
  final double? longitude;

  /// Exact pitch pin set by the poster; the GPS check-in geofences against it.
  final double? venueLatitude;
  final double? venueLongitude;
  final double amountPi;

  /// Requested stream length in minutes (e.g. a 90-minute match).
  final int durationMinutes;
  final DateTime? kickoffAt;

  /// open | funded | accepted | live | completed | cancelled | disputed
  final String status;
  final String? streamerProfileId;
  final String? streamerName;

  /// The streamer's published link (Pi Media / YouTube live / external).
  final String? streamUrl;
  final int watchedMinutes;
  final DateTime? completedAt;
  final DateTime createdAt;

  /// Pre-submit capture metadata confirmed by the camera operator.
  final String? jerseyColor;
  final String? jerseyNumber;
  final String? matchPeriod;

  /// How many camera operators the poster needs before the gig is full.
  final int maxSubmissions;

  /// Confirmed uploads attached to this escrow so far.
  final int submissionCount;

  /// When the assigned operator asked the scout to release the escrow.
  final DateTime? releaseRequestedAt;

  /// True once the operator has asked for escrow release.
  bool get hasRequestedRelease => releaseRequestedAt != null;

  bool get isFunded =>
      status == 'funded' || status == 'accepted' || status == 'live';
  bool get isOpen => status == 'open';
  bool get isLive => status == 'live';
  bool get isClosed =>
      status == 'completed' || status == 'cancelled' || status == 'disputed';

  /// True when the bounty has all the submissions it can take for now.
  bool get isFull =>
      !isClosed && maxSubmissions > 0 && submissionCount >= maxSubmissions;

  /// True when a camera operator has already claimed this gig.
  bool get isClaimed => status == 'accepted' || status == 'live';

  /// True when the bounty still needs a camera operator.
  bool get needsCoverage => !isClosed && !isFull && !isClaimed;

  /// True when the recorder confirmed structured capture metadata.
  bool get hasCaptureMetadata =>
      (jerseyColor ?? '').trim().isNotEmpty &&
      (jerseyNumber ?? '').trim().isNotEmpty &&
      (matchPeriod ?? '').trim().isNotEmpty;

  String get statusLabel => switch (status) {
        'open' => 'Awaiting funding',
        'funded' => 'Funded · open to streamers',
        'accepted' => 'Streamer assigned',
        'live' => 'LIVE',
        'completed' => 'Paid out',
        'cancelled' => 'Cancelled',
        'disputed' => 'In review',
        _ => status,
      };

  StreamBounty copyWith({
    String? status,
    String? streamerProfileId,
    String? streamerName,
    String? streamUrl,
    String? jerseyColor,
    String? jerseyNumber,
    String? matchPeriod,
    int? maxSubmissions,
    int? submissionCount,
    DateTime? releaseRequestedAt,
  }) =>
      StreamBounty(
        id: id,
        posterProfileId: posterProfileId,
        posterName: posterName,
        title: title,
        brief: brief,
        areaName: areaName,
        amountPi: amountPi,
        durationMinutes: durationMinutes,
        status: status ?? this.status,
        createdAt: createdAt,
        venueName: venueName,
        latitude: latitude,
        longitude: longitude,
        venueLatitude: venueLatitude,
        venueLongitude: venueLongitude,
        kickoffAt: kickoffAt,
        streamerProfileId: streamerProfileId ?? this.streamerProfileId,
        streamerName: streamerName ?? this.streamerName,
        streamUrl: streamUrl ?? this.streamUrl,
        watchedMinutes: watchedMinutes,
        completedAt: completedAt,
        jerseyColor: jerseyColor ?? this.jerseyColor,
        jerseyNumber: jerseyNumber ?? this.jerseyNumber,
        matchPeriod: matchPeriod ?? this.matchPeriod,
        maxSubmissions: maxSubmissions ?? this.maxSubmissions,
        submissionCount: submissionCount ?? this.submissionCount,
        releaseRequestedAt: releaseRequestedAt ?? this.releaseRequestedAt,
      );

  factory StreamBounty.fromJson(Map<String, Object?> json) {
    String? str(Object? v) {
      final s = v?.toString();
      return (s == null || s.isEmpty) ? null : s;
    }

    return StreamBounty(
      id: (json['id'] ?? '').toString(),
      posterProfileId: (json['poster_profile_id'] ?? '').toString(),
      posterName: (json['poster_name'] ?? 'Unknown').toString(),
      title: (json['title'] ?? 'Bounty').toString(),
      brief: (json['brief'] ?? '').toString(),
      areaName: (json['area_name'] ?? 'Global').toString(),
      venueName: str(json['venue_name']),
      latitude: (json['latitude'] as num?)?.toDouble(),
      longitude: (json['longitude'] as num?)?.toDouble(),
      venueLatitude: (json['venue_latitude'] as num?)?.toDouble(),
      venueLongitude: (json['venue_longitude'] as num?)?.toDouble(),
      amountPi: (json['amount_pi'] as num?)?.toDouble() ?? 0,
      durationMinutes: (json['duration_minutes'] as num?)?.toInt() ?? 90,
      kickoffAt:
          DateTime.tryParse(json['kickoff_at']?.toString() ?? '')?.toLocal(),
      status: (json['status'] ?? 'open').toString(),
      streamerProfileId: str(json['streamer_profile_id']),
      streamerName: str(json['streamer_name']),
      streamUrl: str(json['stream_url']),
      watchedMinutes: (json['watched_minutes'] as num?)?.toInt() ?? 0,
      jerseyColor: str(json['jersey_color']),
      jerseyNumber: str(json['jersey_number']),
      matchPeriod: str(json['match_period']),
      maxSubmissions:
          (json['max_submissions'] as num?)?.toInt() ?? 3,
      submissionCount:
          (json['submission_count'] as num?)?.toInt() ?? 0,
      releaseRequestedAt:
          DateTime.tryParse(json['release_requested_at']?.toString() ?? '')
              ?.toLocal(),
      completedAt: DateTime.tryParse(json['completed_at']?.toString() ?? '')
          ?.toLocal(),
      createdAt:
          DateTime.tryParse(json['created_at']?.toString() ?? '')?.toLocal() ??
              DateTime.now(),
    );
  }
}
