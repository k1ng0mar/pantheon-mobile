import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:pantheon_mobile/models/models.dart';
import 'package:pantheon_mobile/screens/artifacts_screen.dart';
import 'package:pantheon_mobile/services/pantheon_api.dart';
import 'package:pantheon_mobile/theme.dart';

class _FakeApi extends PantheonApi {
  final List<DesignStudio> studios;
  _FakeApi(this.studios) : super(baseUrl: 'http://localhost', token: 'test');

  @override
  Future<List<DesignStudio>> designStudios() async => studios;
}

DesignStudio _studio() => DesignStudio.fromJson({
      'id': 1,
      'root': 'abc',
      'name': 'Landing page',
      'artifact_type': 'website',
      'brief': 'A launch page for the new thing.',
      'artboards': [
        {'name': 'home', 'versions': 3, 'latest': 3, 'state': 'pass'},
        {'name': 'pricing', 'versions': 1, 'latest': 1, 'state': 'failing'},
      ],
      'outstanding': 1,
    });

void main() {
  Future<void> pump(WidgetTester tester, List<DesignStudio> studios) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: pantheonTheme(Brightness.light),
        home: ArtifactsScreen(api: _FakeApi(studios)),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('lists studios with their artboards and gate states', (
    tester,
  ) async {
    await pump(tester, [_studio()]);

    expect(find.text('Landing page'), findsOneWidget);
    expect(find.text('website'), findsOneWidget);
    expect(find.text('home'), findsOneWidget);
    expect(find.text('PASSED'), findsOneWidget);
    expect(find.text('pricing'), findsOneWidget);
    expect(find.text('FAILING'), findsOneWidget);
  });

  testWidgets('an install with no design history says so', (tester) async {
    await pump(tester, const []);

    expect(find.text('No artifacts yet'), findsOneWidget);
  });
}
