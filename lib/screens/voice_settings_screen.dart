import 'package:flutter/material.dart';

import '../models/voice_providers.dart';
import '../services/pantheon_api.dart';
import '../theme.dart';
import '../widgets/buttons.dart';
import '../widgets/forms.dart';
import '../widgets/pantheon_card.dart';
import '../widgets/states.dart';
import 'voice_screen.dart';

/// Fallback catalogs for a server too old for `GET /api/voice/providers`.
/// The live catalog comes from the server registry; these only keep the
/// page usable (config writes + key entry) until Pantheon is updated.
/// Key presence is unknown in fallback mode, so it reads as not
/// configured and the key field shows.
const List<VoiceProviderInfo> _fallbackStt = [
  VoiceProviderInfo(
    id: 'groq',
    label: 'Groq Whisper',
    recommended: true,
    keyEnv: 'GROQ_API_KEY',
    keyConfigured: false,
  ),
  VoiceProviderInfo(
    id: 'openai',
    label: 'OpenAI',
    recommended: false,
    keyEnv: 'OPENAI_API_KEY',
    keyConfigured: false,
  ),
  VoiceProviderInfo(
    id: 'mistral',
    label: 'Mistral',
    recommended: false,
    keyEnv: 'MISTRAL_API_KEY',
    keyConfigured: false,
  ),
  VoiceProviderInfo(
    id: 'deepgram',
    label: 'Deepgram',
    recommended: false,
    keyEnv: 'DEEPGRAM_API_KEY',
    keyConfigured: false,
  ),
  VoiceProviderInfo(
    id: 'elevenlabs',
    label: 'ElevenLabs Scribe',
    recommended: false,
    keyEnv: 'ELEVENLABS_API_KEY',
    keyConfigured: false,
  ),
  VoiceProviderInfo(
    id: 'xai',
    label: 'xAI Grok',
    recommended: false,
    keyEnv: 'XAI_API_KEY',
    keyConfigured: false,
  ),
  VoiceProviderInfo(
    id: 'assemblyai',
    label: 'AssemblyAI',
    recommended: false,
    keyEnv: 'ASSEMBLYAI_API_KEY',
    keyConfigured: false,
  ),
  VoiceProviderInfo(
    id: 'command',
    label: 'Custom command',
    recommended: false,
    keyEnv: null,
    keyConfigured: true,
  ),
];

const List<VoiceProviderInfo> _fallbackTts = [
  VoiceProviderInfo(
    id: 'piper-local',
    label: 'Piper (on-device)',
    recommended: true,
    keyEnv: null,
    keyConfigured: true,
    voiceSource: 'unsupported',
  ),
  VoiceProviderInfo(
    id: 'kokoro-local',
    label: 'Kokoro (on-device)',
    recommended: false,
    keyEnv: null,
    keyConfigured: true,
    voiceSource: 'unsupported',
  ),
  VoiceProviderInfo(
    id: 'openai',
    label: 'OpenAI',
    recommended: false,
    keyEnv: 'OPENAI_API_KEY',
    keyConfigured: false,
    voiceSource: 'fixed',
  ),
  VoiceProviderInfo(
    id: 'elevenlabs',
    label: 'ElevenLabs',
    recommended: false,
    keyEnv: 'ELEVENLABS_API_KEY',
    keyConfigured: false,
    voiceSource: 'live',
  ),
  VoiceProviderInfo(
    id: 'deepgram',
    label: 'Deepgram',
    recommended: false,
    keyEnv: 'DEEPGRAM_API_KEY',
    keyConfigured: false,
    voiceSource: 'live',
  ),
  VoiceProviderInfo(
    id: 'gemini',
    label: 'Gemini',
    recommended: false,
    keyEnv: 'GEMINI_API_KEY',
    keyConfigured: false,
    voiceSource: 'fixed',
  ),
  VoiceProviderInfo(
    id: 'fishaudio',
    label: 'Fish Audio',
    recommended: false,
    keyEnv: 'FISH_API_KEY',
    keyConfigured: false,
    voiceSource: 'live',
  ),
  VoiceProviderInfo(
    id: 'fishspeech-local',
    label: 'Fish Speech (on-device)',
    recommended: false,
    keyEnv: null,
    keyConfigured: true,
    voiceSource: 'unsupported',
  ),
  VoiceProviderInfo(
    id: 'command',
    label: 'Custom command',
    recommended: false,
    keyEnv: null,
    keyConfigured: true,
    voiceSource: 'unsupported',
  ),
];

