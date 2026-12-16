import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:pantheon_mobile/models/models.dart';
import 'package:pantheon_mobile/screens/activity_screen.dart';
import 'package:pantheon_mobile/screens/experts_screen.dart';
import 'package:pantheon_mobile/screens/gateway_screen.dart';
import 'package:pantheon_mobile/screens/library_screen.dart';
import 'package:pantheon_mobile/screens/mobile_surfaces_screen.dart';
import 'package:pantheon_mobile/screens/profiles_screen.dart';
import 'package:pantheon_mobile/screens/schedule_screen.dart';
import 'package:pantheon_mobile/screens/session_overview_screen.dart';
import 'package:pantheon_mobile/services/pantheon_api.dart';
import 'package:pantheon_mobile/theme.dart';

PantheonRun _run(String id, String status,
        {String title = 'Task', double cost = 0.5, int? createdMs}) =>
    PantheonRun(
      id: id,
      status: status,
      createdMs: createdMs ?? DateTime.now().millisecondsSinceEpoch,
      title: title,
      model: 'claude-sonnet',
      inputTokens: 10,
      outputTokens: 5,
      costUsd: cost,
      turns: 2,
      toolCalls: 3,
      approvalsPending: 0,
      updatedMs: DateTime.now().millisecondsSinceEpoch,
      lastActivity: status == 'failed' ? 'disk full while writing' : 'working',
      timeline: status == 'failed'
          ? [
              TimelineItem(
                  seq: 1,
                  tsMs: 1,
                  kind: 'turn_failed',
                  detail: 'ENOSPC writing the backup')
            ]
          : const [],
    );

class _FakeApi extends PantheonApi {
  _FakeApi() : super(baseUrl: 'http://localhost', token: 'test');

  final List<String> retried = [];
  final List<String> killed = [];
  final List<String> roomPosts = [];
  bool teamUsed = false;

  @override
  Future<ConfigDoc> getConfig() async => ConfigDoc(
        path: 'config.toml',
        raw: '',
        values: {
          'agent': 'nyx',
          'agents': {
            'nyx': {'display_name': 'Nyx', 'model': 'claude-sonnet'},
            'forge': {
              'display_name': 'Forge',
              'model': 'claude-opus',
              'memory_namespace': 'agent:forge',
            },
          },
        },
      );

  @override
  Future<List<PantheonRun>> runs(
          {String? q, String? status, String? agent, int limit = 100}) async =>
      [_run('r1', 'running', title: 'Fix the gate')];

  @override
  Future<List<ScheduledJob>> scheduleJobs() async => [
        ScheduledJob(
          id: 'j1',
          task: 'Morning brief',
          kind: const JobKind(type: 'cron', expr: '30 6 * * *'),
          agent: 'forge',
          paused: false,
          nextFireMs: DateTime.now()
              .add(const Duration(hours: 5))
              .millisecondsSinceEpoch,
        ),
      ];

  @override
  Future<List<RunProject>> getProjects() async => [
        RunProject(name: 'checkout', runs: const ['r1', 'r2'])
      ];

  @override
  Future<GatewayStatus> gatewayStatus() async =>
      GatewayStatus(detected: 'systemd', running: true);

  @override
  Future<List<ChannelHealth>> channelHealth() async => [
        ChannelHealth.fromJson({
          'name': 'telegram',
          'state': 'connected',
          'last_success_ms': DateTime.now().millisecondsSinceEpoch,
          'consecutive_failures': 0,
        }),
        ChannelHealth.fromJson({
          'name': 'discord',
          'state': 'degraded',
          'last_error': 'poll timed out',
          'consecutive_failures': 2,
          'stale': true,
        }),
      ];

  @override
  Future<List<Team>> getTeams() async => [
        Team.fromJson({
          'id': 't1',
          'name': 'Deep Research',
          'description': 'Question in, sourced brief out',
          'topology': 'pipeline',
          'lead_expert_id': 'e1',
          'lead': {'id': 'e1', 'name': 'Editor', 'color': '#7223FF'},
          'members': [
            {
              'expert_id': 'e2',
              'role': 'sources',
              'profile': 'nyx',
              'expert': {'id': 'e2', 'name': 'Scout', 'color': '#111111'},
            },
            {
              'expert_id': 'e1',
              'role': 'brief',
              'profile': 'forge',
              'expert': {'id': 'e1', 'name': 'Editor', 'color': '#7223FF'},
            },
          ],
          'stages': [
            {
              'name': 'Gather',
              'members': ['e2'],
              'input_contract': 'question',
              'output_contract': 'sources',
            },
            {
              'name': 'Write',
              'members': ['e1'],
              'input_contract': 'sources',
              'output_contract': 'brief',
            },
          ],
        }),
      ];

