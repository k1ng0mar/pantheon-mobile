import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';
import 'native_bridge.dart';
import 'pantheon_api.dart';

/// One category's outcome from a sync pass. The screen shows these
/// verbatim; nothing here claims data was sent unless the server
/// accepted the upload.
class DeviceSyncResult {
  final String category;

  /// sent | off | permission_denied | unsupported | no_data | failed
  final String status;
  final String detail;

  const DeviceSyncResult(this.category, this.status, this.detail);

  String get label => switch (category) {
        'calendar' => 'Calendar',
        'contacts' => 'Contacts',
        'health' => 'Health',
        'location' => 'Location',
        _ => category,
      };
}

/// Outcome of one command-queue drain, in the same spirit as
/// [DeviceSyncResult] so a screen can show it verbatim. Nothing
/// counts as applied unless the native layer answered ok.
class DrainResult {
  /// Commands applied / rejected / never attempted (server-side
  /// failures and entries without an id).
  final int applied;
  final int failed;
  final int skipped;

  const DrainResult(this.applied, this.failed, this.skipped);

  String get detail => '$applied applied, $failed failed, $skipped skipped';
}

/// Reads the consented device-data categories on this phone and
/// uploads them to `/api/device-data/<category>`. The other
/// direction is [drainCommands]: the agent queues a write on the
/// server, this phone applies it and acks it.
///
/// Consent is the server record (`/api/device-sharing`): a category
/// that is off, or whose precision is off, is never read. The OS
/// permission is asked for only for a category the user already
/// turned on. Health has no reader yet (no HealthKit / Health
/// Connect integration), so it reports `unsupported` instead of
/// sending anything invented.
class DeviceDataSync {
  /// Command ids this phone already applied. An ack that never reached the
  /// server leaves the command pending there, so without this the next drain
  /// would create the same event twice. Capped so it cannot grow forever.
  static const _appliedKey = 'device.applied_commands';
  static const _appliedMax = 200;

  final PantheonApi api;
  final Future<Map<String, dynamic>?> Function(String category) _read;
  final Future<bool> Function(String category) _permission;
  final Future<Map<String, dynamic>> Function(
          String category, String action, Map<String, dynamic> params)
      _write;

  /// Opens the live call for a queued voice command; null when
  /// nothing on this build can open it, which fails the command.
  final Future<bool> Function(String reason)? _requestCall;

  DeviceDataSync(
    this.api, {
    Future<Map<String, dynamic>?> Function(String category)? reader,
    Future<bool> Function(String category)? permission,
    Future<Map<String, dynamic>> Function(
            String category, String action, Map<String, dynamic> params)?
        writer,
    Future<bool> Function(String reason)? requestCall,
  })  : _read = reader ?? NativeBridge.instance.readDeviceData,
        _permission = permission ?? _osPermission,
        _write = writer ?? NativeBridge.instance.writeDeviceData,
        _requestCall = requestCall;

  static Future<bool> _osPermission(String category) async {
    // calendarFullAccess covers the write side too: on Android the
    // plugin asks for READ and WRITE calendar together, on iOS full
    // access allows saving events.
    final permission = switch (category) {
      'calendar' => Permission.calendarFullAccess,
      'contacts' => Permission.contacts,
      'location' => Permission.locationWhenInUse,
      _ => null,
    };
    if (permission == null) return false;
    final status = await permission.status;
    if (status.isGranted || status.isLimited) return true;
    final asked = await permission.request();
    return asked.isGranted || asked.isLimited;
  }

  Future<List<DeviceSyncResult>> sync() async {
    final sharing = await api.deviceSharing();
    final results = <DeviceSyncResult>[];
    for (final category in sharing.categories) {
      results.add(await _syncOne(category));
    }
    return results;
  }

