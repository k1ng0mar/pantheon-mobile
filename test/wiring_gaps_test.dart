import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:pantheon_mobile/models/models.dart';
import 'package:pantheon_mobile/screens/approvals_screen.dart';
import 'package:pantheon_mobile/screens/connect_screen.dart';
import 'package:pantheon_mobile/screens/memory_screen.dart';
import 'package:pantheon_mobile/screens/mobile_surfaces_screen.dart';
import 'package:pantheon_mobile/screens/notifications_screen.dart';
import 'package:pantheon_mobile/screens/onboarding_screen.dart';
import 'package:pantheon_mobile/screens/sessions_screen.dart';
import 'package:pantheon_mobile/services/app_preferences.dart';
import 'package:pantheon_mobile/services/notification_service.dart';
import 'package:pantheon_mobile/services/pantheon_api.dart';
import 'package:pantheon_mobile/theme.dart';

class _FakeApi extends PantheonApi {
  _FakeApi() : super(baseUrl: 'http://localhost', token: 'test');

  String? updatedCommitmentId;
  Map<String, dynamic>? savedMeta;

  @override
  Future<List<Approval>> approvals() async => [
        Approval(
            id: 'a1',
            runId: 'r1',
            runTitle: 'Push fixes',
            runCreatedMs: 1,
            tool: 'shell'),
        Approval(
            id: 'a2',
            runId: 'r2',
            runTitle: 'Send mail',
            runCreatedMs: 2,
            tool: 'mail'),
      ];

  @override
  Future<List<PantheonRun>> runs(
          {String? q, String? status, String? agent, int limit = 100}) async =>
      const [];

  @override
  Future<List<MemoryEntry>> memoryEntries({String? q, int limit = 200}) async =>
      const [];

  @override
  Future<List<Commitment>> commitments() async => [
        Commitment.fromJson({
          'id': 'c1',
          'kind': 'goal',
          'title': 'Ship it',
          'detail': '',
          'status': 'active',
          'schedule': '',
          'streak': 0,
          'last_checkin_ms': null,
          'created_ms': 1,
        }),
      ];

  @override
  Future<Commitment> updateCommitment(String id,
      {String? title, String? detail, String? status, String? schedule}) async {
    updatedCommitmentId = id;
    return Commitment.fromJson({
      'id': id,
      'kind': 'goal',
      'title': title ?? '',
      'detail': detail ?? '',
      'status': status ?? 'active',
      'schedule': schedule ?? '',
      'streak': 0,
      'last_checkin_ms': null,
      'created_ms': 1,
    });
  }

  @override
  Future<List<RunProject>> getProjects() async => [
        RunProject(name: 'pantheon', runs: const ['r1'])
      ];

  @override
  Future<Map<String, dynamic>?> projectMeta(String name) async => {
        'name': name,
        'budget_usd': 50,
        'owner': 'Umar',
        'next_checkin_ms': null,
        'stages': ['build'],
      };

  @override
  Future<Map<String, dynamic>> putProjectMeta(
      String name, Map<String, dynamic> body) async {
    savedMeta = body;
    return body;
  }

  @override
  Future<PushStatus> pushStatus() async => PushStatus.fromJson({
        'fcm': {'configured': false, 'missing': <String>[]},
        'apns': {'configured': false, 'missing': <String>[]},
        'devices_registered': 1,
        'devices_reachable': 0,
        'delivery': 'registered_only',
      });

  @override
  Future<DeviceSharing> deviceSharing() async =>
      DeviceSharing.fromJson({'categories': {}});
}