  @override
  Future<List<Expert>> getExperts() async => const [];

  @override
  Future<Map<String, dynamic>> useTeamFull(String id, {String? task}) async {
    teamUsed = true;
    return {'run_id': 'r1', 'swarm_id': 's1'};
  }

  @override
  Future<ActivityFeed> activity() async => ActivityFeed.fromJson({
        'needs_you': [
          {
            'id': 'r9',
            'status': 'awaiting_approval',
            'created_ms': 1,
            'title': 'Staging migration'
          }
        ],
        'running': [],
        'finished': [
          {
            'id': 'r8',
            'status': 'failed',
            'created_ms': 2,
            'title': 'Nightly backup'
          },
          {
            'id': 'r7',
            'status': 'completed',
            'created_ms': 3,
            'title': 'Morning brief'
          },
        ],
        'upcoming': [],
      });

  @override
  Future<NightlyStatus> nightlyStatus() async => NightlyStatus(
        enabled: false,
        reason: 'off',
        explicit: true,
        modelPin: false,
        nextRunMs: null,
        lastRunMs: 0,
        lastSummary: '',
      );

  @override
  Future<void> retryRun(String id) async => retried.add(id);

  @override
  Future<BackgroundWork> backgroundWork() async => BackgroundWork.fromJson({
        'runs': [
          {
            'id': 'r1',
            'status': 'running',
            'created_ms': 1,
            'title': 'Research'
          }
        ],
        'processes': [
          {'run_id': 'r1', 'pid': 4242}
        ],
        'scheduled': [],
      });

  @override
  Future<List<BackgroundTask>> backgroundTasks(String id) async => [
        const BackgroundTask(
            id: 'b1',
            status: 'running',
            label: 'Market Analyst',
            runId: 'r1',
            elapsedS: 47),
      ];

  @override
  Future<void> killRun(String id) async => killed.add(id);

  @override
  Future<MemoryGraph> memoryGraph({String? namespace}) async =>
      MemoryGraph.fromJson({
        'namespace': 'agent:nyx',
        'nodes': [
          {
            'id': 'checkout',
            'label': 'Checkout',
            'kind': 'project',
            'preview': 'Payment flow rewrite'
          },
          {
            'id': 'forge',
            'label': 'Forge',
            'kind': 'person',
            'preview': 'Owns checkout'
          },
        ],
        'edges': [
          {'from': 'checkout', 'to': 'forge', 'why': 'same project'}
        ],
      });

  @override
  Future<List<Commitment>> commitments() async => [
        Commitment.fromJson({
          'id': 'c1',
          'kind': 'habit',
          'title': 'Study block',
          'status': 'active',
          'schedule': '07:15',
          'streak': 6,
          'last_checkin_ms': DateTime.now().millisecondsSinceEpoch,
          'created_ms': 1,
        }),
        Commitment.fromJson({
          'id': 'c2',
          'kind': 'goal',
          'title': 'Ship the gate',
          'status': 'queued',
          'created_ms': 1,
        }),
      ];

  @override
  Future<Room> room(String id) async => Room.fromJson({
        'id': 'room1',
        'title': 'Launch room',
        'purpose': 'Ship it',
        'members': ['nyx', 'forge'],
        'lead': 'nyx',
        'who_answers': 'lead',
        'messages': [],
        'created_ms': 1,
      });

  @override
  Future<RoomMessage> postRoomMessage(String id, String text,
      {String? from}) async {
    roomPosts.add(text);
    return RoomMessage.fromJson(
        {'id': 'm1', 'from': 'you', 'text': text, 'ts_ms': 1});
  }

  @override
  Future<List<MemoryEntry>> memoryEntries({String? q, int limit = 200}) async =>
      const [];
}

Widget _app(Widget child) => MaterialApp(home: child);

