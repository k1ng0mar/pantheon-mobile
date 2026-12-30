import 'package:flutter/material.dart';
import 'package:openui_lang/openui_lang.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pantheon_mobile/models/models.dart';
import 'package:pantheon_mobile/screens/check_connection_screen.dart';
import 'package:pantheon_mobile/screens/command_palette_screen.dart';
import 'package:pantheon_mobile/screens/models_screen.dart';
import 'package:pantheon_mobile/services/pantheon_api.dart';
import 'package:pantheon_mobile/services/surface_api.dart';
import 'package:pantheon_mobile/theme.dart';
import 'package:pantheon_mobile/widgets/chat_markdown.dart';
import 'package:pantheon_mobile/widgets/commit_sheet.dart';
import 'package:pantheon_mobile/widgets/simple_chart.dart';
import 'package:pantheon_mobile/widgets/ui_components.dart';

class FakeApi extends PantheonApi {
  FakeApi() : super(baseUrl: 'http://127.0.0.1:1', token: 'test-token');

  Map<String, dynamic> configValues = {
    'model': {
      'provider': 'anthropic',
      'model': 'claude-sonnet',
      'fallbacks': [
        {'provider': 'openai', 'model': 'gpt-4o-mini'},
        {'provider': 'groq', 'model': 'llama-3.3'},
      ],
    },
    'permission_mode': 'ask',
  };
  final List<Map<String, dynamic>> putCalls = [];
  List<FileCheckpoint> checkpoints = [
    const FileCheckpoint(id: 'cp1', createdMs: 1, ledgerSeq: 1, files: [
      CheckpointFile(path: 'lib/a.dart', existed: true, kept: false),
    ]),
  ];

  @override
  Future<ConfigDoc> getConfig() async =>
      ConfigDoc(path: 'config.toml', values: configValues, raw: '');

  @override
  Future<List<String>> putConfig(Map<String, dynamic> changes) async {
    putCalls.add(changes);
    return changes.keys.toList();
  }

  @override
  Future<List<PantheonRun>> runs(
          {String? q, String? status, String? agent, int limit = 100}) async =>
      [
        PantheonRun(
          id: 'run-1',
          status: 'completed',
          createdMs: 1,
          title: 'Fix the gate',
          model: 'claude-sonnet',
          inputTokens: 10,
          outputTokens: 5,
          costUsd: 0,
          turns: 1,
          toolCalls: 0,
          approvalsPending: 0,
        ),
      ];

  @override
  Future<List<ChatCommand>> chatCommands() async => const [
        ChatCommand(name: 'compress', desc: 'compress context now'),
      ];

  @override
  Future<List<MemoryEntry>> memoryEntries({String? q, int limit = 200}) async =>
      [MemoryEntry(key: 'gate rule', value: 'Never skip the gate check')];

  @override
  Future<List<ConfigField>> configSchema() async => [
        ConfigField(path: 'permission_mode', type: 'string', value: 'ask'),
      ];

  @override
  Future<List<FileCheckpoint>> fileCheckpoints() async => checkpoints;

  @override
  Future<void> keepCheckpointFile(String id, String path) async {
    checkpoints = [
      const FileCheckpoint(id: 'cp1', createdMs: 1, ledgerSeq: 1, files: [
        CheckpointFile(path: 'lib/a.dart', existed: true, kept: true),
      ]),
    ];
  }
}

Widget harness(Widget child) => MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: child)),
    );

