import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:pantheon_mobile/models/models.dart';
import 'package:pantheon_mobile/screens/activity_screen.dart';
import 'package:pantheon_mobile/screens/mobile_surfaces_screen.dart';
import 'package:pantheon_mobile/services/pantheon_api.dart';
import 'package:pantheon_mobile/theme.dart';
import 'package:pantheon_mobile/widgets/temple_mark.dart';

/// The new mobile surfaces against the backend shapes in
/// `crates/pantheon-dashboard/src/mobile_group.rs`: parsing, the
/// night-shift ruling, and the honest labels (registered only, no
/// poll, badge means approvals).
class _FakeApi extends PantheonApi {
  _FakeApi() : super(baseUrl: 'http://localhost', token: 'test');

  @override
  Future<ActivityFeed> activity() async => ActivityFeed.fromJson({
        'needs_you': [
          {
            'id': 'r1',
            'status': 'awaiting_approval',
            'created_ms': 1,
            'title': 'Push the fixes',
            'link': 'pantheon://session/r1',
          }
        ],
        'running': [],
        'finished': [
          {
            'id': 'r2',
            'status': 'completed',
            'created_ms': 2,
            'title': 'Triage inbox',
            'link': 'pantheon://session/r2',
          }
        ],
        'upcoming': [
          {
            'id': 'j1',
            'task': 'Morning brief',
            'agent': 'nyx',
            'last_run_ms': null
          }
        ],
        'counts': {'needs_you': 1, 'running': 0, 'finished': 1, 'upcoming': 1},
      });

  @override
  Future<NightlyStatus> nightlyStatus() async => NightlyStatus(
        enabled: true,
        reason: 'explicit flag on',
        explicit: true,
        modelPin: false,
        nextRunMs: null,
        lastRunMs: DateTime.now().millisecondsSinceEpoch - 3600000,
        lastSummary: 'Fixed two failing tests.',
      );

  @override
  Future<List<RegisteredDevice>> devices() async => [
        RegisteredDevice.fromJson({
          'id': 'device_1',
          'name': 'phone',
          'platform': 'android',
          'push_token': 'secret-token',
          'preferences': {},
          'delivery': 'registered_only',
          'created_ms': 1,
          'updated_ms': 2,
        }),
      ];

  @override
  Future<PushStatus> pushStatus() async => PushStatus.fromJson({
        'fcm': {
          'configured': false,
          'missing': ['PANTHEON_FCM_SERVICE_ACCOUNT is not set'],
        },
        'apns': {'configured': false, 'missing': <String>[]},
        'devices_registered': 1,
        'devices_reachable': 0,
        'delivery': 'registered_only',
      });

  @override
  Future<List<Room>> rooms() async => [
        Room.fromJson({
          'id': 'room_1',
          'title': 'launch',
          'purpose': 'ship it',
          'members': ['nyx', 'forge'],
          'lead': 'nyx',
          'who_answers': 'lead',
          'messages': [
            {
              'id': 'msg_1',
              'from': 'you',
              'text': '@forge green?',
              'routed_to': ['forge'],
              'ts_ms': 3,
            }
          ],
          'created_ms': 1,
        }),
      ];
}

Future<void> _pump(WidgetTester tester, Widget child) async {
  await tester.pumpWidget(MaterialApp(
    theme: pantheonTheme(Brightness.light),
    home: child,
  ));
  await tester.pumpAndSettle();
}

