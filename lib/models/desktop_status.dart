/// Bot Screen desktop status (`GET /api/desktop/status`).
/// Backend: `pantheon-dashboard/src/desktop.rs`. `controller` is null when
/// no human holds the takeover lease; `takenSince` is null unless taken.
///
/// `state` is the driver approval rung: `disabled`, `unavailable`,
/// `not_installed`, `unapproved`, `approved`, or `streaming`, with
/// `detail` / `nextStep` naming the honest next move and `launch`
/// showing exactly what approval would run. An older backend sends no
/// `state`; that reads as `unknown` rather than guessing a rung.
class DesktopStatus {
  final bool enabled;
  final String driver;
  final String state;
  final bool installed;
  final bool approved;
  final bool streaming;
  final String? detail;
  final String? nextStep;
  final String? launch;
  final String? controller;
  final int viewers;
  final DateTime? takenSince;

  DesktopStatus({
    required this.enabled,
    required this.driver,
    this.state = 'unknown',
    this.installed = false,
    this.approved = false,
    this.streaming = false,
    this.detail,
    this.nextStep,
    this.launch,
    this.controller,
    required this.viewers,
    this.takenSince,
  });

  factory DesktopStatus.fromJson(Map<String, dynamic> j) {
    final enabled = j['enabled'] as bool? ?? false;
    final viewers = (j['viewers'] as num?)?.toInt() ?? 0;
    return DesktopStatus(
      enabled: enabled,
      driver: j['driver'] as String? ?? 'unknown',
      state: j['state'] as String? ??
          (!enabled
              ? 'disabled'
              : viewers > 0
                  ? 'streaming'
                  : 'unknown'),
      installed: j['installed'] as bool? ?? false,
      approved: j['approved'] as bool? ?? false,
      streaming: j['streaming'] as bool? ?? viewers > 0,
      detail: j['detail'] as String?,
      nextStep: j['next_step'] as String?,
      launch: j['launch'] as String?,
      controller: j['controller'] as String?,
      viewers: viewers,
      takenSince: j['taken_since'] is String
          ? DateTime.tryParse(j['taken_since'] as String)
          : null,
    );
  }

  /// True when a human currently holds the takeover lease.
  bool get taken => controller != null && controller!.isNotEmpty;

  /// The stream can be opened: the driver is approved (or already
  /// streaming to someone). `unknown` is an older backend that cannot
  /// say; trying is the only way to learn, and a refusal reloads this.
  bool get canWatch =>
      state == 'approved' || state == 'streaming' || state == 'unknown';

  /// Takeover needs an approved driver: a lease over a driver that
  /// cannot run is fake control. An older backend cannot prove the
  /// rung, so it does not get to offer takeover on a guess.
  bool get canTakeOver => state == 'approved' || state == 'streaming';
}

/// Result of `POST /api/desktop/takeover`: the lease the client must
/// present on input/heartbeat/release.
class DesktopTakeover {
  final String leaseId;
  final int expiresIn;

  DesktopTakeover({required this.leaseId, required this.expiresIn});

  factory DesktopTakeover.fromJson(Map<String, dynamic> j) {
    return DesktopTakeover(
      leaseId: j['lease_id'] as String? ?? '',
      // The backend sends expires_in_ms; expires_in was the old guess.
      expiresIn: (j['expires_in_ms'] as num?)?.toInt() ??
          (j['expires_in'] as num?)?.toInt() ??
          0,
    );
  }
}
