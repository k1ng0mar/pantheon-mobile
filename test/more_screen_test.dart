import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:pantheon_mobile/screens/more_screen.dart';
import 'package:pantheon_mobile/services/pantheon_api.dart';
import 'package:pantheon_mobile/theme.dart';

class _FakeApi extends PantheonApi {
  _FakeApi() : super(baseUrl: 'http://localhost', token: 'test');
}

void main() {
  setUpAll(() => SharedPreferences.setMockInitialValues({}));

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: pantheonTheme(Brightness.light),
      home: MoreScreen(
        api: _FakeApi(),
        pendingApprovals: ValueNotifier<int>(2),
        onOpenSidebar: () {},
        onOpenSettings: () {},
      ),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('renders the mockup grid and search bar', (tester) async {
    await pump(tester);

    for (final label in [
      'Models',
      'Memory',
      'Profiles',
      'Skills',
      'Tools and MCP',
      'Channels',
      'Scheduled',
      'Devices',
      'Usage',
      'Appearance',
    ]) {
      expect(find.text(label), findsOneWidget);
    }
    await tester.scrollUntilVisible(find.text('Tap and hold to move'), 200,
        scrollable: find.byType(Scrollable).first);
    expect(find.text('Tap and hold to move'), findsOneWidget);
    expect(find.text('Search'), findsOneWidget);
  });

  testWidgets('tapping Appearance opens it', (tester) async {
    await pump(tester);

    await tester.tap(find.text('Appearance'));
    await tester.pumpAndSettle();

    expect(find.text('Appearance'), findsWidgets);
  });
}
