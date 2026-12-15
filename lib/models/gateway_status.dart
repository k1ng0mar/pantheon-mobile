class GatewayStatus {
  final String detected;
  final String? installed;
  final bool running;

  GatewayStatus(
      {required this.detected, this.installed, required this.running});

  factory GatewayStatus.fromJson(Map<String, dynamic> j) => GatewayStatus(
        detected: j['detected'] as String? ?? 'unknown',
        installed: j['installed'] as String?,
        running: j['running'] as bool? ?? false,
      );
}

/// One channel from `GET /api/health/channels`: the gateway daemon's
/// own report. `state` is connected | degraded | dead; `stale` means
/// the daemon stopped reporting, so the state may be out of date.
class ChannelHealth {
  final String name;
  final String state;
  final String? lastError;
  final int? lastSuccessMs;
  final int consecutiveFailures;
  final int? updatedMs;
  final bool stale;

  const ChannelHealth({
    required this.name,
    required this.state,
    this.lastError,
    this.lastSuccessMs,
    this.consecutiveFailures = 0,
    this.updatedMs,
    this.stale = false,
  });

  factory ChannelHealth.fromJson(Map<String, dynamic> j) => ChannelHealth(
        name: j['name']?.toString() ?? 'channel',
        state: j['state']?.toString() ?? 'unknown',
        lastError: (j['last_error']?.toString() ?? '').isEmpty
            ? null
            : j['last_error'].toString(),
        lastSuccessMs: (j['last_success_ms'] as num?)?.toInt(),
        consecutiveFailures: (j['consecutive_failures'] as num?)?.toInt() ?? 0,
        updatedMs: (j['updated_ms'] as num?)?.toInt(),
        stale: j['stale'] == true,
      );

  String get label => stale
      ? 'Stale report'
      : switch (state) {
          'connected' => 'Healthy',
          'degraded' => 'Degraded',
          'dead' => 'Down',
          _ => state,
        };
}
