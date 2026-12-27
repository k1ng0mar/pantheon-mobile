import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:pantheon_mobile/services/pantheon_api.dart';
import 'package:pantheon_mobile/theme.dart';
import 'package:pantheon_mobile/widgets/home_composer.dart';

void main() {
  PantheonApi api() =>
      PantheonApi(baseUrl: 'http://127.0.0.1:7171', token: 'test');

  Future<void> pump(WidgetTester tester, {VoidCallback? onPickAgent}) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: HomeComposer(api: api(), onPickAgent: onPickAgent ?? () {}),
      ),
    ));
  }

  Icon sendIcon(WidgetTester tester) =>
      tester.widget<Icon>(find.byIcon(Icons.arrow_upward_rounded));

  testWidgets('send appears only once there is something to send',
      (tester) async {
    await pump(tester);

    // Empty draft: no send arrow (the mic sits there instead).
    expect(find.byIcon(Icons.arrow_upward_rounded), findsNothing);

    await tester.enterText(find.byType(TextField), 'triage the inbox');
    await tester.pump();

    expect(sendIcon(tester).color, Colors.white);
  });

  testWidgets('the avatar is the full path, not decoration', (tester) async {
    var picked = false;
    await pump(tester, onPickAgent: () => picked = true);

    // The avatar shows the active scope's initial.
    await tester.tap(find.text('P'));
    await tester.pump();
    expect(picked, isTrue);
  });

  testWidgets('a draft that fails to send is not thrown away', (tester) async {
    await pump(tester);
    await tester.enterText(find.byType(TextField), 'half written thought');
    await tester.pump();

    // The test HTTP client answers everything, so createRun fails here.
    // That is the point: a failed start must not consume the draft.
    await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('half written thought'), findsOneWidget);
  });
}
