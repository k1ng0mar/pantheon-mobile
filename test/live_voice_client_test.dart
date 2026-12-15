import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pantheon_mobile/services/live_voice_client.dart';

void main() {
  test('Pcm16.rms: silence under speech threshold, speech above', () {
    Uint8List pcm(int sample, int n) {
      final b = ByteData(n * 2);
      for (var i = 0; i < n; i++) {
        b.setInt16(i * 2, sample, Endian.little);
      }
      return b.buffer.asUint8List();
    }

    expect(Pcm16.rms(pcm(0, 1600)), 0);
    expect(Pcm16.rms(pcm(100, 1600)), lessThan(400));
    expect(Pcm16.rms(pcm(2000, 1600)), greaterThan(400));
  });

  test('Pcm16.wavWrap writes a 16 kHz mono WAV header', () {
    final wav = Pcm16.wavWrap(Uint8List(3200));
    expect(wav.length, 44 + 3200);
    expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
    final h = ByteData.sublistView(wav);
    expect(h.getUint32(24, Endian.little), 16000);
    expect(h.getUint16(22, Endian.little), 1);
  });

  test('barge-in and call-ended events exist in the protocol surface', () {
    expect(const LiveVoiceInterrupted(), isA<LiveVoiceEvent>());
    expect(const LiveVoiceCallEnded(), isA<LiveVoiceEvent>());
  });
}
