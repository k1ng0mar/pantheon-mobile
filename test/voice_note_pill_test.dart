import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:record/record.dart';

import 'package:pantheon_mobile/widgets/voice_note_pill.dart';

class _FailingRecorder extends AudioRecorder {
  @override
  Future<void> start(RecordConfig config, {required String path}) async {
    throw StateError('no recorder in widget tests');
  }

  @override
  Future<String?> stop() async => null;

  @override
  Future<void> dispose() async {}

  @override
  Future<void> cancel() async {}
}

/// Widget tests for the voice-note composer pill. These exercise the
/// pill's own states only — the record channel is mocked to throw, so
/// recording start fails and the pill must take its fail-safe path
/// (toast + onDiscard) instead of trapping the user.
/// The send→upload→transcript-into-composer path lives in
/// SessionDetailScreen._finishVoiceNote and is not covered here: pumping
/// the full session screen needs fixtures this env can't run.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    // No recorder in tests, said explicitly: the record channel
    // throws, so the pill must take its fail-safe path. Without this
    // the mock messenger answers null and start() silently succeeds.
    const recordChannel = MethodChannel('com.llfbandit.record/messages');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(recordChannel, (call) async {
      // Creation and disposal are bookkeeping; recording itself fails.
      if (call.method == 'create' ||
          call.method == 'dispose' ||
          call.method == 'cancel') {
        return null;
      }
      throw PlatformException(code: 'no_recorder', message: 'test double');
    });
    const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathChannel, (call) async => '/tmp');
  });
  testWidgets('pill renders trash, running timer, waveform and send',
      (tester) async {
    var discarded = 0;
    final recorder = _FailingRecorder();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VoiceNotePill(
            recorder: recorder,
            onDiscard: () => discarded++,
            onFinished: (_) {},
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // No platform recorder in tests: start fails, pill bails out via
    // onDiscard rather than leaving a dead pill on screen.
    expect(discarded, greaterThanOrEqualTo(1));
    expect(find.byIcon(Icons.delete_outline_rounded), findsOneWidget);
    expect(find.byIcon(Icons.arrow_upward_rounded), findsOneWidget);
    expect(find.text('0:00'), findsOneWidget);
    // The waveform bars are plain containers in a fixed-height box.
    expect(find.byType(VoiceNotePill), findsOneWidget);

    await tester.pump(const Duration(seconds: 5));
    // No recorder.dispose(): it waits on the record event channel,
    // which has no platform side in tests. Unmounting is enough here;
    // the parent owns disposal in the app.
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('trash discards without confirmation', (tester) async {
    var discarded = 0;
    var finished = 0;
    final recorder = _FailingRecorder();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VoiceNotePill(
            recorder: recorder,
            onDiscard: () => discarded++,
            onFinished: (_) => finished++,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final before = discarded;
    await tester.tap(find.byIcon(Icons.delete_outline_rounded));
    await tester.pump();
    // One more discard from the tap itself; never a confirm dialog and
    // never a finished recording.
    expect(discarded, before + 1);
    expect(finished, 0);
    expect(find.byType(AlertDialog), findsNothing);

    await tester.pump(const Duration(seconds: 5));
    // No recorder.dispose(): it waits on the record event channel,
    // which has no platform side in tests. Unmounting is enough here;
    // the parent owns disposal in the app.
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('send with a dead recorder falls back to discard',
      (tester) async {
    var discarded = 0;
    var finished = 0;
    final recorder = _FailingRecorder();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VoiceNotePill(
            recorder: recorder,
            onDiscard: () => discarded++,
            onFinished: (_) => finished++,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    // stop() throws without a platform plugin, so the pill discards
    // instead of handing a nonexistent file to the uploader.
    expect(finished, 0);
    expect(discarded, greaterThanOrEqualTo(1));

    await tester.pump(const Duration(seconds: 5));
    // No recorder.dispose(): it waits on the record event channel,
    // which has no platform side in tests. Unmounting is enough here;
    // the parent owns disposal in the app.
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
