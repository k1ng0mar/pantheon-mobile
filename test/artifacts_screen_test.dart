import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:pantheon_mobile/models/models.dart';
import 'package:pantheon_mobile/screens/artifacts_screen.dart';
import 'package:pantheon_mobile/services/pantheon_api.dart';
import 'package:pantheon_mobile/theme.dart';

class _FakeApi extends PantheonApi {
  final List<DesignStudio> studios;
  final List<UploadRecord> files;
  _FakeApi(this.studios, {this.files = const []})
      : super(baseUrl: 'http://localhost', token: 'test');

  @override
  Future<List<DesignStudio>> designStudios() async => studios;

  @override
  Future<List<UploadRecord>> uploadList() async => files;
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

UploadRecord _file() => UploadRecord(
      id: 'upl_1',
      name: 'quarterly-report.pdf',
      mime: 'application/pdf',
      sizeBytes: 48210,
    );

void main() {
  Future<void> pump(WidgetTester tester, _FakeApi api) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: pantheonTheme(Brightness.light),
        home: ArtifactsScreen(api: api),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('lists studios with their artboards and gate states',
      (tester) async {
    await pump(tester, _FakeApi([_studio()]));

    expect(find.text('Landing page'), findsOneWidget);
    expect(find.text('website'), findsOneWidget);
    expect(find.text('DESIGN'), findsOneWidget);
    expect(find.text('home'), findsOneWidget);
    expect(find.text('PASSED'), findsOneWidget);
    expect(find.text('pricing'), findsOneWidget);
    expect(find.text('FAILING'), findsOneWidget);
  });

  testWidgets('lists files, not only designs', (tester) async {
    await pump(tester, _FakeApi([], files: [_file()]));

    expect(find.text('FILES'), findsOneWidget);
    expect(find.text('quarterly-report.pdf'), findsOneWidget);
    expect(find.text('47.1 KB'), findsOneWidget);
  });

  testWidgets('shows both groups together', (tester) async {
    await pump(tester, _FakeApi([_studio()], files: [_file()]));

    expect(find.text('DESIGN'), findsOneWidget);
    expect(find.text('FILES'), findsOneWidget);
  });

  testWidgets('an install with neither says so', (tester) async {
    await pump(tester, _FakeApi([]));

    expect(find.text('No artifacts yet'), findsOneWidget);
  });
}
