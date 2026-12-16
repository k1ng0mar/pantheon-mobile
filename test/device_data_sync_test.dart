import 'package:flutter_test/flutter_test.dart';

import 'package:pantheon_mobile/models/models.dart';
import 'package:pantheon_mobile/services/device_data_sync.dart';
import 'package:pantheon_mobile/services/pantheon_api.dart';

class _FakeApi extends PantheonApi {
  _FakeApi(this.sharing) : super(baseUrl: 'http://localhost', token: 't');

  final DeviceSharing sharing;
  final uploads = <String, Map<String, dynamic>>{};

  @override
  Future<DeviceSharing> deviceSharing() async => sharing;

  @override
  Future<Map<String, dynamic>> uploadDeviceData(
      String category, Map<String, dynamic> payload) async {
    uploads[category] = payload;
    return {'ok': true, 'category': category};
  }
}

DeviceSharing _sharing(Map<String, (bool, String)> state) =>
    DeviceSharing.fromJson({
      'categories': {
        for (final name in DeviceSharing.order)
          name: {
            'enabled': state[name]?.$1 ?? false,
            'precision':
                state[name]?.$2 ?? (name == 'location' ? 'area' : 'full'),
            'retention': '30_days',
          },
      },
    });

void main() {
  test('only consented categories are read and uploaded', () async {
    final api = _FakeApi(_sharing({
      'calendar': (true, 'full'),
      'location': (true, 'area'),
      'health': (true, 'full'),
    }));
    final read = <String>[];
    final sync = DeviceDataSync(
      api,
      permission: (_) async => true,
      reader: (category) async {
        read.add(category);
        return switch (category) {
          'calendar' => {
              'items': [
                {'title': 'Standup'}
              ]
            },
          'location' => {
              'latitude': 10.123456,
              'longitude': 7.654321,
              'accuracy_m': 5.0,
            },
          _ => null,
        };
      },
    );
    final results = await sync.sync();
    final byName = {for (final r in results) r.category: r};
    expect(byName['calendar']!.status, 'sent');
    expect(byName['contacts']!.status, 'off');
    expect(byName['health']!.status, 'unsupported');
    expect(byName['location']!.status, 'sent');
    expect(read, ['calendar', 'location'],
        reason: 'off and health categories are never read');
    expect(api.uploads.keys, containsAll(['calendar', 'location']));
    // Area precision is rounded before upload, accuracy dropped.
    expect(api.uploads['location']!['latitude'], 10.12);
    expect(api.uploads['location']!['longitude'], 7.65);
    expect(api.uploads['location']!.containsKey('accuracy_m'), isFalse);
  });

  test('permission denied reads and sends nothing', () async {
    final api = _FakeApi(_sharing({
      'contacts': (true, 'full'),
    }));
    var reads = 0;
    final sync = DeviceDataSync(
      api,
      permission: (_) async => false,
      reader: (_) async {
        reads++;
        return {'items': []};
      },
    );
    final results = await sync.sync();
    expect(results.singleWhere((r) => r.category == 'contacts').status,
        'permission_denied');
    expect(reads, 0);
    expect(api.uploads, isEmpty);
  });

  test('push status summary names what is missing', () {
    final status = PushStatus.fromJson({
      'fcm': {
        'configured': false,
        'missing': ['PANTHEON_FCM_SERVICE_ACCOUNT is not set'],
      },
      'apns': {'configured': false, 'missing': <String>[]},
      'devices_registered': 1,
      'devices_reachable': 0,
      'delivery': 'registered_only',
    });
    expect(status.ready, isFalse);
    expect(status.summary, contains('registered only'));
    expect(status.summary, contains('PANTHEON_FCM_SERVICE_ACCOUNT'));
  });
}
