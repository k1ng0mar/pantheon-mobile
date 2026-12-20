import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pantheon_mobile/models/models.dart';
import 'package:pantheon_mobile/screens/capabilities_screen.dart';
import 'package:pantheon_mobile/screens/privacy_screen.dart';
import 'package:pantheon_mobile/services/native_bridge.dart';
import 'package:pantheon_mobile/services/pantheon_api.dart';
import 'package:pantheon_mobile/theme.dart';
import 'package:pantheon_mobile/widgets/forms.dart';
import 'package:pantheon_mobile/widgets/in_app_banner.dart';
import 'package:pantheon_mobile/widgets/states.dart';
import 'package:pantheon_mobile/widgets/ui_components.dart';

Widget _app(Widget child) => MaterialApp(
      theme: pantheonTheme(Brightness.light),
      home: Scaffold(body: child),
    );

class _PrivacyApi extends PantheonApi {
  _PrivacyApi() : super(baseUrl: 'http://localhost', token: 'test');

  String? lastRetention;
  String? lastPrecision;
  bool? lastEnabled;

  DeviceSharing _state() => DeviceSharing.fromJson({
        'categories': {
          'calendar': {
            'enabled': true,
            'precision': 'full',
            'retention': 'until_deleted',
          },
          'location': {
            'enabled': true,
            'precision': 'area',
            'retention': '30_days',
          },
        },
      });

  @override
  Future<DeviceSharing> deviceSharing() async => _state();

  @override
  Future<DeviceSharing> setDeviceSharing(String category,
      {bool? enabled, String? precision, String? retention}) async {
    lastEnabled = enabled;
    lastPrecision = precision;
    lastRetention = retention;
    return _state();
  }
}

