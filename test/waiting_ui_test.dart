import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pantheon_mobile/models/models.dart';
import 'package:pantheon_mobile/theme.dart';
import 'package:pantheon_mobile/widgets/approval_actions.dart';
import 'package:pantheon_mobile/widgets/approval_detail.dart';
import 'package:pantheon_mobile/widgets/transcript_window.dart';

void main() {
  group('approval detail gate', () {
    test('short detail grants straight away', () {
      expect(approvalDetailTruncatable('rm file.txt'), isFalse);
      expect(approvalGrantReady('rm file.txt', false), isTrue);
    });

    test('long detail must be expanded before granting', () {
      final long = List.filled(9, 'line').join('\n');
      expect(approvalDetailTruncatable(long), isTrue);
      expect(approvalGrantReady(long, false), isFalse);
      expect(approvalGrantReady(long, true), isTrue);
      expect(approvalDetailTruncatable('x' * 361), isTrue);
    });

    testWidgets('grant stays inert until Show full request is tapped',
        (tester) async {
      P.apply(Brightness.dark);
      var grants = 0;
      var expanded = false;
      final long = List.filled(9, 'rm -rf /tmp/example').join('\n');
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => Column(
              children: [
                ApprovalDetail(
                  text: long,
                  onExpandedChanged: (open) => setState(() => expanded = open),
                ),
                ApprovalActions(
                  tiers: const ['once'],
                  grantEnabled: approvalGrantReady(long, expanded),
                  onDeny: () {},
                  onGrant: (_) => grants++,
                ),
              ],
            ),
          ),
        ),
      ));
      await tester.tap(find.text('Allow once'));
      await tester.pump();
      expect(grants, 0, reason: 'collapsed detail must not grant');

      await tester.tap(find.text('Show full request'));
      await tester.pump();
      expect(find.text('Show less'), findsOneWidget);
      await tester.tap(find.text('Allow once'));
      await tester.pump();
      expect(grants, 1);
    });
  });

  group('clarification options', () {
    test('plain string options parse with no invented recommendation', () {
      final q = PendingInput.fromJson({
        'call_id': 'c1',
        'question': 'Which?',
        'options': ['A', 'B'],
      });
      expect(q.options.map((o) => o.label), ['A', 'B']);
      expect(q.options.every((o) => !o.recommended), isTrue);
    });

    test('object options keep description and recommended flag', () {
      final q = PendingInput.fromJson({
        'call_id': 'c1',
        'question': 'Which?',
        'options': [
          {'label': 'A', 'description': 'Fast', 'recommended': true},
          {'label': 'B'},
        ],
      });
      expect(q.options.first.recommended, isTrue);
      expect(q.options.first.description, 'Fast');
      expect(q.options.last.recommended, isFalse);
    });

    test('run detail prefers the full pending_inputs list', () {
      final run = PantheonRun.fromJson({
        'id': 'r1',
        'status': 'awaiting_input',
        'created_ms': 0,
        'title': 't',
        'input_tokens': 0,
        'output_tokens': 0,
        'cost_usd': 0,
        'turns': 0,
        'tool_calls': 0,
        'approvals_pending': 0,
        'pending_input': {'call_id': 'c1', 'question': 'One?'},
        'pending_inputs': [
          {'call_id': 'c1', 'question': 'One?'},
          {'call_id': 'c2', 'question': 'Two?'},
        ],
      });
      expect(run.pendingInput.map((q) => q.callId), ['c1', 'c2']);
    });
  });

  group('transcript window', () {
    test('only the newest window renders', () {
      expect(transcriptWindowStart(0, 60), 0);
      expect(transcriptWindowStart(60, 60), 0);
      expect(transcriptWindowStart(61, 60), 1);
      expect(transcriptWindowStart(500, 120), 380);
    });

    testWidgets('load older pill reports the hidden count', (tester) async {
      P.apply(Brightness.dark);
      var taps = 0;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: LoadOlderPill(hidden: 42, onTap: () => taps++),
        ),
      ));
      expect(find.text('Load older messages, 42 above'), findsOneWidget);
      await tester.tap(find.text('Load older messages, 42 above'));
      expect(taps, 1);
    });
  });
}
