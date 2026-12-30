import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:pantheon_mobile/models/mobile_surfaces.dart';
import 'package:pantheon_mobile/widgets/attention_slot.dart';

ActivityRun _run(String id, {String status = 'failed', String? title}) =>
    ActivityRun(
      id: id,
      status: status,
      createdMs: DateTime.now().millisecondsSinceEpoch,
      title: title ?? id,
      link: '',
    );

Widget _wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

void main() {
  testWidgets('a parked approval is the card, and tapping it opens approvals',
      (tester) async {
    var opened = false;
    await tester.pumpWidget(_wrap(AttentionSlot(
      approvals: 1,
      recent: const [],
      stale: 0,
      onOpenApprovals: () => opened = true,
      onOpenActivity: () {},
      onOpenRun: (_) {},
      onStartSuggestion: (_) {},
    )));

    expect(find.text('1 approval waiting'), findsOneWidget);
    expect(find.text('Approve, deny, or open the context.'), findsOneWidget);

    await tester.tap(find.text('1 approval waiting'));
    await tester.pump();
    expect(opened, isTrue);
  });

  testWidgets('a needs-you run shows its own title and opens that run',
      (tester) async {
    String? openedRun;
    await tester.pumpWidget(_wrap(AttentionSlot(
      approvals: 0,
      recent: [_run('run-7', status: 'awaiting_approval', title: 'Ship it')],
      stale: 0,
      onOpenApprovals: () {},
      onOpenActivity: () {},
      onOpenRun: (id) => openedRun = id,
      onStartSuggestion: (_) {},
    )));

    expect(find.text('Ship it'), findsOneWidget);

    await tester.tap(find.text('Ship it'));
    await tester.pump();
    expect(openedRun, 'run-7');
  });

  testWidgets(
      'more waiting than the card can name gets a count pill, '
      'and the pill is the way to the rest', (tester) async {
    var openedActivity = false;
    var openedApprovals = false;
    await tester.pumpWidget(_wrap(AttentionSlot(
      approvals: 1,
      recent: [_run('run-2', status: 'failed', title: 'Other work')],
      stale: 0,
      onOpenApprovals: () => openedApprovals = true,
      onOpenActivity: () => openedActivity = true,
      onOpenRun: (_) {},
      onStartSuggestion: (_) {},
    )));

    // Two waiting, one card: the pill says so.
    expect(find.text('1 more'), findsOneWidget);

    await tester.tap(find.text('1 more'));
    await tester.pump();
    expect(openedActivity, isTrue);
    // The pill is its own target: it must not also fire the card's action.
    expect(openedApprovals, isFalse);
  });

  testWidgets('nothing waiting falls back to the suggestion deck',
      (tester) async {
    String? started;
    await tester.pumpWidget(_wrap(AttentionSlot(
      approvals: 0,
      recent: const [],
      stale: 0,
      onOpenApprovals: () {},
      onOpenActivity: () {},
      onOpenRun: (_) {},
      onStartSuggestion: (p) => started = p,
    )));

    expect(find.text('1 approval waiting'), findsNothing);
    // The marquee repeats its cycle so it can loop seamlessly.
    expect(find.text('Research a topic'), findsWidgets);

    await tester.tap(find.text('Research a topic').hitTestable().first);
    await tester.pump();
    expect(started, 'Research a topic');
  });

  testWidgets('stale failures alone still surface, grouped as one row',
      (tester) async {
    var openedActivity = false;
    await tester.pumpWidget(_wrap(AttentionSlot(
      approvals: 0,
      recent: const [],
      stale: 3,
      onOpenApprovals: () {},
      onOpenActivity: () => openedActivity = true,
      onOpenRun: (_) {},
      onStartSuggestion: (_) {},
    )));

    expect(find.text('3 older failures'), findsOneWidget);

    await tester.tap(find.text('3 older failures'));
    await tester.pump();
    expect(openedActivity, isTrue);
  });
}