Future<void> _pump(WidgetTester tester, Widget child) async {
  await tester.pumpWidget(MaterialApp(
    theme: pantheonTheme(Brightness.light),
    home: child,
  ));
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final prefs = AppPreferences.instance;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    prefs.laterApprovals.value = {};
    prefs.notificationsEnabled.value = true;
    prefs.notifApprovalParked.value = true;
    prefs.notifScheduleResults.value = true;
    prefs.notifMorningBrief.value = true;
    prefs.quietHoursEnabled.value = false;
    prefs.mutedSessions.value = {};
    prefs.onboardingChoices.value = {};
  });

  group('later approvals', () {
    test('badge count excludes later approvals', () {
      prefs.laterApprovals.value = {
        'a2':
            DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch,
      };
      expect(prefs.visibleApprovalCount(['a1', 'a2']), 1);
      expect(prefs.visibleApprovalCount(['a2']), 0);
    });

    testWidgets('later section shows while others are pending', (tester) async {
      prefs.laterApprovals.value = {
        'a2':
            DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch,
      };
      final pending = ValueNotifier<int>(0);
      await _pump(
          tester, ApprovalsScreen(api: _FakeApi(), pendingApprovals: pending));
      expect(find.text('Needs you, 1'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Saved for later, 1'), 200);
      await tester.pump();
      expect(find.text('Saved for later, 1'), findsOneWidget);
      expect(find.text('Show now'), findsOneWidget);
      expect(find.text('mail'), findsOneWidget);
      expect(pending.value, 1);
    });
  });

  group('notification gate', () {
    test('quiet hours never block approvals, but hold reports', () {
      final now = DateTime.now();
      prefs.quietHoursEnabled.value = true;
      prefs.quietStartMin.value = now.hour * 60 + now.minute;
      prefs.quietEndMin.value = (prefs.quietStartMin.value + 60) % (24 * 60);
      final svc = NotificationService.instance;
      expect(svc.shouldNotify(event: NotificationService.eventApprovalParked),
          isTrue);
      expect(svc.shouldNotify(event: NotificationService.eventScheduleResults),
          isFalse);
      expect(svc.shouldNotify(event: NotificationService.eventMorningBrief),
          isFalse);
    });

    test('shade buttons decide only approval payloads', () {
      NotificationResponse response(String? actionId, String? payload) =>
          NotificationResponse(
            notificationResponseType:
                NotificationResponseType.selectedNotificationAction,
            actionId: actionId,
            payload: payload,
          );
      expect(NotificationService.decisionFor(response('pantheon_grant', 'a1')),
          (approvalId: 'a1', grant: true));
      expect(NotificationService.decisionFor(response('pantheon_deny', 'a2')),
          (approvalId: 'a2', grant: false));
      expect(NotificationService.decisionFor(response('pantheon_grant', null)),
          isNull);
      expect(NotificationService.decisionFor(response('tap', 'a1')), isNull);
    });

    testWidgets('morning brief and live progress rows are honest',
        (tester) async {
      await _pump(tester, NotificationsScreen(api: _FakeApi()));
      await tester.scrollUntilVisible(find.text('Morning brief is ready'), 200);
      await tester.pump();
      expect(find.text('Morning brief is ready'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Live progress'), 200);
      await tester.pump();
      expect(find.text('Live progress'), findsOneWidget);
      expect(find.text('in-app only'), findsOneWidget);
      await tester.scrollUntilVisible(
          find.textContaining('Push is registered only.'), 200);
      await tester.pump();
      expect(find.textContaining('Push is registered only.'), findsOneWidget);
    });
  });

  group('connect back', () {
    testWidgets('no back at root, back when pushed', (tester) async {
      await _pump(
          tester,
          Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) =>
                        ConnectScreen(onConnected: (_, __) async {}),
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ));
      await tester.tap(find.text('open'));
      // The connect screen's orbs drift forever, so no pumpAndSettle.
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byTooltip('Back'), findsOneWidget);
      await tester.tap(find.byTooltip('Back'));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('open'), findsOneWidget);
    });
  });

  group('empty states', () {
    testWidgets('sessions empty offers New chat, search offers clear',
        (tester) async {
      await _pump(tester, SessionsScreen(api: _FakeApi()));
      expect(find.text('No chats yet'), findsOneWidget);
      expect(find.text('New chat'), findsWidgets);
      await tester.enterText(
          find.byType(TextField).first, 'nothing matches this');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(
          find.text('No results for "nothing matches this"'), findsOneWidget);
      expect(
          find.text('No chats match that search and filter.'), findsOneWidget);
      expect(find.text('Clear'), findsOneWidget);
      await tester.tap(find.text('Clear'));
      await tester.pumpAndSettle();
      expect(find.text('No chats yet'), findsOneWidget);
    });

    testWidgets('memory empty explains how it works', (tester) async {
      await _pump(tester, MemoryScreen(api: _FakeApi()));
      expect(find.text('How it works'), findsOneWidget);
      await tester.tap(find.text('How it works'));
      await tester.pumpAndSettle();
      expect(find.text('How memory works'), findsOneWidget);
    });
  });

  group('commitments and projects', () {
    testWidgets('editing a commitment calls updateCommitment', (tester) async {
      final api = _FakeApi();
      await _pump(tester, CommitmentsScreen(api: api));
      // No edit button in the design: tapping the goal card edits it.
      expect(find.byTooltip('Edit'), findsNothing);
      await tester.tap(find.text('Ship it'));
      await tester.pumpAndSettle();
      expect(find.text('Edit commitment'), findsOneWidget);
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(api.updatedCommitmentId, 'c1');
    });

    testWidgets('project meta shows and saves', (tester) async {
      final api = _FakeApi();
      await _pump(tester, ProjectsScreen(api: api));
      await tester.tap(find.text('pantheon'));
      await tester.pumpAndSettle();
      expect(find.text('Umar'), findsOneWidget);
      expect(find.textContaining('50.00'), findsOneWidget);
      await tester.tap(find.text('Edit details'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(api.savedMeta?['owner'], 'Umar');
    });

    testWidgets('sharing screen offers real sync, health honest',
        (tester) async {
      await _pump(tester, DeviceSharingScreen(api: _FakeApi()));
      expect(find.textContaining('Sync now'), findsOneWidget);
      expect(find.textContaining('nothing sent'), findsWidgets);
    });
  });

  group('onboarding', () {
    testWidgets('per-category rows, summary change links, first moves',
        (tester) async {
      var done = false;
      await _pump(
          tester, OnboardingScreen(api: _FakeApi(), onDone: () => done = true));
      for (final title in [
        'Photos and files',
        'Calendar and contacts',
        'Health',
        'Location'
      ]) {
        await tester.scrollUntilVisible(find.text(title), 200);
        expect(find.text(title), findsOneWidget);
      }
      await tester.scrollUntilVisible(find.text('Continue'), 200);
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.text('Change'), findsWidgets);
      await tester.scrollUntilVisible(
          find.text('Ask for something small'), 200);
      expect(find.text('Ask for something small'), findsOneWidget);
      expect(find.text('Check Activity'), findsOneWidget);
      expect(find.text('Set a commitment'), findsOneWidget);
      expect(done, isFalse);
    });
  });
}