void main() {
  group('parsing', () {
    test('activity feed keeps sections and counts', () async {
      final feed = await _FakeApi().activity();
      expect(feed.needsYou.single.displayTitle, 'Push the fixes');
      expect(feed.finished.single.status, 'completed');
      expect(feed.upcoming.single.task, 'Morning brief');
      expect(feed.isQuiet, isFalse);
    });

    test('commitment streak and check-in day', () {
      final now = DateTime.now().millisecondsSinceEpoch;
      final c = Commitment.fromJson({
        'id': 'commit_1',
        'kind': 'habit',
        'title': 'study',
        'detail': '',
        'status': 'active',
        'schedule': '',
        'streak': 3,
        'last_checkin_ms': now,
        'created_ms': now,
      });
      expect(c.isHabit, isTrue);
      expect(c.checkedInToday, isTrue);
      expect(c.streak, 3);
    });

    test('sharing defaults off, location area', () {
      final sharing = DeviceSharing.fromJson({'categories': {}});
      expect(sharing.categories.length, 4);
      expect(sharing.categories.every((c) => !c.enabled), isTrue);
      expect(
          sharing.categories.firstWhere((c) => c.name == 'location').precision,
          'area');
    });

    test('memory graph edges state their reason', () {
      final graph = MemoryGraph.fromJson({
        'namespace': 'anonymous',
        'nodes': [
          {'id': 'fact:a', 'label': 'fact:a', 'kind': 'fact', 'preview': 'x'},
          {'id': 'fact:b', 'label': 'fact:b', 'kind': 'fact', 'preview': 'y'},
        ],
        'edges': [
          {'from': 'fact:a', 'to': 'fact:b', 'why': 'both fact'}
        ],
      });
      expect(graph.edges.single.why, 'both fact');
    });

    test('run media separates links, files, media', () {
      final media = RunMedia.fromJson({
        'run_id': 'r1',
        'media': [
          {'path': 'shots/a.png', 'ts_ms': 1}
        ],
        'files': [
          {'path': 'lib/main.dart', 'ts_ms': 2}
        ],
        'links': [
          {'url': 'https://example.com', 'ts_ms': 3}
        ],
      });
      expect(media.media.single.path, 'shots/a.png');
      expect(media.links.single.url, 'https://example.com');
      expect(media.isEmpty, isFalse);
    });
  });

  group('night shift ruling', () {
    NightlyStatus status({required int lastRunMs, String summary = ''}) =>
        NightlyStatus(
          enabled: true,
          reason: '',
          explicit: true,
          modelPin: false,
          nextRunMs: null,
          lastRunMs: lastRunMs,
          lastSummary: summary,
        );

    test('quiet day gets no card', () {
      expect(NightShiftCard.show(null), isFalse);
      expect(NightShiftCard.show(status(lastRunMs: 0, summary: 'x')), isFalse);
      final old = DateTime.now()
          .subtract(const Duration(days: 3))
          .millisecondsSinceEpoch;
      expect(NightShiftCard.show(status(lastRunMs: old)), isFalse);
    });

    test('ran inside a day gets the card', () {
      final recent = DateTime.now()
          .subtract(const Duration(hours: 5))
          .millisecondsSinceEpoch;
      expect(NightShiftCard.show(status(lastRunMs: recent)), isTrue);
    });
  });

  group('screens', () {
    testWidgets('activity shows needs you and the night shift card',
        (tester) async {
      await _pump(tester,
          ActivityScreen(api: _FakeApi(), pendingApprovals: ValueNotifier(1)));
      expect(find.text('The night shift, handled.'), findsOneWidget);
      expect(find.text('Fixed two failing tests.'), findsOneWidget);
      // Design 13: needs-you and running share the "Now" card; the
      // segmented filter is where "Needs you" is named.
      expect(find.text('Needs you'), findsOneWidget);
      expect(find.text('Now'), findsOneWidget);
      expect(find.text('Push the fixes'), findsOneWidget);
      expect(find.text('waiting for approval'), findsOneWidget);
      expect(find.text('Review'), findsOneWidget);
      // Coming up sits below the fold in the taller design.
      await tester.scrollUntilVisible(find.text('Morning brief'), 200);
      await tester.pump();
      expect(find.text('Coming up'), findsOneWidget);
      expect(find.text('Morning brief'), findsOneWidget);
    });

    testWidgets('devices are labelled registered only', (tester) async {
      await _pump(tester, DevicesScreen(api: _FakeApi()));
      expect(find.text('Push is registered only'), findsOneWidget);
      expect(find.textContaining('registered only'), findsWidgets);
      expect(find.textContaining('secret-token'), findsNothing);
    });

    testWidgets('room shows routing and no poll', (tester) async {
      await _pump(tester, RoomsScreen(api: _FakeApi()));
      expect(find.text('launch'), findsOneWidget);
      await tester.tap(find.text('launch'));
      await tester.pumpAndSettle();
      expect(find.text('@forge green?'), findsOneWidget);
      expect(find.text('routed to forge'), findsOneWidget);
      expect(find.textContaining('poll'), findsNothing);
    });

    testWidgets('temple mark renders', (tester) async {
      await _pump(
          tester, const Scaffold(body: Center(child: TempleMark(size: 96))));
      expect(find.byType(TempleMark), findsOneWidget);
    });
  });

  group('design tokens', () {
    test('light first, flat purple, neutral ground', () {
      P.apply(Brightness.light);
      expect(P.bg, const Color(0xFFFAFAFA));
      expect(P.surface, const Color(0xFFFFFFFF));
      expect(P.ink, const Color(0xFF111111));
      expect(P.accent, const Color(0xFF7223FF));
      expect(P.handled, const Color(0xFF111111));
      P.apply(Brightness.dark);
      // Dark lifts accent text to #9A6BFF for contrast; filled
      // surfaces (and the handled card) stay flat brand purple.
      expect(P.accent, const Color(0xFF9A6BFF));
      expect(P.accentFill, const Color(0xFF7223FF));
      expect(P.handled, P.accentFill);
      P.apply(Brightness.light);
    });
  });
}