  /// Apply what the agent queued for this phone
  /// (`GET /api/device-commands`), oldest first, then ack every
  /// command that was attempted, once each. Entries under `failed`
  /// are the server's own record: they are counted as skipped and
  /// never executed or re-acked. Per-command problems come back in
  /// [DrainResult] and in the ack, so one bad command never stops
  /// the rest of the queue. Only a queue fetch failure throws.
  Future<DrainResult> drainCommands() async {
    final list = await api.deviceCommands();
    final prefs = await SharedPreferences.getInstance();
    final appliedIds =
        (prefs.getStringList(_appliedKey) ?? <String>[]).toSet();
    var applied = 0;
    var failed = 0;
    var skipped = 0;
    final pending = <Map>[];
    final raw = list['commands'];
    if (raw is List) pending.addAll(raw.whereType<Map>());
    final dead = list['failed'];
    if (dead is List) skipped += dead.whereType<Map>().length;
    for (final c in pending) {
      final id = c['id']?.toString() ?? '';
      if (id.isEmpty || c['status'] == 'failed' || appliedIds.contains(id)) {
        // An id already applied here is one whose ack got lost: the server
        // still thinks it is pending, so running it again would duplicate
        // the event.
        skipped++;
        continue;
      }
      final rawParams = c['params'];
      final params = rawParams is Map
          ? rawParams.cast<String, dynamic>()
          : <String, dynamic>{};
      String? error;
      try {
        final category = c['category']?.toString() ?? '';
        if (category == 'voice') {
          // No native write and no OS permission check here: the mic
          // permission is asked by VoiceScreen itself.
          final handler = _requestCall;
          if (c['action']?.toString() != 'request_call') {
            error = 'unknown voice action';
          } else if (handler == null) {
            error = 'no call handler';
          } else if (!await handler(params['reason']?.toString() ?? '')) {
            error = 'call did not open';
          }
        } else if (!await _permission(category)) {
          error = 'permission_denied';
        } else {
          final res = await _write(
              category, c['action']?.toString() ?? '', params);
          if (res['ok'] != true) {
            error = res['error']?.toString() ?? 'write failed';
          }
        }
      } catch (e) {
        error = '$e';
      }
      if (error == null) {
        // Recorded before the ack on purpose: if the ack is what fails, this
        // is the only thing standing between the user and a double entry.
        appliedIds.add(id);
        final kept = appliedIds.length > _appliedMax
            ? appliedIds.toList().sublist(appliedIds.length - _appliedMax)
            : appliedIds.toList();
        try {
          await prefs.setStringList(_appliedKey, kept);
        } catch (_) {
          // Local persistence failing is not a reason to drop the write.
        }
      }
      try {
        await api.ackDeviceCommand(id, error == null, error: error);
      } catch (_) {
        // Ack lost: the server keeps the command pending and the next
        // drain runs it again, so the event can end up twice. The rest
        // of the queue still drains.
      }
      if (error == null) {
        applied++;
      } else {
        failed++;
      }
    }
    return DrainResult(applied, failed, skipped);
  }

  Future<DeviceSyncResult> _syncOne(SharingCategory category) async {
    final name = category.name;
    if (!category.enabled || category.precision == 'off') {
      return DeviceSyncResult(name, 'off', 'sharing is off, nothing read');
    }
    if (name == 'health') {
      return DeviceSyncResult(
          name, 'unsupported', 'no health reader in this build, nothing sent');
    }
    if (!await _permission(name)) {
      return DeviceSyncResult(
          name, 'permission_denied', 'OS permission not granted');
    }
    final Map<String, dynamic>? payload;
    try {
      payload = await _read(name);
    } catch (e) {
      return DeviceSyncResult(name, 'failed', 'read failed: $e');
    }
    if (payload == null) {
      return DeviceSyncResult(
          name, 'unsupported', 'no reader on this platform');
    }
    final error = payload['error']?.toString();
    if (error != null && error.isNotEmpty) {
      return DeviceSyncResult(
          name, error == 'no_fix' ? 'no_data' : 'failed', error);
    }
    final shaped = _shape(name, category.precision, payload);
    try {
      await api.uploadDeviceData(name, shaped);
    } catch (e) {
      return DeviceSyncResult(name, 'failed', 'upload failed: $e');
    }
    final count = (shaped['items'] as List?)?.length;
    return DeviceSyncResult(
      name,
      'sent',
      count != null ? '$count items sent' : 'sent',
    );
  }

  /// Precision is applied here, before upload, so coarse data never
  /// leaves the phone at full resolution: area location is rounded
  /// to about a kilometre.
  Map<String, dynamic> _shape(
      String category, String precision, Map<String, dynamic> payload) {
    final out = Map<String, dynamic>.of(payload);
    out['precision'] = precision;
    out['read_ms'] = DateTime.now().millisecondsSinceEpoch;
    if (category == 'location' && precision == 'area') {
      for (final key in ['latitude', 'longitude']) {
        final value = out[key];
        if (value is num) {
          out[key] = (value * 100).round() / 100;
        }
      }
      out.remove('accuracy_m');
    }
    return out;
  }
}
