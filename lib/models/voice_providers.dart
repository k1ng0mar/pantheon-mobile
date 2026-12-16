/// Voice provider surface (`GET /api/voice/providers`,
/// `GET /api/voice/voices/:provider`).
///
/// The server payload is the source of truth for what this install
/// already has configured (the "Server" option: use the host's
/// providers and keys as they are) and for the provider catalogs.
/// Key material never appears here, only the env var name and whether
/// a key is configured.
library;

/// One catalog row: an STT or TTS backend the server can construct.
class VoiceProviderInfo {
  final String id;
  final String label;
  final bool recommended;

  /// Env var holding the API key; null = keyless/local backend.
  final String? keyEnv;
  final bool keyConfigured;

  /// TTS only: how voices are listed, `live` (fetched from the
  /// provider), `fixed` (documented built-in set), or `unsupported`
  /// (manual voice id entry). Null on STT rows.
  final String? voiceSource;

  const VoiceProviderInfo({
    required this.id,
    required this.label,
    required this.recommended,
    required this.keyEnv,
    required this.keyConfigured,
    this.voiceSource,
  });

  factory VoiceProviderInfo.fromJson(Map<String, dynamic> j) =>
      VoiceProviderInfo(
        id: j['id'] as String? ?? '',
        label: j['label'] as String? ?? j['id'] as String? ?? '',
        recommended: j['recommended'] as bool? ?? false,
        keyEnv: j['key_env'] as String?,
        keyConfigured: j['key_configured'] as bool? ?? false,
        voiceSource: j['voice_source'] as String?,
      );
}

/// A configured `[stt]` or `[tts]` direction on the server.
class ServerVoiceDirection {
  final String backend;
  final String label;
  final String? model;
  final String? voice;
  final String? keyEnv;
  final bool keyConfigured;

  /// The backend constructs from the current config. Reported apart
  /// from [keyConfigured]: several backends construct without a key
  /// and only fail when called.
  final bool ready;
  final String? errorCode;

  const ServerVoiceDirection({
    required this.backend,
    required this.label,
    required this.model,
    required this.voice,
    required this.keyEnv,
    required this.keyConfigured,
    required this.ready,
    required this.errorCode,
  });

  factory ServerVoiceDirection.fromJson(Map<String, dynamic> j) =>
      ServerVoiceDirection(
        backend: j['backend'] as String? ?? '',
        label: j['label'] as String? ?? j['backend'] as String? ?? '',
        model: j['model'] as String?,
        voice: j['voice'] as String?,
        keyEnv: j['key_env'] as String?,
        keyConfigured: j['key_configured'] as bool? ?? false,
        ready: j['ready'] as bool? ?? false,
        errorCode: j['error_code'] as String?,
      );
}

/// `GET /api/voice/providers` payload.
class VoiceProviders {
  final bool voiceToolsEnabled;
  final bool liveEnabled;
  final String? realtimeBackend;
  final String? realtimeVoice;
  final ServerVoiceDirection? serverStt;
  final ServerVoiceDirection? serverTts;
  final List<VoiceProviderInfo> sttProviders;
  final List<VoiceProviderInfo> ttsProviders;

  /// Provider/voice/key changes apply on gateway restart (the voice
  /// edge is built at serve startup). The UI says so plainly.
  final bool restartRequiredToApply;

  const VoiceProviders({
    required this.voiceToolsEnabled,
    required this.liveEnabled,
    required this.realtimeBackend,
    required this.realtimeVoice,
    required this.serverStt,
    required this.serverTts,
    required this.sttProviders,
    required this.ttsProviders,
    required this.restartRequiredToApply,
  });

  /// The Server option has something to use.
  bool get hasServerSetup => serverStt != null || serverTts != null;

  factory VoiceProviders.fromJson(Map<String, dynamic> j) {
    final server = (j['server'] as Map?)?.cast<String, dynamic>() ?? {};
    List<VoiceProviderInfo> rows(String key) => ((j[key] as List?) ?? [])
        .whereType<Map>()
        .map((e) => VoiceProviderInfo.fromJson(e.cast<String, dynamic>()))
        .where((p) => p.id.isNotEmpty)
        .toList();
    ServerVoiceDirection? direction(String key) {
      final v = server[key];
      return v is Map
          ? ServerVoiceDirection.fromJson(v.cast<String, dynamic>())
          : null;
    }

    return VoiceProviders(
      voiceToolsEnabled: server['voice_tools_enabled'] as bool? ?? true,
      liveEnabled: server['live_enabled'] as bool? ?? false,
      realtimeBackend: server['realtime_backend'] as String?,
      realtimeVoice: server['realtime_voice'] as String?,
      serverStt: direction('stt'),
      serverTts: direction('tts'),
      sttProviders: rows('stt_providers'),
      ttsProviders: rows('tts_providers'),
      restartRequiredToApply: j['restart_required_to_apply'] as bool? ?? true,
    );
  }
}

/// One pickable voice. [id] is what lands in `tts.options.voice`.
class ProviderVoice {
  final String id;
  final String name;
  final String? detail;

  const ProviderVoice({required this.id, required this.name, this.detail});

  factory ProviderVoice.fromJson(Map<String, dynamic> j) => ProviderVoice(
        id: j['id'] as String? ?? '',
        name: j['name'] as String? ?? j['id'] as String? ?? '',
        detail: j['detail'] as String?,
      );
}

/// `GET /api/voice/voices/:provider` payload.
class ProviderVoiceList {
  final String provider;

  /// `live`, `fixed`, or `unsupported` (see [VoiceProviderInfo.voiceSource]).
  final String source;
  final List<ProviderVoice> voices;

  /// Honest one-liner from the server, shown next to the list.
  final String note;

  const ProviderVoiceList({
    required this.provider,
    required this.source,
    required this.voices,
    required this.note,
  });

  factory ProviderVoiceList.fromJson(Map<String, dynamic> j) =>
      ProviderVoiceList(
        provider: j['provider'] as String? ?? '',
        source: j['source'] as String? ?? 'unsupported',
        voices: ((j['voices'] as List?) ?? [])
            .whereType<Map>()
            .map((e) => ProviderVoice.fromJson(e.cast<String, dynamic>()))
            .where((v) => v.id.isNotEmpty)
            .toList(),
        note: j['note'] as String? ?? '',
      );
}
