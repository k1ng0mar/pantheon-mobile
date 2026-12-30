import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:pantheon_mobile/models/models.dart';
import 'package:pantheon_mobile/services/pantheon_api.dart';
import 'package:pantheon_mobile/theme.dart';
import 'package:pantheon_mobile/widgets/sessions_sidebar.dart';

class _FakeApi extends PantheonApi {
  _FakeApi() : super(baseUrl: 'http://pantheon.local:18789', token: 'test');

  @override
  Future<List<PantheonRun>> runs(
          {String? q, String? status, String? agent, int limit = 100}) async =>
      [
        _run('home', 'Assignment', hoursAgo: 1, pinned: true),
        _run('r1', 'Find existing birdhouse project', minsAgo: 4),
        _run('r2', 'Check the-tree project directory', hoursAgo: 1),
        _run('r3', 'Review pages.dev',
            hoursAgo: 16, status: 'running', project: 'Pages'),
        _run('r4', 'Prioritize chemistry and English', daysAgo: 1),
      ];

  @override
  Future<List<RunProject>> getProjects() async => [
        RunProject(name: 'Pages', runs: const ['r3']),
      ];

  @override
  Future<ConfigDoc> getConfig() async => ConfigDoc(
        path: 'config.toml',
        values: const {'agent': 'Nyx'},
        raw: '',
      );

  PantheonRun _run(
    String id,
    String title, {
    int minsAgo = 0,
    int hoursAgo = 0,
    int daysAgo = 0,
    bool pinned = false,
    String status = 'completed',
    String? project,
  }) {
    final ms = DateTime.now()
        .subtract(Duration(days: daysAgo, hours: hoursAgo, minutes: minsAgo))
        .millisecondsSinceEpoch;
    return PantheonRun(
      id: id,
      status: status,
      createdMs: ms,
      updatedMs: ms,
      title: title,
      inputTokens: 0,
      outputTokens: 0,
      costUsd: 0,
      turns: 1,
      toolCalls: 0,
      approvalsPending: 0,
      pinned: pinned,
      project: project,
    );
  }
}

void main() {
  setUpAll(() => SharedPreferences.setMockInitialValues({}));

  Future<List<String>> pumpSidebar(
    WidgetTester tester, {
    List<String>? opened,
    List<String>? newChats,
    bool agentsTapped = false,
  }) async {
    await tester.pumpWidget(MaterialApp(
      theme: pantheonTheme(Brightness.light),
      home: Scaffold(
        body: SessionsSidebar(
          api: _FakeApi(),
          onOpenRun: (id) => opened?.add(id),
          onNewChat: (name) => newChats?.add(name),
          onOpenAgents: () {},
        ),
      ),
    ));
    await tester.pumpAndSettle();
    return const [];
  }

  testWidgets('renders the mockup sections, host line and agent',
      (tester) async {
    await pumpSidebar(tester);

    expect(find.text('Pantheon'), findsOneWidget);
    expect(find.text('pantheon.local:18789'), findsOneWidget);
    expect(find.text('Nyx'), findsOneWidget);
    expect(find.text('All projects'), findsOneWidget);
    expect(find.text('PINNED'), findsOneWidget);
    expect(find.text('TODAY'), findsOneWidget);
    expect(find.text('YESTERDAY'), findsOneWidget);
    expect(find.text('Assignment'), findsOneWidget);
    expect(find.text('Find existing birdhouse project'), findsOneWidget);
    expect(find.text('Review pages.dev'), findsOneWidget);
    expect(find.text('Sessions'), findsOneWidget);
    expect(find.text('Agents'), findsOneWidget);
  });

  testWidgets('tapping a row opens that session', (tester) async {
    final opened = <String>[];
    await pumpSidebar(tester, opened: opened);

    await tester.tap(find.text('Review pages.dev'));
    await tester.pump();

    expect(opened, ['r3']);
  });

  testWidgets('search narrows the list', (tester) async {
    await pumpSidebar(tester);

    await tester.tap(find.bySemanticsLabel('Search sessions'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'birdhouse');
    await tester.pump();

    expect(find.text('Find existing birdhouse project'), findsOneWidget);
    expect(find.text('Review pages.dev'), findsNothing);
  });

  testWidgets('project filter picks one project', (tester) async {
    await pumpSidebar(tester);

    await tester.tap(find.text('All projects'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pages').last);
    await tester.pumpAndSettle();

    expect(find.text('Review pages.dev'), findsOneWidget);
    expect(find.text('Find existing birdhouse project'), findsNothing);
  });

  testWidgets('compose button asks for a new chat with the active agent',
      (tester) async {
    final names = <String>[];
    await pumpSidebar(tester, newChats: names);

    await tester.tap(find.bySemanticsLabel('New chat').first);
    await tester.pump();

    expect(names, ['Nyx']);
  });
}
