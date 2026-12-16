import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:pantheon_mobile/models/desktop_status.dart';
import 'package:pantheon_mobile/screens/desktop_screen.dart';
import 'package:pantheon_mobile/services/pantheon_api.dart';
import 'package:pantheon_mobile/theme.dart';

class _FakeApi extends PantheonApi {
  _FakeApi(this.status) : super(baseUrl: 'http://localhost', token: 'test');

  DesktopStatus status;
  int approveCalls = 0;

  @override
  Future<DesktopStatus> desktopStatus() async => status;

  @override
  Future<void> desktopApprove() async {
    approveCalls++;
    status = DesktopStatus.fromJson({
      'enabled': true,
      'driver': 'cua-driver',
      'state': 'approved',
      'installed': true,
      'approved': true,
      'detail': 'cua-driver is installed and approved.',
      'next_step': 'Watch live to start the stream.',
      'viewers': 0,
    });
  }
}

DesktopStatus _rung(String state) => DesktopStatus.fromJson({
      'enabled': state != 'disabled',
      'driver': 'cua-driver',
      'state': state,
      'installed': state != 'not_installed' && state != 'disabled',
      'approved': state == 'approved' || state == 'streaming',
      'detail': 'detail for $state',
      'next_step': 'next step for $state',
      'launch': '/home/u/.local/bin/cua-driver mcp',
      'viewers': state == 'streaming' ? 1 : 0,
    });

Future<void> _pump(WidgetTester tester, _FakeApi api) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: pantheonTheme(Brightness.dark),
      home: DesktopScreen(api: api),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('not installed shows the next step and no watch or takeover', (
    tester,
  ) async {
    await _pump(tester, _FakeApi(_rung('not_installed')));
    expect(find.text('cua-driver is not installed'), findsOneWidget);
    expect(find.text('next step for not_installed'), findsOneWidget);
    expect(find.text('Watch live'), findsNothing);
    expect(find.text('Take over'), findsNothing);
    expect(find.text('Approve driver'), findsNothing);
  });

  testWidgets('unapproved shows the approval card with the launch line', (
    tester,
  ) async {
    final api = _FakeApi(_rung('unapproved'));
    await _pump(tester, api);
    expect(find.text('cua-driver needs approval'), findsOneWidget);
    expect(
      find.textContaining('/home/u/.local/bin/cua-driver mcp'),
      findsOneWidget,
    );
    expect(find.text('Watch live'), findsNothing);
    expect(find.text('Take over'), findsNothing);

    // The card alone approves nothing: the confirm sheet gates it.
    await tester.tap(find.text('Approve driver'));
    await tester.pumpAndSettle();
    expect(api.approveCalls, 0);
    expect(find.text('Approve cua-driver?'), findsOneWidget);

    await tester.tap(find.text('Approve driver').last);
    await tester.pumpAndSettle();
    expect(api.approveCalls, 1);
    expect(find.text('cua-driver is approved'), findsOneWidget);
    expect(find.text('Watch live'), findsOneWidget);
    expect(find.text('Take over'), findsOneWidget);
  });

  testWidgets('approved offers watch and takeover', (tester) async {
    await _pump(tester, _FakeApi(_rung('approved')));
    expect(find.text('cua-driver is approved'), findsOneWidget);
    expect(find.text('Watch live'), findsOneWidget);
    expect(find.text('Take over'), findsOneWidget);
    expect(find.text('Approve driver'), findsNothing);
  });

  testWidgets('disabled names the off state, not a missing driver', (
    tester,
  ) async {
    await _pump(tester, _FakeApi(_rung('disabled')));
    expect(find.text('Desktop control is off'), findsOneWidget);
    expect(find.text('Watch live'), findsNothing);
  });
}
