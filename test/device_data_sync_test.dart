import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

/// Dashboard fake for the command queue: one canned `GET` response,
/// every ack recorded.
class _QueueApi extends PantheonApi {
  _QueueApi(this.queue) : super(baseUrl: 'http://localhost', token: 't');

  final Map<String, dynamic> queue;
  final acks = <(String, bool, String?)>[];

  @override
  Future<Map<String, dynamic>> deviceCommands() async => queue;

  @override
  Future<void> ackDeviceCommand(String id, bool ok, {String? error}) async {
    acks.add((id, ok, error));
  }
}

Map<String, dynamic> _command(String id,
        {String status = 'pending', String title = 'Standup'}) =>
    {
      'id': id,
      'category': 'calendar',
      'action': 'add_event',
      'params': {
        'title': title,
        'begin_ms': 1000,
        'end_ms': 2000,
        'location': 'Room 1',
        'all_day': false,
      },
      'status': status,
    };

Map<String, dynamic> _voice(String id,
        {String status = 'pending', String reason = 'Standup in 5 minutes'}) =>
    {
      'id': id,
      'category': 'voice',
      'action': 'request_call',
      'params': {'reason': reason},
      'status': status,
    };

void main() {
  // drainCommands reads the applied-id list from SharedPreferences so a lost
  // ack cannot create the same event twice.
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('a command already applied here is not run again', () async {
    final api = _QueueApi({
      'commands': [_command('dc-1')],
      'failed': <dynamic>[],
      'count': 1,
    });
    var writes = 0;
    final sync = DeviceDataSync(
      api,
      permission: (_) async => true,
      writer: (c, a, p) async {
        writes++;
        return {'ok': true};
      },
    );
    await sync.drainCommands();
    expect(writes, 1);
    expect(api.acks, hasLength(1));

    // Simulate the ack never landing: the server still lists it as pending.
    final again = DeviceDataSync(
      _QueueApi({
        'commands': [_command('dc-1')],
        'failed': <dynamic>[],
        'count': 1,
      }),
      permission: (_) async => true,
      writer: (c, a, p) async {
        writes++;
        return {'ok': true};
      },
    );
    final second = await again.drainCommands();
    expect(writes, 1, reason: 'the event must not be created a second time');
    expect(second.skipped, 1);
  });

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

  group('drainCommands', () {
    test('runs pending commands in order and acks each exactly once',
        () async {
      final api = _QueueApi({
        'commands': [
          _command('dc-1', title: 'A'),
          _command('dc-2', title: 'B'),
        ],
        'failed': <Map<String, dynamic>>[],
        'count': 2,
      });
      final written = <String>[];
      final sync = DeviceDataSync(
        api,
        permission: (_) async => true,
        writer: (category, action, params) async {
          written.add('${params['title']}');
          return {'ok': true};
        },
      );
      final res = await sync.drainCommands();
      expect(written, ['A', 'B'], reason: 'commands run oldest first');
      expect(res.applied, 2);
      expect(res.failed, 0);
      expect(res.skipped, 0);
      expect(api.acks.map((a) => a.$1).toList(), ['dc-1', 'dc-2']);
      expect(api.acks.where((a) => a.$1 == 'dc-1').length, 1,
          reason: 'each command is acked exactly once');
      expect(api.acks.every((a) => a.$2), isTrue);
    });

    test('server-failed commands are never executed or re-acked', () async {
      final api = _QueueApi({
        'commands': [
          _command('dc-1', title: 'keep'),
          _command('dc-9', status: 'failed', title: 'dead'),
        ],
        'failed': [
          {
            'id': 'dc-8',
            'category': 'calendar',
            'action': 'add_event',
            'status': 'failed',
            'error': 'insert failed',
          },
        ],
        'count': 2,
      });
      final written = <String>[];
      final sync = DeviceDataSync(
        api,
        permission: (_) async => true,
        writer: (category, action, params) async {
          written.add('${params['title']}');
          return {'ok': true};
        },
      );
      final res = await sync.drainCommands();
      expect(written, ['keep']);
      expect(res.applied, 1);
      expect(res.skipped, 2, reason: 'both dead entries are skipped');
      expect(api.acks.map((a) => a.$1).toList(), ['dc-1']);
    });

    test('a native permission denial is acked as a failure with the reason',
        () async {
      final api = _QueueApi({
        'commands': [_command('dc-1')],
        'failed': <Map<String, dynamic>>[],
      });
      final sync = DeviceDataSync(
        api,
        permission: (_) async => true,
        writer: (category, action, params) async =>
            {'ok': false, 'error': 'permission_denied'},
      );
      final res = await sync.drainCommands();
      expect(res.applied, 0);
      expect(res.failed, 1);
      expect(api.acks.single, ('dc-1', false, 'permission_denied'));
    });

    test('a denied OS permission never reaches the writer', () async {
      final api = _QueueApi({
        'commands': [_command('dc-1')],
        'failed': <Map<String, dynamic>>[],
      });
      var writes = 0;
      final sync = DeviceDataSync(
        api,
        permission: (_) async => false,
        writer: (category, action, params) async {
          writes++;
          return {'ok': true};
        },
      );
      final res = await sync.drainCommands();
      expect(writes, 0);
      expect(res.failed, 1);
      expect(api.acks.single, ('dc-1', false, 'permission_denied'));
    });

    test('an empty queue writes, asks and acks nothing', () async {
      final api = _QueueApi({
        'commands': <Map<String, dynamic>>[],
        'failed': <Map<String, dynamic>>[],
        'count': 0,
      });
      var writes = 0;
      var asks = 0;
      final sync = DeviceDataSync(
        api,
        permission: (_) async {
          asks++;
          return true;
        },
        writer: (category, action, params) async {
          writes++;
          return {'ok': true};
        },
      );
      final res = await sync.drainCommands();
      expect(res.applied, 0);
      expect(res.failed, 0);
      expect(res.skipped, 0);
      expect(writes, 0);
      expect(asks, 0);
      expect(api.acks, isEmpty);
    });

    test('a voice request opens the call with its reason and is acked ok',
        () async {
      final api = _QueueApi({
        'commands': [_voice('vc-1', reason: 'Standup in 5 minutes')],
        'failed': <Map<String, dynamic>>[],
        'count': 1,
      });
      final reasons = <String>[];
      var writes = 0;
      var asks = 0;
      final sync = DeviceDataSync(
        api,
        permission: (_) async {
          asks++;
          return true;
        },
        writer: (c, a, p) async {
          writes++;
          return {'ok': true};
        },
        requestCall: (reason) async {
          reasons.add(reason);
          return true;
        },
      );
      final res = await sync.drainCommands();
      expect(reasons, ['Standup in 5 minutes']);
      expect(res.applied, 1);
      expect(res.failed, 0);
      expect(api.acks.single, ('vc-1', true, null));
      expect(writes, 0, reason: 'a call writes nothing natively');
      expect(asks, 0, reason: 'VoiceScreen asks for the mic itself');
    });

    test('a voice request whose ack was lost does not open a second call',
        () async {
      var calls = 0;
      Future<bool> requestCall(String reason) async {
        calls++;
        return true;
      }

      await DeviceDataSync(
        _QueueApi({
          'commands': [_voice('vc-1')],
          'failed': <Map<String, dynamic>>[],
        }),
        requestCall: requestCall,
      ).drainCommands();
      final second = _QueueApi({
        'commands': [_voice('vc-1')],
        'failed': <Map<String, dynamic>>[],
      });
      final res = await DeviceDataSync(second, requestCall: requestCall)
          .drainCommands();
      expect(calls, 1, reason: 'the same queued call must not open twice');
      expect(res.skipped, 1);
      expect(second.acks, isEmpty);
    });

    test('a refused or throwing call handler is acked ok:false', () async {
      final api = _QueueApi({
        'commands': [
          _voice('vc-1'),
          _voice('vc-2'),
        ],
        'failed': <Map<String, dynamic>>[],
        'count': 2,
      });
      var n = 0;
      var writes = 0;
      final sync = DeviceDataSync(
        api,
        permission: (_) async => true,
        writer: (c, a, p) async {
          writes++;
          return {'ok': true};
        },
        requestCall: (_) async {
          n++;
          if (n == 1) return false;
          throw StateError('navigation broke');
        },
      );
      final res = await sync.drainCommands();
      expect(res.applied, 0);
      expect(res.failed, 2);
      expect(writes, 0);
      expect(api.acks.map((a) => a.$2).toList(), [false, false],
          reason: 'neither a refusal nor a throw is a success');
      expect(api.acks.first.$3, 'call did not open');
      expect(api.acks.last.$3, 'Bad state: navigation broke');
    });

    test('a voice request with no handler is acked ok:false', () async {
      final api = _QueueApi({
        'commands': [_voice('vc-1')],
        'failed': <Map<String, dynamic>>[],
      });
      final res = await DeviceDataSync(api).drainCommands();
      expect(res.applied, 0);
      expect(res.failed, 1);
      expect(api.acks.single, ('vc-1', false, 'no call handler'),
          reason: 'a command nobody can run is never acked ok');
    });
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
