import 'package:permission_handler/permission_handler.dart';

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

/// Reads the consented device-data categories on this phone and
/// uploads them to `/api/device-data/<category>`.
///
/// Consent is the server record (`/api/device-sharing`): a category
/// that is off, or whose precision is off, is never read. The OS
/// permission is asked for only for a category the user already
/// turned on. Health has no reader yet (no HealthKit / Health
/// Connect integration), so it reports `unsupported` instead of
/// sending anything invented.
class DeviceDataSync {
  final PantheonApi api;
  final Future<Map<String, dynamic>?> Function(String category) _read;
  final Future<bool> Function(String category) _permission;

  DeviceDataSync(
    this.api, {
    Future<Map<String, dynamic>?> Function(String category)? reader,
    Future<bool> Function(String category)? permission,
  })  : _read = reader ?? NativeBridge.instance.readDeviceData,
        _permission = permission ?? _osPermission;

  static Future<bool> _osPermission(String category) async {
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