/// OpenAI realtime voice slugs. A picked OpenAI TTS voice only wires
/// into `voice.realtime_voice` when realtime can actually speak it.
const Set<String> _realtimeVoices = {
  'alloy',
  'ash',
  'ballad',
  'coral',
  'echo',
  'sage',
  'shimmer',
  'verse',
  'marin',
  'cedar',
};

/// Voice settings.
///
/// Two ways to pick providers:
/// - Server: whatever the installed Pantheon is already connected to
///   (`GET /api/voice/providers`), keys included. Nothing to re-enter.
/// - Choose provider: pick STT/TTS backends, enter an API key when the
///   server does not have one yet (stored in the server `.env` via
///   `PUT /api/env`), fetch the provider's voices
///   (`GET /api/voice/voices/:provider`), and pick one. The selection
///   writes `[stt]`/`[tts]` through `PUT /api/config`, which is what
///   TTS and the live-voice pipes read.
///
/// Provider, voice, and key changes apply on gateway restart (the
/// voice edge is built at serve startup); the page says so and offers
/// the restart instead of pretending the change is already live.
class VoiceSettingsScreen extends StatefulWidget {
  final PantheonApi api;

  const VoiceSettingsScreen({super.key, required this.api});

  @override
  State<VoiceSettingsScreen> createState() => _VoiceSettingsScreenState();
}

class _VoiceSettingsScreenState extends State<VoiceSettingsScreen> {
  bool _loading = true;
  bool _saving = false;
  String? _error;

  VoiceProviders? _providers;
  String? _providersError;
  bool _useServer = false;
  bool _needsRestart = false;
  bool _restarting = false;

  bool _liveEnabled = false;
  String? _sttBackend;
  String? _ttsBackend;
  final _sttModel = TextEditingController();
  final _ttsVoice = TextEditingController();
  final _maxSession = TextEditingController();
  final _maxUtterance = TextEditingController();
  final _silenceMs = TextEditingController();

  final _sttKey = TextEditingController();
  final _ttsKey = TextEditingController();
  bool _showSttKeyField = false;
  bool _showTtsKeyField = false;
  bool _savingKey = false;

  ProviderVoiceList? _voiceList;
  bool _voicesLoading = false;
  String? _voicesError;
  final _voiceSearch = TextEditingController();

  List<VoiceProviderInfo> get _sttCatalog =>
      _providers?.sttProviders ?? _fallbackStt;
  List<VoiceProviderInfo> get _ttsCatalog =>
      _providers?.ttsProviders ?? _fallbackTts;