void main() {
  setUp(() {
    P.apply(Brightness.light);
    SharedPreferences.setMockInitialValues({});
  });

  group('natural schedule words', () {
    final now = DateTime(2026, 12, 16, 10, 0); // Wednesday

    test('every Friday at 5pm is a cron with a preview', () {
      final n = parseNaturalWhen('every Friday at 5pm', now: now)!;
      expect(n.kind, 'cron');
      expect(n.cron, '0 17 * * 5');
      final runs = nextCronRuns(n.cron!, now: now);
      expect(runs.length, 3);
      expect(runs.first.weekday, DateTime.friday);
      expect(runs.first.hour, 17);
    });

    test('weekdays, daily, intervals, and relative once', () {
      expect(
          parseNaturalWhen('weekdays at 9am', now: now)!.cron, '0 9 * * 1-5');
      expect(
          parseNaturalWhen('every day at 06:30', now: now)!.cron, '30 6 * * *');
      expect(parseNaturalWhen('every 2 hours', now: now)!.every, '2h');
      final once = parseNaturalWhen('in 30 minutes', now: now)!;
      expect(once.kind, 'once');
      expect(DateTime.fromMillisecondsSinceEpoch(once.atMs!),
          now.add(const Duration(minutes: 30)));
    });

    test('unreadable words parse to null, never a guess', () {
      expect(parseNaturalWhen('whenever it feels right', now: now), isNull);
      expect(parseNaturalWhen('', now: now), isNull);
    });

    test('cron labels read back in plain words', () {
      expect(naturalCronLabel('30 6 * * *'), 'every day at 06:30');
      expect(naturalCronLabel('0 17 * * 5'), 'every Friday at 17:00');
      expect(naturalCronLabel('*/5 * * * *'), isNull);
    });
  });

  test('channel health parses the daemon shape', () {
    final c = ChannelHealth.fromJson({
      'name': 'telegram',
      'state': 'dead',
      'last_error': 'unauthorized',
      'consecutive_failures': 4,
      'stale': true,
    });
    expect(c.label, 'Stale report');
    expect(c.consecutiveFailures, 4);
  });

  testWidgets('gateway shows per-channel health and the add entry',
      (tester) async {
    await tester.pumpWidget(_app(GatewayScreen(api: _FakeApi())));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('telegram'), findsOneWidget);
    expect(find.textContaining('Healthy'), findsOneWidget);
    expect(find.textContaining('poll timed out'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Add a gateway'), 200);
    await tester.tap(find.text('Add a gateway'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('set up on the server'), findsOneWidget);
  });

  testWidgets('library is one entry with four tabs', (tester) async {
    await tester.pumpWidget(_app(LibraryScreen(api: _FakeApi())));
    await tester.pumpAndSettle();
    for (final tab in ['Memory', 'Skills', 'Plugins', 'Experts']) {
      expect(find.text(tab), findsWidgets);
    }
  });

  testWidgets('agents filter working/idle/projects with honest lines',
      (tester) async {
    await tester.pumpWidget(_app(ProfilesScreen(api: _FakeApi())));
    await tester.pumpAndSettle();
    // Design 09: Working/Idle sits at the row's right, the task is
    // its own line under the name.
    expect(find.text('1 working now'), findsOneWidget);
    expect(find.text('Working'), findsWidgets);
    expect(find.text('Fix the gate'), findsOneWidget);
    expect(find.textContaining('today · last active'), findsOneWidget);
    expect(find.textContaining('Next job: Morning brief'), findsOneWidget);

    // .first is the segmented filter; the row also says Working.
    await tester.tap(find.text('Working').first);
    await tester.pumpAndSettle();
    expect(find.text('Nyx'), findsOneWidget);
    expect(find.text('Forge'), findsNothing);

    await tester.tap(find.text('Idle').first);
    await tester.pumpAndSettle();
    expect(find.text('Forge'), findsOneWidget);

    await tester.tap(find.text('Projects'));
    await tester.pumpAndSettle();
    expect(find.text('checkout'), findsOneWidget);
    expect(find.text('2 sessions'), findsOneWidget);
  });

  testWidgets('agent detail shows setup rows and pause honesty',
      (tester) async {
    await tester.pumpWidget(_app(ProfilesScreen(api: _FakeApi())));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Forge'));
    await tester.pumpAndSettle();
    expect(find.text('memory scope'), findsOneWidget);
    expect(find.textContaining('agent:forge'), findsWidgets);
    expect(find.text('sandbox'), findsOneWidget);
    expect(find.text('tools'), findsOneWidget);
    expect(find.text('Scheduled jobs'), findsOneWidget);
    expect(find.textContaining('no agent pause'), findsOneWidget);
  });

  testWidgets('team use is gated on approving the plan', (tester) async {
    final api = _FakeApi();
    await tester.pumpWidget(_app(ExpertsScreen(api: api)));
    await tester.pumpAndSettle();
    expect(find.textContaining('Gather: Scout'), findsOneWidget);
    expect(find.textContaining('approve the plan before anyone starts'),
        findsOneWidget);
    await tester.tap(find.text('Use team'));
    await tester.pumpAndSettle();
    expect(find.text('Approve the plan'), findsOneWidget);
    expect(find.textContaining('no estimate'), findsOneWidget);
    expect(api.teamUsed, isFalse);
    await tester.tap(find.text('Not yet'));
    await tester.pumpAndSettle();
    expect(api.teamUsed, isFalse);
  });

  testWidgets('activity filters, catch-up read, inline fix', (tester) async {
    final api = _FakeApi();
    await tester.pumpWidget(_app(
        ActivityScreen(api: api, pendingApprovals: ValueNotifier<int>(1))));
    await tester.pumpAndSettle();
    expect(find.text('Review'), findsOneWidget);
    expect(find.text('Fix'), findsOneWidget);
    expect(find.textContaining('Catch up'), findsOneWidget);

    await tester.tap(find.text('Mark all read'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Catch up'), findsNothing);
    expect(find.textContaining('read'), findsWidgets);

    await tester.tap(find.text('Failed'));
    await tester.pumpAndSettle();
    expect(find.text('Nightly backup'), findsOneWidget);
    expect(find.text('Morning brief'), findsNothing);

    await tester.tap(find.text('Fix'));
    await tester.pumpAndSettle();
    expect(api.retried, ['r8']);
  });

  testWidgets('background delegates steer/read and process stop asks first',
      (tester) async {
    final api = _FakeApi();
    await tester.pumpWidget(_app(
        BackgroundScreen(api: api, pendingApprovals: ValueNotifier<int>(0))));
    await tester.pumpAndSettle();
    expect(find.text('Market Analyst'), findsOneWidget);
    expect(find.text('Steer'), findsOneWidget);
    expect(find.text('Read'), findsOneWidget);
    await tester.tap(find.text('Stop'));
    await tester.pumpAndSettle();
    expect(find.text('Stop this process?'), findsOneWidget);
    expect(api.killed, isEmpty);
    await tester.tap(find.text('Stop process'));
    await tester.pumpAndSettle();
    expect(api.killed, ['r1']);
  });

  testWidgets('memory graph canvas filters and tap detail', (tester) async {
    await tester.pumpWidget(_app(MemoryGraphScreen(api: _FakeApi())));
    await tester.pumpAndSettle();
    expect(find.text('All types'), findsOneWidget);
    expect(find.text('project'), findsOneWidget);
    // Tap the centre-left node area; whichever node is hit, a detail
    // card appears. Tap connections row for a deterministic select.
    await tester.scrollUntilVisible(find.text('checkout and forge'), 200);
    await tester.tap(find.text('checkout and forge'));
    await tester.pumpAndSettle();
    expect(find.text('SELECTED'), findsOneWidget);
    expect(find.textContaining('Linked to forge'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('person'), -200);
    await tester.tap(find.text('person'));
    await tester.pumpAndSettle();
    expect(find.text('Connections'), findsNothing);
  });

  testWidgets('commitments show pace and status counts', (tester) async {
    await tester.pumpWidget(_app(CommitmentsScreen(api: _FakeApi())));
    await tester.pumpAndSettle();
    expect(find.text('On pace'), findsOneWidget);
    expect(find.text('Queued'), findsOneWidget);
    expect(find.text('Goals, 0 active, 1 queued'), findsOneWidget);
  });

  testWidgets('room recipient chips write mentions into the message',
      (tester) async {
    final api = _FakeApi();
    final room = await api.room('room1');
    await tester.pumpWidget(_app(RoomDetailScreen(api: api, room: room)));
    await tester.pumpAndSettle();
    expect(find.text('@all'), findsOneWidget);
    await tester.tap(find.text('@forge'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'is staging green?');
    await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
    await tester.pumpAndSettle();
    expect(api.roomPosts, ['@forge is staging green?']);
  });

  testWidgets('run failure says what went wrong and reruns', (tester) async {
    final api = _FakeApi();
    await tester.pumpWidget(_app(SessionOverviewScreen(
        api: api, run: _run('r8', 'failed', title: 'Nightly backup'))));
    await tester.pumpAndSettle();
    expect(find.text('What went wrong'), findsOneWidget);
    expect(find.text('ENOSPC writing the backup'), findsOneWidget);
    await tester.tap(find.text('Just rerun'));
    await tester.pumpAndSettle();
    expect(api.retried, ['r8']);
  });
}