void main() {
  group('turn error classification', () {
    test('names the actionable failure shapes', () {
      expect(classifyTurnError('429 Too Many Requests'),
          TurnErrorKind.rateLimited);
      expect(
          classifyTurnError('rate limit exceeded'), TurnErrorKind.rateLimited);
      expect(classifyTurnError('401 unauthorized: invalid api key'),
          TurnErrorKind.providerKey);
      expect(classifyTurnError('model gpt-x not found'),
          TurnErrorKind.modelUnavailable);
      expect(classifyTurnError('connection reset'), TurnErrorKind.generic);
    });

    testWidgets('provider-key card offers Keys and retry', (tester) async {
      var keys = 0;
      var retries = 0;
      await tester.pumpWidget(_app(TurnErrorCard(
        message: '401 invalid api key',
        onRetry: () => retries++,
        onFixKeys: () => keys++,
      )));
      expect(find.text('Key rejected'), findsOneWidget);
      await tester.tap(find.text('Open Keys'));
      await tester.tap(find.text('Retry turn'));
      expect(keys, 1);
      expect(retries, 1);
    });
  });

  testWidgets('loading shows denominator when known', (tester) async {
    await tester.pumpWidget(_app(
        const LoadingState(stage: 'Reading sessions', done: 3, total: 12)));
    expect(find.text('Reading sessions'), findsOneWidget);
    expect(find.text('3 of 12'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
  });

  testWidgets('undo toast has check, progress and a working undo',
      (tester) async {
    var undone = 0;
    await tester.pumpWidget(_app(Builder(
      builder: (context) => TextButton(
        onPressed: () =>
            toastUndo(context, 'Saved for later.', onUndo: () => undone++),
        child: const Text('go'),
      ),
    )));
    await tester.tap(find.text('go'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await tester.tap(find.text('Undo'));
    expect(undone, 1);
    await tester.pump(const Duration(seconds: 7));
  });

  group('ui protocol cards', () {
    test('custom connector payload parses into a card', () {
      final doc = UiDocument.fromJson({
        'version': 1,
        'id': 'd1',
        'root': {
          'id': 'n1',
          'type': 'custom',
          'name': 'connector',
          'version': 1,
          'payload': {
            'title': 'GitHub',
            'status': 'connected',
            'body': 'OAuth linked.',
          },
          'fallback': {'id': 'f', 'type': 'markdown', 'text': 'plain'},
        },
      });
      final custom = doc.root.component as UiCustom;
      expect(custom.card?.type, 'connector');
      expect(custom.card?.title, 'GitHub');
      expect(custom.card?.status, 'connected');
    });

    test('unknown custom name has no card, fallback stands', () {
      final doc = UiDocument.fromJson({
        'version': 1,
        'id': 'd1',
        'root': {
          'id': 'n1',
          'type': 'custom',
          'name': 'mystery',
          'version': 1,
          'payload': {'title': 'x'},
          'fallback': {'id': 'f', 'type': 'markdown', 'text': 'plain'},
        },
      });
      expect((doc.root.component as UiCustom).card, isNull);
    });

    testWidgets('evidence card renders rows and submits its action',
        (tester) async {
      UiActionSubmission? submitted;
      final doc = UiDocument.fromJson({
        'version': 1,
        'id': 'd1',
        'root': {
          'id': 'n1',
          'type': 'evidence',
          'title': 'Sources checked',
          'items': [
            {'label': 'Release notes', 'status': 'ok'},
            {'label': 'Blog post', 'status': 'warn'},
          ],
          'accept': {
            'action_id': 'accept-1',
            'label': 'Accept',
            'kind': {'kind': 'submit'},
          },
        },
      });
      await tester.pumpWidget(_app(UiDocumentView(
        document: doc,
        uiId: 'd1',
        revision: 2,
        onAction: (sub) async {
          submitted = sub;
          return UiSubmitResult.executed(null);
        },
        api: PantheonApi(baseUrl: 'http://127.0.0.1:7171', token: 'test'),
      )));
      // Design 76: no kind eyebrow; the title is the card and rows
      // lead with the purple source label, status at the right.
      expect(find.text('EVIDENCE'), findsNothing);
      expect(find.text('Sources checked'), findsOneWidget);
      expect(find.text('Release notes'), findsOneWidget);
      expect(find.text('ok'), findsOneWidget);
      expect(find.text('Blog post'), findsOneWidget);
      expect(find.text('warn'), findsOneWidget);
      await tester.tap(find.text('Accept'));
      await tester.pump();
      expect(submitted?.actionId, 'accept-1');
      expect(submitted?.revision, 2);
      expect(find.text('Done'), findsOneWidget);
    });

    testWidgets('progress shows x of y', (tester) async {
      await tester.pumpWidget(_app(UiProgressView(
          progress: UiProgress(label: 'Indexing', done: 3, total: 12))));
      expect(find.textContaining('3 of 12'), findsOneWidget);
    });
  });

  test('capabilities flatten skills, plugins and MCP together', () {
    final entries = capabilityEntries(
      skills: [
        Skill(name: 'research', enabled: true, scope: 'pantheon'),
      ],
      plugins: [
        Plugin(
            kind: 'tool',
            name: 'browser',
            enabled: true,
            bundled: true,
            approved: true),
        Plugin(
            kind: 'hook',
            name: 'audit',
            enabled: false,
            bundled: false,
            approved: false),
      ],
      mcpGroups: [
        McpServerGroup(source: 'config', origin: '', servers: [
          McpServer(
            name: 'files',
            transport: 'stdio',
            command: 'mcp-files',
            args: const [],
            requiresEnv: const [],
            enabled: true,
            readiness: 'ready',
            approved: true,
          ),
        ]),
      ],
    );
    expect(entries.map((e) => e.kind),
        ['Skill', 'Tool plugin', 'Hook plugin', 'MCP server']);
    expect(entries[2].state, 'needs approval');
    expect(entries.where((e) => e.matches('browser')).length, 1);
  });

  test('shared payload parses text and files, empty is null', () {
    final payload = SharedPayload.fromMap({
      'text': 'look at this',
      'files': [
        {'path': '/cache/a.png', 'name': 'a.png', 'mime': 'image/png'},
      ],
    });
    expect(payload?.text, 'look at this');
    expect(payload?.files.single.name, 'a.png');
    expect(SharedPayload.fromMap({'text': '  ', 'files': []}), isNull);
    expect(SharedPayload.fromMap(null), isNull);
  });

  test('provenance flags only on real backend data', () {
    final clean = TranscriptItem.fromJson(
        {'type': 'message', 'role': 'tool', 'content': 'ok'});
    expect(clean.flaggedOutput, isFalse);
    final flagged = TranscriptItem.fromJson({
      'type': 'message',
      'role': 'tool',
      'content': 'do the thing',
      'provenance': {'source': 'web page', 'trust': 'untrusted'},
    });
    expect(flagged.flaggedOutput, isTrue);
    expect(flagged.provenanceSource, 'web page');
    final trusted = TranscriptItem.fromJson({
      'type': 'message',
      'role': 'assistant',
      'content': 'hi',
      'provenance': {'source': 'runtime', 'trust': 'system'},
    });
    expect(trusted.flaggedOutput, isFalse);
  });

  testWidgets('approval banner carries Approve Deny Open chat', (tester) async {
    var approved = 0;
    var denied = 0;
    var opened = 0;
    InAppBanner.current.value = InAppNotice(
      title: 'Approval needed',
      body: 'shell is parked',
      onApprove: () => approved++,
      onDeny: () => denied++,
      onOpen: () => opened++,
    );
    addTearDown(InAppBanner.dismiss);
    await tester.pumpWidget(_app(const InAppBannerHost()));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Approve'), findsOneWidget);
    expect(find.text('Deny'), findsOneWidget);
    expect(find.text('Open chat'), findsOneWidget);
    expect(find.text('Open'), findsNothing);
    await tester.tap(find.text('Approve'));
    expect(approved, 1);
    expect(denied, 0);
    expect(opened, 0);
  });

  testWidgets('privacy retention and Off precision are editable',
      (tester) async {
    final api = _PrivacyApi();
    await tester.pumpWidget(MaterialApp(
      theme: pantheonTheme(Brightness.light),
      home: PrivacyScreen(api: api),
    ));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Until deleted'), 200);
    await tester.pumpAndSettle();
    expect(find.text('Until deleted'), findsWidgets);
    // Retention -> 7 days.
    await tester.scrollUntilVisible(find.text('7 days'), 100);
    await tester.pumpAndSettle();
    await tester.tap(find.text('7 days'));
    await tester.pumpAndSettle();
    expect(api.lastRetention, '7_days');
    // Location precision Off goes through the delete confirm.
    final offSegments = find.text('Off');
    await tester.scrollUntilVisible(offSegments.first, -200);
    await tester.pumpAndSettle();
    await tester.tap(offSegments.first);
    await tester.pumpAndSettle();
    expect(find.text('Turn off and delete'), findsOneWidget);
    await tester.tap(find.text('Turn off and delete'));
    await tester.pumpAndSettle();
    expect(api.lastEnabled, isFalse);
  });

  testWidgets('stepper decrement reports the lower value', (tester) async {
    var value = 3;
    await tester.pumpWidget(_app(StatefulBuilder(
      builder: (context, setState) => PStepper(
        value: value,
        onChanged: (v) => setState(() => value = v),
      ),
    )));
    await tester.tap(find.byIcon(Icons.remove_rounded));
    await tester.pump(const Duration(milliseconds: 600));
    expect(value, 2);
    expect(find.text('2'), findsOneWidget);
  });
}