void main() {
  setUp(() => P.apply(Brightness.dark));

  group('catalog parsing', () {
    test('provider rows parse with key state and context limits', () {
      final p = CatalogProvider.fromJson({
        'id': 'anthropic',
        'label': 'Anthropic',
        'key_env': 'ANTHROPIC_API_KEY',
        'has_key': true,
        'key_count': 2,
        'source': 'live',
        'models': [
          {
            'id': 'claude-sonnet',
            'reasoning': true,
            'vision': true,
            'context_limit': 200000,
          },
        ],
      });
      expect(p.hasKey, isTrue);
      expect(p.keyCount, 2);
      expect(p.recommended, isFalse,
          reason: 'backend does not send it, never invent it');
      expect(p.models.single.contextLimit, 200000);
      expect(p.modelById('claude-sonnet')?.reasoning, isTrue);
    });

    test('custom model lists parse openai and anthropic shapes', () {
      final a = parseCustomModelList(
          '{"data":[{"id":"m1","context_length":128000},{"id":"m2"}]}');
      expect(a.map((m) => m.id), ['m1', 'm2']);
      expect(a.first.contextLimit, 128000);
      final b = parseCustomModelList('{"models":["x","y"]}');
      expect(b.map((m) => m.id), ['x', 'y']);
      expect(() => parseCustomModelList('{"nope":[]}'), throwsFormatException);
    });
  });

  group('context helpers', () {
    test('breakdown splits transcript and keeps reported totals', () {
      final run = PantheonRun(
        id: 'r',
        status: 'completed',
        createdMs: 1,
        title: 't',
        inputTokens: 100,
        outputTokens: 50,
        costUsd: 0,
        turns: 1,
        toolCalls: 0,
        approvalsPending: 0,
        contextTokens: const ContextTokens(input: 100, output: 50, total: 150),
        transcript: [
          TranscriptItem(type: 'message', role: 'user', content: 'x' * 40),
          TranscriptItem(type: 'message', role: 'tool', content: 'y' * 80),
          TranscriptItem(type: 'reasoning', content: 'z' * 20),
        ],
      );
      final b = contextBreakdownFor(run);
      expect(b.conversation, 10);
      expect(b.toolResults, 20);
      expect(b.reasoning, 5);
      expect(b.reportedTotal, 150);
    });

    test('fmtTokens compacts', () {
      expect(fmtTokens(950), '950');
      expect(fmtTokens(12400), '12k');
      expect(fmtTokens(983000), '983k');
      expect(fmtTokens(1200000), '1.2M');
    });

    test('turn mapping and turn ids come from the timeline', () {
      final items = [
        TranscriptItem(type: 'message', role: 'user', content: 'a'),
        TranscriptItem(type: 'message', role: 'assistant', content: 'b'),
        TranscriptItem(type: 'message', role: 'user', content: 'c'),
      ];
      expect(userTurnForIndex(items, 1), 1);
      expect(userTurnForIndex(items, 2), 2);
      final timeline = [
        TimelineItem(seq: 1, tsMs: 1, kind: 'turn_started', detail: 'turn t1'),
        TimelineItem(seq: 2, tsMs: 2, kind: 'turn_started', detail: 'turn t2'),
      ];
      expect(turnIdForUserTurn(timeline, 2), 't2');
      expect(turnIdForUserTurn(timeline, 3), isNull);
    });

    test('pin ids are stable per message', () {
      expect(messagePinId(3, 'hello'), messagePinId(3, 'hello'));
      expect(messagePinId(3, 'hello'), isNot(messagePinId(4, 'hello')));
    });
  });

  group('commit gate', () {
    test('needs a message and a kept file', () {
      expect(commitGateOpen('', 1), isFalse);
      expect(commitGateOpen('fix it', 0), isFalse);
      expect(commitGateOpen('fix it', 1), isTrue);
    });

    test('request message names files, message, and no push', () {
      final m = commitRequestMessage('fix the gate', ['lib/a.dart']);
      expect(m, contains('fix the gate'));
      expect(m, contains('- lib/a.dart'));
      expect(m, contains('Do not push'));
    });
  });

  group('connection diagnosis', () {
    test('each failure class gets its own fix', () {
      expect(diagnoseConnection(stage: 'Sign-in', status: 401).fix,
          contains('token'));
      expect(diagnoseConnection(stage: 'Live link', status: 404).fix,
          contains('Update'));
      expect(diagnoseConnection(stage: 'Server access', timedOut: true).detail,
          contains('No answer'));
      expect(diagnoseConnection(stage: 'Server access', unreachable: true).fix,
          contains('same Wi-Fi'));
      expect(diagnoseConnection(stage: 'Live link', status: 500).detail,
          contains('500'));
    });
  });

  test('palette settings filter is substring over title and subtitle', () {
    final items = [
      PaletteSetting(
          title: 'Models',
          subtitle: 'fallbacks and keys',
          icon: Icons.smart_toy_outlined,
          onTap: () {}),
      PaletteSetting(
          title: 'Voice',
          subtitle: 'live mode',
          icon: Icons.mic_outlined,
          onTap: () {}),
    ];
    expect(filterPaletteSettings(items, 'fall').single.title, 'Models');
    expect(filterPaletteSettings(items, '').length, 2);
    expect(filterPaletteSettings(items, 'zzz'), isEmpty);
  });

  testWidgets('markdown renders data-uri images', (tester) async {
    const png =
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8Xw8AAwMCAO+ip1sAAAAASUVORK5CYII=';
    await tester.pumpWidget(harness(const ChatMarkdown(
      text: 'Here:\n\n![dot](data:image/png;base64,$png)',
      textStyle: TextStyle(fontSize: 14),
    )));
    await tester.pump();
    expect(find.byType(Image), findsOneWidget);
    expect(find.byType(MarkdownImage), findsOneWidget);
  });

  testWidgets('numeric markdown table flips to a real chart', (tester) async {
    await tester.pumpWidget(harness(const ChatMarkdown(
      text: '| Name | Score |\n| --- | --- |\n| Alpha | 10 |\n| Beta | 30 |',
      textStyle: TextStyle(fontSize: 14),
    )));
    await tester.pump();
    expect(find.text('Chart · Score'), findsOneWidget);
    await tester.tap(find.text('Chart · Score'));
    await tester.pump();
    expect(find.byType(SimpleChart), findsOneWidget);
    expect(find.text('Alpha'), findsOneWidget);
    expect(find.text('30'), findsOneWidget);
  });

  testWidgets('pasted text collapses to a chip and expands', (tester) async {
    final text = List.generate(20, (i) => 'line $i').join('\n');
    expect(PastedTextChip.shouldCollapse(text), isTrue);
    expect(PastedTextChip.shouldCollapse('short'), isFalse);
    await tester.pumpWidget(harness(PastedTextChip(
      text: text,
      onDark: true,
      child: const Text('FULL BODY'),
    )));
    expect(find.text('Pasted text · 20 lines'), findsOneWidget);
    expect(find.text('FULL BODY'), findsNothing);
    await tester.tap(find.text('Pasted text · 20 lines'));
    await tester.pump();
    expect(find.text('FULL BODY'), findsOneWidget);
  });

  testWidgets('simple chart draws bar, line and pie from data', (tester) async {
    for (final type in ['bar', 'line', 'pie']) {
      await tester.pumpWidget(harness(SimpleChart(
        type: type,
        labels: const ['A', 'B'],
        values: const [3, 7],
      )));
      await tester.pump();
      expect(find.byType(CustomPaint), findsWidgets, reason: type);
      expect(find.text('7'), findsOneWidget, reason: type);
    }
  });

  testWidgets('ui chart component renders a plot, not a fallback list',
      (tester) async {
    await tester.pumpWidget(harness(UiChartView(
      chart: UiChart(
        chartType: 'bar',
        labels: const ['Mon', 'Tue'],
        series: [
          UiSeries(name: 'runs', values: const [2, 5]),
        ],
        title: 'Runs',
      ),
    )));
    await tester.pump();
    expect(find.byType(BarChartWidget), findsOneWidget);
    expect(find.text('Runs'), findsOneWidget);
  });

  testWidgets('models screen shows fallbacks, approval mode, dirty save',
      (tester) async {
    final api = FakeApi();
    await tester.pumpWidget(MaterialApp(home: ModelsScreen(api: api)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    // The default row carries the model name now, under the
    // DEFAULT section label.
    expect(find.text('DEFAULT'), findsOneWidget);
    expect(find.text('claude-sonnet'), findsOneWidget);
    // Fallbacks and approval mode are their own pages now (designs
    // 63/64); the models list carries nav rows with current state.
    final listScrollable = find
        .descendant(
            of: find.byType(ListView), matching: find.byType(Scrollable))
        .first;
    await tester.scrollUntilVisible(find.text('Model fallbacks'), 300,
        scrollable: listScrollable);
    await tester.pump();
    expect(find.text('2 set'), findsOneWidget);
    expect(find.text('Approval mode'), findsOneWidget);
    expect(find.text('Ask first'), findsOneWidget);
    // Into the fallbacks page.
    await tester.tap(find.text('Model fallbacks'));
    await tester.pumpAndSettle();
    expect(find.text('Model fallbacks'), findsOneWidget);
    expect(find.text('gpt-4o-mini'), findsOneWidget);
    expect(find.text('llama-3.3'), findsOneWidget);
    expect(find.textContaining('Save is off because nothing changed yet.'),
        findsOneWidget);
    // Reorder: move the first fallback down, save opens.
    await tester.tap(find.text('Move down'));
    await tester.pump();
    expect(find.textContaining('Save is off because nothing changed yet.'),
        findsNothing);
    expect(tester.getTopLeft(find.text('llama-3.3')).dy,
        lessThan(tester.getTopLeft(find.text('gpt-4o-mini')).dy));
    // Back to models, then into the approval mode page.
    await tester.tap(find.byIcon(Icons.chevron_left_rounded).first);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Approval mode'), 300,
        scrollable: listScrollable);
    await tester.pump();
    await tester.tap(find.text('Approval mode'));
    await tester.pumpAndSettle();
    expect(find.text('Approval mode'), findsOneWidget);
    expect(find.text('Ask first'), findsOneWidget);
    expect(find.text('Current'), findsOneWidget);
    expect(find.text('Smart'), findsOneWidget);
    expect(find.text('Full access'), findsOneWidget);
  });

  testWidgets('models empty state sets up a provider in app', (tester) async {
    final api = FakeApi()
      ..configValues = {
        'nightly': {'enabled': false}
      };
    await tester.pumpWidget(MaterialApp(home: ModelsScreen(api: api)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('No model yet'), findsOneWidget);
    expect(find.textContaining('pantheon setup'), findsNothing);
    expect(find.text('Add a provider'), findsOneWidget);
  });

  test('model picker hides unset provider catalog lists', () {
    const keyed = CatalogProvider(
      id: 'tokenrouter',
      label: 'TokenRouter',
      hasKey: true,
      keyCount: 1,
      models: [CatalogModel(id: 'deepseek-free')],
    );
    const unset = CatalogProvider(
      id: 'nous',
      label: 'Nous Research',
      recommended: true,
      models: [CatalogModel(id: 'Hermes-4-70B')],
    );
    expect(pickerModelsFor(keyed).map((m) => m.id), ['deepseek-free']);
    expect(pickerModelsFor(unset), isEmpty);
    expect(
      pickerModelsFor(unset,
              currentProvider: 'nous', currentModel: 'Hermes-4-70B')
          .map((m) => m.id),
      ['Hermes-4-70B'],
      reason: 'current selection stays visible, nothing else does',
    );
  });

  testWidgets('command palette searches every section', (tester) async {
    final api = FakeApi();
    await tester.pumpWidget(MaterialApp(
      home: CommandPaletteScreen(
        api: api,
        settings: [
          PaletteSetting(
              title: 'Models',
              subtitle: 'fallbacks',
              icon: Icons.smart_toy_outlined,
              onTap: () {}),
        ],
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Fix the gate'), findsOneWidget);
    expect(find.text('/compress'), findsOneWidget);
    expect(find.text('gate rule'), findsOneWidget);
    expect(find.text('Models'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'permission');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('permission_mode'), findsOneWidget);
  });

  testWidgets('commit sheet keeps a file, gates on message, sends request',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final api = FakeApi();
    String? sent;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => ElevatedButton(
            onPressed: () => showCommitSheet(
              context,
              api: api,
              onSendMessage: (m) async => sent = m,
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('lib/a.dart'), findsOneWidget);
    expect(
        find.text('Keep at least one file to open the gate.'), findsOneWidget);
    await tester.tap(find.text('Keep'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('1 kept file will be staged.'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'fix a');
    await tester.pump();
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Ask agent to commit'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(sent, contains('fix a'));
    expect(sent, contains('lib/a.dart'));
  });

  testWidgets('check connection stages fail honestly on a dead server',
      (tester) async {
    final api = FakeApi();
    await tester.pumpWidget(MaterialApp(home: CheckConnectionScreen(api: api)));
    await tester.pump();
    // The test HttpClient answers 400, so stage one fails with a
    // diagnosis and the rest are skipped, never fake-passed.
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Server access'), findsOneWidget);
    expect(find.text('Sign-in'), findsOneWidget);
    expect(find.text('Test again'), findsOneWidget);
    expect(find.text('Edit server URL'), findsOneWidget);
    expect(find.textContaining('Not checked'), findsWidgets);
  });
}