  @override
  void dispose() {
    _sttModel.dispose();
    _ttsVoice.dispose();
    _maxSession.dispose();
    _maxUtterance.dispose();
    _silenceMs.dispose();
    _sttKey.dispose();
    _ttsKey.dispose();
    _voiceSearch.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Map<String, dynamic> _section(Map<String, dynamic> values, String name) {
    final s = values[name];
    return s is Map ? s.cast<String, dynamic>() : <String, dynamic>{};
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final doc = await widget.api.getConfig();
      VoiceProviders? providers;
      String? providersError;
      try {
        providers = await widget.api.voiceProviders();
      } catch (e) {
        // Older server: keep the page working from config alone and
        // say what is missing instead of failing the whole screen.
        providersError = e.toString();
      }
      final voice = _section(doc.values, 'voice');
      final stt = _section(doc.values, 'stt');
      final tts = _section(doc.values, 'tts');
      final sttOpts = _section(stt, 'options');
      final ttsOpts = _section(tts, 'options');
      if (!mounted) return;
      setState(() {
        _providers = providers;
        _providersError = providersError;
        _useServer = providers?.hasServerSetup ?? false;
        _liveEnabled = voice['live_enabled'] == true;
        _sttBackend = stt['backend'] as String?;
        _ttsBackend = tts['backend'] as String?;
        _sttModel.text = sttOpts['model']?.toString() ?? '';
        _ttsVoice.text =
            ttsOpts['voice']?.toString() ?? ttsOpts['model']?.toString() ?? '';
        _maxSession.text = voice['live_max_session_secs']?.toString() ?? '';
        _maxUtterance.text = voice['live_max_utterance_secs']?.toString() ?? '';
        _silenceMs.text = voice['live_silence_timeout_ms']?.toString() ?? '';
        _voiceList = null;
        _voicesError = null;
        _loading = false;
      });
      _maybeFetchVoices();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  VoiceProviderInfo? _lookup(List<VoiceProviderInfo> list, String? id) {
    if (id == null) return null;
    for (final b in list) {
      if (b.id == id) return b;
    }
    return null;
  }

  /// Fetch voices for the selected TTS provider when it can answer
  /// without user input first (fixed list, or live list with a key
  /// already on the server).
  void _maybeFetchVoices() {
    final info = _lookup(_ttsCatalog, _ttsBackend);
    if (info == null) return;
    if (info.voiceSource == 'fixed' ||
        (info.voiceSource == 'live' && info.keyConfigured)) {
      _fetchVoices();
    }
  }

  Future<void> _fetchVoices() async {
    final provider = _ttsBackend;
    if (provider == null || provider.isEmpty) return;
    setState(() {
      _voicesLoading = true;
      _voicesError = null;
    });
    try {
      final list = await widget.api.providerVoices(provider);
      if (!mounted || _ttsBackend != provider) return;
      setState(() {
        _voiceList = list;
        _voicesLoading = false;
      });
    } catch (e) {
      if (!mounted || _ttsBackend != provider) return;
      setState(() {
        _voicesError = e.toString();
        _voicesLoading = false;
      });
    }
  }

  /// Store a key in the server `.env` (the existing keys surface),
  /// then refresh provider state so key presence and voice fetching
  /// reflect it immediately.
  Future<void> _saveKey({
    required VoiceProviderInfo info,
    required TextEditingController field,
    required bool isTts,
  }) async {
    final keyEnv = info.keyEnv;
    final value = field.text.trim();
    if (keyEnv == null || value.isEmpty) return;
    setState(() => _savingKey = true);
    try {
      await widget.api.putEnv(keyEnv, value);
      field.clear();
      try {
        final providers = await widget.api.voiceProviders();
        if (mounted) {
          setState(() {
            _providers = providers;
            _providersError = null;
          });
        }
      } catch (_) {
        // Key is saved either way; presence refresh is best-effort.
      }
      if (!mounted) return;
      setState(() {
        _needsRestart = true;
        if (isTts) {
          _showTtsKeyField = false;
        } else {
          _showSttKeyField = false;
        }
      });
      toast(context, 'Key saved to the server .env as $keyEnv.');
      if (isTts) _fetchVoices();
    } catch (e) {
      if (mounted) toastError(context, e);
    } finally {
      if (mounted) setState(() => _savingKey = false);
    }
  }

  Future<void> _save() async {
    final changes = <String, dynamic>{'voice.live_enabled': _liveEnabled};
    var providerChanged = false;
    if (!_useServer) {
      if (_sttBackend != null && _sttBackend!.isNotEmpty) {
        changes['stt.backend'] = _sttBackend!;
        providerChanged = _providers?.serverStt?.backend != _sttBackend;
      }
      final sttModel = _sttModel.text.trim();
      if (sttModel.isNotEmpty) changes['stt.options.model'] = sttModel;
      if (_ttsBackend != null && _ttsBackend!.isNotEmpty) {
        changes['tts.backend'] = _ttsBackend!;
        providerChanged =
            providerChanged || _providers?.serverTts?.backend != _ttsBackend;
      }
      final ttsVoice = _ttsVoice.text.trim();
      if (ttsVoice.isNotEmpty) {
        changes['tts.options.voice'] = ttsVoice;
        providerChanged =
            providerChanged || _providers?.serverTts?.voice != ttsVoice;
        // Realtime live voice speaks through the provider directly;
        // wire the same pick in when it is a realtime voice.
        if (_ttsBackend == 'openai' &&
            _providers?.realtimeBackend == 'openai' &&
            _realtimeVoices.contains(ttsVoice)) {
          changes['voice.realtime_voice'] = ttsVoice;
        }
      }
    }
    final session = int.tryParse(_maxSession.text.trim());
    if (session != null && session > 0) {
      changes['voice.live_max_session_secs'] = session;
    }
    final utterance = int.tryParse(_maxUtterance.text.trim());
    if (utterance != null && utterance > 0) {
      changes['voice.live_max_utterance_secs'] = utterance;
    }
    final silence = int.tryParse(_silenceMs.text.trim());
    if (silence != null && silence > 0) {
      changes['voice.live_silence_timeout_ms'] = silence;
    }
    setState(() => _saving = true);
    try {
      await widget.api.putConfig(changes);
      if (!mounted) return;
      setState(() => _needsRestart = _needsRestart || providerChanged);
      toast(context, 'Voice settings saved.');
    } catch (e) {
      if (mounted) toastError(context, e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _restartGateway() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Restart the gateway?'),
        content: const Text(
          'Voice provider, voice, and key changes apply when the '
          'gateway restarts. Active sessions will reconnect.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Restart'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _restarting = true);
    try {
      await widget.api.restartGateway();
      if (!mounted) return;
      setState(() => _needsRestart = false);
      toast(
        context,
        'Gateway restarting. Voice changes apply when it is back.',
      );
    } catch (e) {
      if (mounted) toastError(context, e);
    } finally {
      if (mounted) setState(() => _restarting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Voice'),
        actions: [
          IconButton(
            icon: Icon(
              Icons.refresh_rounded,
              color: P.inkSecondary,
              weight: 1.6,
            ),
            onPressed: _load,
          ),
        ],
      ),
      body: _loading
          ? Center(child: CircularProgressIndicator(color: P.accent))
          : _error != null
              ? EmptyState(
                  icon: Icons.mic_off_outlined,
                  title: 'Couldn\'t load voice config',
                  body: _error!,
                  ctaLabel: 'Retry',
                  onCta: _load,
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                  children: [
                    _liveCard(),
                    const SizedBox(height: 16),
                    _sourceCard(),
                    if (!_useServer) ...[
                      const SizedBox(height: 16),
                      _sttCard(),
                      const SizedBox(height: 16),
                      _ttsCard(),
                    ],
                    if (_needsRestart) ...[
                      const SizedBox(height: 16),
                      _restartCard(),
                    ],
                    const SizedBox(height: 20),
                    SizedBox(
                      width: double.infinity,
                      child: GradientButton(
                        label: _saving ? 'Saving...' : 'Save voice settings',
                        onTap: _saving ? null : _save,
                      ),
                    ),
                  ],
                ),
    );
  }

  Widget _liveCard() {
    return PCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Live voice mode', style: PT.sectionTitle),
                    const SizedBox(height: 2),
                    Text(
                      'Call-style voice sessions from the chat screen. Opt-in and off by default.',
                      style: PT.meta,
                    ),
                  ],
                ),
              ),
              Switch(
                value: _liveEnabled,
                activeTrackColor: P.accent,
                onChanged: (v) => setState(() => _liveEnabled = v),
              ),
            ],
          ),
          if (_providers != null && !_providers!.voiceToolsEnabled) ...[
            const SizedBox(height: 8),
            Text(
              'The Voice tool group is off on the server ([tools] voice). '
              'Turn it on under Tools or speech stays unavailable.',
              style: PT.meta.copyWith(color: P.warn),
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(child: _numField(_maxSession, 'Max session (s)')),
              const SizedBox(width: 12),
              Expanded(child: _numField(_maxUtterance, 'Max utterance (s)')),
              const SizedBox(width: 12),
              Expanded(child: _numField(_silenceMs, 'Silence (ms)')),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Blank keeps the server defaults (600s session, 30s utterance, 1200ms silence).',
            style: PT.meta.copyWith(color: P.inkFaint),
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: GradientButton(
              label: 'Start live voice',
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => VoiceScreen(api: widget.api)),
              ),
            ),
          ),
          if (!_liveEnabled) ...[
            const SizedBox(height: 8),
            Text(
              'Live mode is off above. Save with it on first, or the server will refuse the call.',
              style: PT.meta.copyWith(color: P.warn),
            ),
          ],
        ],
      ),
    );
  }

  Widget _sourceCard() {
    return PCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Providers', style: PT.sectionTitle),
          const SizedBox(height: 2),
          Text(
            'Server uses whatever this Pantheon is already connected to, '
            'keys included. Choose provider to pick your own and fetch voices.',
            style: PT.meta,
          ),
          const SizedBox(height: 12),
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: true, label: Text('Server')),
              ButtonSegment(value: false, label: Text('Choose provider')),
            ],
            selected: {_useServer},
            onSelectionChanged: (s) => setState(() => _useServer = s.first),
          ),
          const SizedBox(height: 12),
          if (_useServer) _serverSummary(_providers),
          if (_providersError != null)
            Text(
              'This server does not expose its voice setup yet '
              '($_providersError). Update Pantheon for the Server option '
              'and voice fetching; provider and key entry still work.',
              style: PT.meta.copyWith(color: P.warn),
            ),
        ],
      ),
    );
  }

  Widget _serverSummary(VoiceProviders? providers) {
    if (providers == null) {
      return Text(
        'Server setup unavailable on this Pantheon version.',
        style: PT.meta.copyWith(color: P.warn),
      );
    }
    if (!providers.hasServerSetup) {
      return Text(
        'No speech providers are configured on the server yet. '
        'Choose provider to set them up.',
        style: PT.meta.copyWith(color: P.warn),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _serverDirection('Speech to text', providers.serverStt),
        const SizedBox(height: 8),
        _serverDirection('Text to speech', providers.serverTts),
        if (providers.realtimeBackend != null) ...[
          const SizedBox(height: 8),
          Text(
            'Live voice runs on ${providers.realtimeBackend} realtime'
            '${providers.realtimeVoice != null ? ', voice ${providers.realtimeVoice}' : ''}.',
            style: PT.meta,
          ),
        ],
        const SizedBox(height: 8),
        Text(
          'Keys already on the server are used as they are. Nothing to re-enter here.',
          style: PT.meta.copyWith(color: P.inkFaint),
        ),
      ],
    );
  }

  Widget _serverDirection(String title, ServerVoiceDirection? d) {
    if (d == null) return Text('$title: not configured', style: PT.meta);
    final bits = <String>[
      d.label,
      if (d.voice != null && d.voice!.isNotEmpty) 'voice ${d.voice}',
      if (d.model != null && d.model!.isNotEmpty) 'model ${d.model}',
    ];
    final status = !d.ready
        ? 'not ready${d.errorCode != null ? ' (${d.errorCode})' : ''}'
        : d.keyEnv != null && !d.keyConfigured
            ? 'key missing (${d.keyEnv})'
            : 'ready';
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          status == 'ready'
              ? Icons.check_circle_outline_rounded
              : Icons.error_outline_rounded,
          size: 18,
          color: status == 'ready' ? P.accent : P.warn,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            '$title: ${bits.join(', ')} · $status',
            style: PT.body.copyWith(fontSize: 14),
          ),
        ),
      ],
    );
  }

  Widget _sttCard() {
    final info = _lookup(_sttCatalog, _sttBackend);
    return PCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Speech to text', style: PT.sectionTitle),
          const SizedBox(height: 2),
          Text('Transcribes voice notes and live utterances.', style: PT.meta),
          const SizedBox(height: 12),
          _backendDropdown(
            label: 'Provider',
            backends: _sttCatalog,
            value: _sttBackend,
            onChanged: (v) => setState(() => _sttBackend = v),
          ),
          if (info != null)
            _keySection(
              info: info,
              field: _sttKey,
              showField: _showSttKeyField,
              onToggleField: () =>
                  setState(() => _showSttKeyField = !_showSttKeyField),
              isTts: false,
            ),
          const SizedBox(height: 12),
          Text('Model', style: PT.meta),
          const SizedBox(height: 6),
          TextField(
            controller: _sttModel,
            style: PT.body.copyWith(fontSize: 14),
            decoration: const InputDecoration(
              hintText: 'e.g. whisper-large-v3',
              contentPadding: EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 12,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _ttsCard() {
    final info = _lookup(_ttsCatalog, _ttsBackend);
    return PCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Text to speech', style: PT.sectionTitle),
          const SizedBox(height: 2),
          Text('Speaks agent replies in live voice mode.', style: PT.meta),
          const SizedBox(height: 12),
          _backendDropdown(
            label: 'Provider',
            backends: _ttsCatalog,
            value: _ttsBackend,
            onChanged: (v) {
              setState(() {
                _ttsBackend = v;
                _voiceList = null;
                _voicesError = null;
                _voiceSearch.clear();
              });
              _maybeFetchVoices();
            },
          ),
          if (info != null)
            _keySection(
              info: info,
              field: _ttsKey,
              showField: _showTtsKeyField,
              onToggleField: () =>
                  setState(() => _showTtsKeyField = !_showTtsKeyField),
              isTts: true,
            ),
          if (info != null) _voicePicker(info),
          const SizedBox(height: 12),
          Text('Voice / model', style: PT.meta),
          const SizedBox(height: 6),
          TextField(
            controller: _ttsVoice,
            style: PT.body.copyWith(fontSize: 14),
            decoration: const InputDecoration(
              hintText: 'Pick above, or type a voice id',
              contentPadding: EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 12,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Key state for one provider: already on the server (nothing to
  /// enter), or a field that stores it in the server `.env`.
  Widget _keySection({
    required VoiceProviderInfo info,
    required TextEditingController field,
    required bool showField,
    required VoidCallback onToggleField,
    required bool isTts,
  }) {
    final keyEnv = info.keyEnv;
    if (keyEnv == null) {
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(
          'No API key needed, runs locally or via your own command.',
          style: PT.meta.copyWith(color: P.inkFaint),
        ),
      );
    }
    final needsField = !info.keyConfigured || showField;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  info.keyConfigured
                      ? 'Key saved on the server ($keyEnv).'
                      : 'No key on the server yet ($keyEnv).',
                  style: PT.meta.copyWith(
                    color: info.keyConfigured ? P.inkFaint : P.warn,
                  ),
                ),
              ),
              if (info.keyConfigured)
                TextButton(
                  onPressed: onToggleField,
                  child: Text(showField ? 'Cancel' : 'Replace key'),
                ),
            ],
          ),
          if (needsField) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: field,
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    style: PT.body.copyWith(fontSize: 14),
                    decoration: InputDecoration(
                      hintText: 'Paste $keyEnv',
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                PillButton(
                  label: _savingKey ? 'Saving...' : 'Save key',
                  onTap: _savingKey
                      ? null
                      : () => _saveKey(info: info, field: field, isTts: isTts),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Stored in the server .env, never shown again.',
              style: PT.meta.copyWith(color: P.inkFaint),
            ),
          ],
        ],
      ),
    );
  }

  Widget _voicePicker(VoiceProviderInfo info) {
    final source = info.voiceSource ?? 'unsupported';
    if (source == 'unsupported') {
      return Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Text(
          '${info.label} has no voice list to fetch. Enter the voice id or model name below.',
          style: PT.meta.copyWith(color: P.inkFaint),
        ),
      );
    }
    final list = _voiceList?.provider == info.id ? _voiceList : null;
    final query = _voiceSearch.text.trim().toLowerCase();
    final voices = (list?.voices ?? const <ProviderVoice>[])
        .where(
          (v) =>
              query.isEmpty ||
              v.name.toLowerCase().contains(query) ||
              v.id.toLowerCase().contains(query),
        )
        .toList();
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text('Voice', style: PT.meta)),
              PillButton(
                label: _voicesLoading
                    ? 'Fetching...'
                    : source == 'live'
                        ? 'Fetch voices'
                        : 'Show voices',
                onTap: _voicesLoading ? null : _fetchVoices,
              ),
            ],
          ),
          if (_voicesLoading) ...[
            const SizedBox(height: 10),
            LinearProgressIndicator(color: P.accent),
          ],
          if (_voicesError != null) ...[
            const SizedBox(height: 8),
            Text(_voicesError!, style: PT.meta.copyWith(color: P.warn)),
          ],
          if (list != null) ...[
            const SizedBox(height: 8),
            Text(list.note, style: PT.meta.copyWith(color: P.inkFaint)),
            if (list.voices.length > 12) ...[
              const SizedBox(height: 8),
              TextField(
                controller: _voiceSearch,
                onChanged: (_) => setState(() {}),
                style: PT.body.copyWith(fontSize: 14),
                decoration: const InputDecoration(
                  hintText: 'Search voices',
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 4),
            if (voices.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  list.voices.isEmpty
                      ? 'The provider returned no voices. Enter a voice id below.'
                      : 'No voices match that search.',
                  style: PT.meta,
                ),
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 320),
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: voices.length,
                  itemBuilder: (context, i) {
                    final v = voices[i];
                    final selected = _ttsVoice.text.trim() == v.id;
                    final subtitle = [
                      if (v.detail != null && v.detail!.isNotEmpty) v.detail!,
                      if (v.id != v.name) v.id,
                    ].join(' · ');
                    return Material(
                      color: Colors.transparent,
                      child: ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(
                          selected
                              ? Icons.radio_button_checked_rounded
                              : Icons.radio_button_unchecked_rounded,
                          size: 20,
                          color: selected ? P.accent : P.inkFaint,
                        ),
                        title: Text(
                          v.name,
                          style: PT.body.copyWith(fontSize: 14),
                        ),
                        subtitle: subtitle.isEmpty
                            ? null
                            : Text(
                                subtitle,
                                style: PT.meta.copyWith(color: P.inkFaint),
                              ),
                        onTap: () => setState(() => _ttsVoice.text = v.id),
                      ),
                    );
                  },
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _restartCard() {
    return PCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Restart to apply', style: PT.cardTitle),
          const SizedBox(height: 4),
          Text(
            'The voice edge reads providers, voices, and keys when the '
            'gateway starts. Restart it to use the new setup in live voice.',
            style: PT.meta,
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: TonalButton(
              label: _restarting ? 'Restarting...' : 'Restart gateway',
              onTap: _restarting ? null : _restartGateway,
            ),
          ),
        ],
      ),
    );
  }

  Widget _backendDropdown({
    required String label,
    required List<VoiceProviderInfo> backends,
    required String? value,
    required ValueChanged<String?> onChanged,
  }) {
    final items = backends
        .map(
          (b) => DropdownMenuItem<String>(
            value: b.id,
            child: Text(
              b.recommended ? '${b.label} (recommended)' : b.label,
              style: PT.body.copyWith(fontSize: 14),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        )
        .toList();
    // Keep the current value selectable even if it isn't in the registry.
    if (value != null && !backends.any((b) => b.id == value)) {
      items.add(
        DropdownMenuItem<String>(
          value: value,
          child: Text(value, style: PT.body.copyWith(fontSize: 14)),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: PT.meta),
        const SizedBox(height: 6),
        DropdownButtonFormField<String>(
          initialValue: value,
          items: items,
          onChanged: onChanged,
          style: PT.body.copyWith(fontSize: 14),
          dropdownColor: P.surface,
          decoration: const InputDecoration(
            contentPadding: EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          ),
        ),
      ],
    );
  }

  Widget _numField(TextEditingController ctrl, String label) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: PT.meta),
        const SizedBox(height: 6),
        TextField(
          controller: ctrl,
          keyboardType: TextInputType.number,
          style: PT.body.copyWith(fontSize: 14),
          decoration: const InputDecoration(
            contentPadding: EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          ),
        ),
      ],
    );
  }
}
