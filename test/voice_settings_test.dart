import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pantheon_mobile/models/models.dart';
import 'package:pantheon_mobile/screens/voice_settings_screen.dart';
import 'package:pantheon_mobile/services/pantheon_api.dart';

Map<String, dynamic> providersJson({required bool elevenKey}) => {
      'server': {
        'voice_tools_enabled': true,
        'live_enabled': true,
        'realtime_backend': null,
        'realtime_voice': null,
        'stt': {
          'backend': 'groq',
          'label': 'Groq Whisper',
          'model': null,
          'voice': null,
          'key_env': 'GROQ_API_KEY',
          'key_configured': true,
          'ready': true,
          'error_code': null,
        },
        'tts': {
          'backend': 'elevenlabs',
          'label': 'ElevenLabs',
          'model': null,
          'voice': 'voice-old',
          'key_env': 'ELEVENLABS_API_KEY',
          'key_configured': elevenKey,
          'ready': true,
          'error_code': null,
        },
      },
      'stt_providers': [
        {
          'id': 'groq',
          'label': 'Groq Whisper',
          'recommended': true,
          'key_env': 'GROQ_API_KEY',
          'key_configured': true,
        },
      ],
      'tts_providers': [
        {
          'id': 'elevenlabs',
          'label': 'ElevenLabs',
          'recommended': false,
          'key_env': 'ELEVENLABS_API_KEY',
          'key_configured': elevenKey,
          'voice_source': 'live',
        },
        {
          'id': 'piper-local',
          'label': 'Piper (on-device)',
          'recommended': true,
          'key_env': null,
          'key_configured': true,
          'voice_source': 'unsupported',
        },
      ],
      'restart_required_to_apply': true,
    };

class FakeApi extends PantheonApi {
  FakeApi({this.elevenKey = true})
      : super(baseUrl: 'http://127.0.0.1:1', token: 'test-token');

  bool elevenKey;
  final List<Map<String, dynamic>> putCalls = [];
  final Map<String, String> envCalls = {};
  int voiceFetches = 0;

  @override
  Future<ConfigDoc> getConfig() async => ConfigDoc(
        path: 'config.toml',
        raw: '',
        values: {
          'voice': {'live_enabled': true},
          'stt': {'backend': 'groq', 'options': <String, dynamic>{}},
          'tts': {
            'backend': 'elevenlabs',
            'options': {'voice': 'voice-old'},
          },
        },
      );

  @override
  Future<VoiceProviders> voiceProviders() async =>
      VoiceProviders.fromJson(providersJson(elevenKey: elevenKey));

  @override
  Future<ProviderVoiceList> providerVoices(String provider) async {
    voiceFetches++;
    if (!elevenKey) {
      throw PantheonApiException(
        400,
        'elevenlabs: no API key configured (set ELEVENLABS_API_KEY)',
      );
    }
    return ProviderVoiceList.fromJson({
      'provider': 'elevenlabs',
      'source': 'live',
      'note': 'Voices on your ElevenLabs account, fetched live.',
      'voices': [
        {'id': 'voice-rachel', 'name': 'Rachel', 'detail': 'american, female'},
        {'id': 'voice-adam', 'name': 'Adam', 'detail': 'american, male'},
      ],
    });
  }

  @override
  Future<void> putEnv(String key, String value) async {
    envCalls[key] = value;
    if (key == 'ELEVENLABS_API_KEY') elevenKey = true;
  }

  @override
  Future<List<String>> putConfig(Map<String, dynamic> changes) async {
    putCalls.add(changes);
    return changes.keys.toList();
  }
}

Future<void> pumpVoice(WidgetTester tester, FakeApi api) async {
  tester.view.physicalSize = const Size(1080, 3600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MaterialApp(home: VoiceSettingsScreen(api: api)));
  await tester.pumpAndSettle();
}

void main() {
  test('voice providers payload parses server setup and catalogs', () {
    final p = VoiceProviders.fromJson(providersJson(elevenKey: false));
    expect(p.hasServerSetup, isTrue);
    expect(p.serverTts?.backend, 'elevenlabs');
    expect(p.serverTts?.keyConfigured, isFalse);
    expect(p.ttsProviders.first.voiceSource, 'live');
    expect(p.restartRequiredToApply, isTrue);
  });

  testWidgets('server option is default and needs no key entry', (
    tester,
  ) async {
    final api = FakeApi();
    await pumpVoice(tester, api);
    expect(find.textContaining('Speech to text: Groq Whisper'), findsOneWidget);
    expect(
      find.textContaining('Text to speech: ElevenLabs, voice voice-old'),
      findsOneWidget,
    );
    expect(find.textContaining('Nothing to re-enter'), findsOneWidget);
    // Custom provider cards stay hidden in server mode.
    expect(find.text('Fetch voices'), findsNothing);
  });

  testWidgets('choose provider fetches voices and pick wires into save', (
    tester,
  ) async {
    final api = FakeApi();
    await pumpVoice(tester, api);
    await tester.tap(find.text('Choose provider'));
    await tester.pumpAndSettle();
    expect(
      find.text('Key saved on the server (ELEVENLABS_API_KEY).'),
      findsOneWidget,
    );
    expect(find.text('Rachel'), findsOneWidget);
    expect(find.text('Adam'), findsOneWidget);
    expect(api.voiceFetches, greaterThan(0));

    await tester.tap(find.text('Adam'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save voice settings'));
    await tester.pumpAndSettle();
    expect(api.putCalls, hasLength(1));
    expect(api.putCalls.single['tts.backend'], 'elevenlabs');
    expect(api.putCalls.single['tts.options.voice'], 'voice-adam');
    expect(find.text('Restart to apply'), findsOneWidget);
  });

  testWidgets('missing key: enter it, it lands in .env, voices fetch', (
    tester,
  ) async {
    final api = FakeApi(elevenKey: false);
    await pumpVoice(tester, api);
    await tester.tap(find.text('Choose provider'));
    await tester.pumpAndSettle();
    expect(
      find.text('No key on the server yet (ELEVENLABS_API_KEY).'),
      findsOneWidget,
    );

    await tester.enterText(
      find.widgetWithText(TextField, 'Paste ELEVENLABS_API_KEY'),
      'sk-test',
    );
    await tester.tap(find.text('Save key'));
    await tester.pumpAndSettle();
    expect(api.envCalls, {'ELEVENLABS_API_KEY': 'sk-test'});
    expect(
      find.text('Key saved on the server (ELEVENLABS_API_KEY).'),
      findsOneWidget,
    );
    expect(find.text('Rachel'), findsOneWidget);
  });
}
