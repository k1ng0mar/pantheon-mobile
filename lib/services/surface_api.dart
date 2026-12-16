import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/models.dart';
import 'pantheon_api.dart';

/// Extra dashboard routes the newer mobile surfaces need, kept as an
/// extension so `pantheon_api.dart` stays untouched: the model catalog
/// (`GET /api/models`), provider key pools (`/api/auth/*`), and the
/// message-level run routes (`edit-resubmit`, `continue`, `pin-message`).
///
/// Honesty notes, from the backend source:
/// - `/api/models` exposes the catalog's `recommended` and `prominent`
///   flags plus base URL, wire protocol and tag, so the add-provider
///   flow renders Pantheon's own provider list, nothing invented.
/// - Transcript items carry no message id, so [messagePinId] derives a
///   stable client id for `pin-message`; the backend stores it as-is.
/// - Edit-resubmit needs a real turn id, which the run timeline carries
///   as `turn <id>` on `turn_started` rows (see [turnIdForUserTurn]).
class CatalogModel {
  final String id;
  final bool reasoning;
  final bool vision;
  final bool video;
  final int? contextLimit;

  const CatalogModel({
    required this.id,
    this.reasoning = false,
    this.vision = false,
    this.video = false,
    this.contextLimit,
  });

  factory CatalogModel.fromJson(Map<String, dynamic> j) {
    final ctx = j['context_limit'] ?? j['context_length'];
    return CatalogModel(
      id: j['id']?.toString() ?? '',
      reasoning: j['reasoning'] == true,
      vision: j['vision'] == true,
      video: j['video'] == true,
      contextLimit: ctx is num ? ctx.toInt() : int.tryParse('$ctx'),
    );
  }
}

class CatalogProvider {
  final String id;
  final String label;
  final String keyEnv;
  final bool hasKey;
  final int keyCount;
  final String source; // live | catalog
  final bool recommended;
  final bool prominent;
  final String baseUrl;
  final String apiMode; // openai | anthropic | gemini
  final String tag;
  final List<CatalogModel> models;

  const CatalogProvider({
    required this.id,
    required this.label,
    this.keyEnv = '',
    this.hasKey = false,
    this.keyCount = 0,
    this.source = 'catalog',
    this.recommended = false,
    this.prominent = false,
    this.baseUrl = '',
    this.apiMode = 'openai',
    this.tag = '',
    this.models = const [],
  });

  factory CatalogProvider.fromJson(Map<String, dynamic> j) {
    final raw = j['models'];
    return CatalogProvider(
      id: j['id']?.toString() ?? '',
      label: (j['label']?.toString().isNotEmpty ?? false)
          ? j['label'].toString()
          : (j['id']?.toString() ?? ''),
      keyEnv: j['key_env']?.toString() ?? '',
      hasKey: j['has_key'] == true,
      keyCount: (j['key_count'] as num?)?.toInt() ?? 0,
      source: j['source']?.toString() ?? 'catalog',
      recommended: j['recommended'] == true,
      prominent: j['prominent'] == true,
      baseUrl: j['base_url']?.toString() ?? '',
      apiMode: j['api_mode']?.toString() ?? 'openai',
      tag: j['tag']?.toString() ?? '',
      models: [
        if (raw is List)
          for (final m in raw)
            if (m is Map)
              CatalogModel.fromJson(m.cast<String, dynamic>())
            else if (m is String && m.isNotEmpty)
              CatalogModel(id: m),
      ].where((m) => m.id.isNotEmpty).toList(),
    );
  }

  CatalogModel? modelById(String id) {
    for (final m in models) {
      if (m.id == id) return m;
    }
    return null;
  }
}

/// One provider key pool from `GET /api/auth` (masked previews only).
class AuthPool {
  final String provider;
  final String keyEnv;
  final int count;
  final List<String> previews;

  const AuthPool({
    required this.provider,
    this.keyEnv = '',
    this.count = 0,
    this.previews = const [],
  });

  factory AuthPool.fromJson(Map<String, dynamic> j) {
    final keys = j['keys'];
    return AuthPool(
      provider: j['provider']?.toString() ?? '',
      keyEnv: j['key_env']?.toString() ?? '',
      count: (j['count'] as num?)?.toInt() ?? 0,
      previews: [
        if (keys is List)
          for (final k in keys)
            if (k is Map) k['preview']?.toString() ?? '',
      ].where((p) => p.isNotEmpty).toList(),
    );
  }
}

/// Estimated context split for one session. The backend only reports
/// cumulative input/output tokens, so the per-category numbers are a
/// chars/4 estimate over the transcript the client already holds, and
/// the UI must label them as an estimate.
class ContextBreakdown {
  final int conversation;
  final int toolResults;
  final int reasoning;
  final int reportedInput;
  final int reportedOutput;

  const ContextBreakdown({
    required this.conversation,
    required this.toolResults,
    required this.reasoning,
    required this.reportedInput,
    required this.reportedOutput,
  });

  int get estimatedTotal => conversation + toolResults + reasoning;
  int get reportedTotal => reportedInput + reportedOutput;
}

int _estimateTokens(String text) => (text.length / 4).ceil();

ContextBreakdown contextBreakdownFor(PantheonRun run) {
  var conversation = 0;
  var tools = 0;
  var reasoning = 0;
  for (final m in run.transcript) {
    final n = _estimateTokens(m.content);
    if (m.type == 'reasoning') {
      reasoning += n;
    } else if (m.role == 'tool') {
      tools += n;
    } else if (m.role == 'user' || m.role == 'assistant') {
      conversation += n;
      for (final tc in m.toolCalls) {
        tools += _estimateTokens(tc.arguments);
      }
    }
  }
  return ContextBreakdown(
    conversation: conversation,
    toolResults: tools,
    reasoning: reasoning,
    reportedInput: run.contextTokens.input,
    reportedOutput: run.contextTokens.output,
  );
}

/// 1-based user-turn number containing transcript [index], or null when
/// the item sits before the first user message.
int? userTurnForIndex(List<TranscriptItem> items, int index) {
  var turn = 0;
  for (var i = 0; i <= index && i < items.length; i++) {
    if (items[i].role == 'user') turn++;
  }
  return turn == 0 ? null : turn;
}

/// Real turn id for the [turn]-th user turn (1-based), read from the
/// timeline's `turn_started` rows (`detail: "turn <id>"`). Null when the
/// timeline does not carry it, edit-resubmit must not guess.
String? turnIdForUserTurn(List<TimelineItem> timeline, int turn) {
  var seen = 0;
  for (final t in timeline) {
    if (t.kind != 'turn_started') continue;
    seen++;
    if (seen == turn) {
      final d = t.detail ?? '';
      if (d.startsWith('turn ') && d.length > 5) return d.substring(5).trim();
      return null;
    }
  }
  return null;
}

/// Stable client-derived id for `POST /api/runs/:id/pin-message`. The
/// transcript has no message ids; index + content hash keeps the same
/// message pinned across reloads as long as the transcript is stable.
String messagePinId(int index, String content) {
  var h = 0x811c9dc5;
  for (final c in content.codeUnits) {
    h ^= c;
    h = (h * 0x01000193) & 0xFFFFFFFF;
  }
  return 'm-$index-${h.toRadixString(16)}';
}

/// Compact token count: 950, 12.4k, 983k, 1.2M.
String fmtTokens(int n) {
  if (n < 1000) return '$n';
  if (n < 100000) {
    final v = n / 1000;
    return '${v.toStringAsFixed(v >= 10 ? 0 : 1)}k';
  }
  if (n < 1000000) return '${(n / 1000).round()}k';
  return '${(n / 1000000).toStringAsFixed(1)}M';
}

extension SurfaceApi on PantheonApi {
  Uri _surfaceUri(String path) {
    final base = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    return Uri.parse('$base$path');
  }

  Future<Map<String, dynamic>> _surfaceSend(
      String method, String path, Map<String, dynamic>? body) async {
    http.Response res;
    try {
      final headers = {
        'x-pantheon-token': token,
        if (body != null) 'content-type': 'application/json',
      };
      final uri = _surfaceUri(path);
      final req = switch (method) {
        'POST' =>
          http.post(uri, headers: headers, body: jsonEncode(body ?? {})),
        _ => http.get(uri, headers: headers),
      };
      res = await req.timeout(const Duration(seconds: 20));
    } on TimeoutException {
      throw PantheonUnreachableException('Timed out reaching $baseUrl.');
    } catch (e) {
      if (e is PantheonApiException) rethrow;
      throw PantheonUnreachableException('Cannot reach $baseUrl ($e).');
    }
    if (res.statusCode == 401) throw PantheonAuthException();
    if (res.statusCode == 404) {
      throw PantheonStaleBackendException(res.statusCode, res.body);
    }
    if (res.statusCode >= 400) {
      throw PantheonApiException(res.statusCode, _surfaceError(res.body));
    }
    if (res.body.isEmpty) return {};
    try {
      final v = jsonDecode(res.body);
      return v is Map ? v.cast<String, dynamic>() : {'value': v};
    } catch (_) {
      return {};
    }
  }

  String _surfaceError(String body) {
    try {
      final v = jsonDecode(body);
      if (v is Map) {
        final err = v['error'];
        if (err is Map && err['message'] is String) return err['message'];
        if (v['message'] is String) return v['message'];
      }
    } catch (_) {}
    return body.length > 200 ? '${body.substring(0, 200)}...' : body;
  }

  /// `GET /api/models`: every selectable provider with its models,
  /// whether a key is present, and whether the list is live or catalog.
  Future<List<CatalogProvider>> modelsCatalog() async {
    final j = await _surfaceSend('GET', '/api/models', null);
    final list = j['providers'];
    final out = [
      if (list is List)
        for (final p in list)
          if (p is Map) CatalogProvider.fromJson(p.cast<String, dynamic>()),
    ].where((p) => p.id.isNotEmpty).toList();
    // Keyed providers first (they can actually run), then recommended,
    // then label. Stable enough for a picker.
    out.sort((a, b) {
      if (a.hasKey != b.hasKey) return a.hasKey ? -1 : 1;
      if (a.recommended != b.recommended) return a.recommended ? -1 : 1;
      return a.label.toLowerCase().compareTo(b.label.toLowerCase());
    });
    return out;
  }

  /// Context limit for a provider/model from the catalog, null when the
  /// backend does not know it.
  Future<int?> contextLimitFor(String provider, String model) async {
    if (provider.isEmpty || model.isEmpty) return null;
    final catalog = await modelsCatalog();
    for (final p in catalog) {
      if (p.id == provider) return p.modelById(model)?.contextLimit;
    }
    return null;
  }

  /// `GET /api/auth`: key pools (masked) + rotation policy.
  Future<({List<AuthPool> pools, String rotation})> authPools() async {
    final j = await _surfaceSend('GET', '/api/auth', null);
    final list = j['pools'];
    return (
      pools: [
        if (list is List)
          for (final p in list)
            if (p is Map) AuthPool.fromJson(p.cast<String, dynamic>()),
      ].where((p) => p.provider.isNotEmpty).toList(),
      rotation: j['rotation']?.toString() ?? 'fill_first',
    );
  }

  /// `POST /api/auth/add`: stack a key on a provider pool.
  Future<void> authAddKey(String provider, String key) async {
    await _surfaceSend(
        'POST', '/api/auth/add', {'provider': provider, 'key': key});
  }

  /// `POST /api/auth/remove`: remove one key by pool index.
  Future<void> authRemoveKey(String provider, int index) async {
    await _surfaceSend(
        'POST', '/api/auth/remove', {'provider': provider, 'index': index});
  }

  /// `POST /api/auth/policy`: fill_first | round_robin | random.
  Future<void> authSetRotation(String policy) async {
    await _surfaceSend('POST', '/api/auth/policy', {'policy': policy});
  }

  /// `POST /api/runs/:id/edit-resubmit`: rewind to [turnId] and run a
  /// new turn with [text]. Destructive to everything after that turn.
  Future<void> editResubmit(String runId, String turnId, String text) async {
    await _surfaceSend(
        'POST',
        '/api/runs/${Uri.encodeComponent(runId)}/edit-resubmit',
        {'turn_id': turnId, 'text': text});
  }

  /// `POST /api/runs/:id/continue`: continue a failed/partial turn.
  Future<void> continueTurn(String runId) async {
    await _surfaceSend(
        'POST', '/api/runs/${Uri.encodeComponent(runId)}/continue', {});
  }

  /// `POST /api/runs/:id/pin-message`: pin/unpin one message by id.
  Future<void> pinMessage(String runId, String messageId, bool pinned) async {
    await _surfaceSend(
        'POST',
        '/api/runs/${Uri.encodeComponent(runId)}/pin-message',
        {'message_id': messageId, 'pinned': pinned});
  }

  /// Fetch model ids straight from a custom endpoint's `/models` route.
  /// There is no backend route for probing an arbitrary base URL, so
  /// this goes phone-to-endpoint with the key the user just typed (the
  /// same key they are about to save on their server). Throws with a
  /// readable message on any failure; manual entry stays available.
  Future<List<CatalogModel>> fetchCustomModels({
    required String baseUrl,
    required String protocol, // openai | anthropic
    String apiKey = '',
  }) async {
    final base = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.tryParse('$base/models');
    if (uri == null || !uri.hasScheme) {
      throw const FormatException('That base URL does not parse.');
    }
    final headers = <String, String>{'accept': 'application/json'};
    if (apiKey.isNotEmpty) {
      if (protocol == 'anthropic') {
        headers['x-api-key'] = apiKey;
        headers['anthropic-version'] = '2023-06-01';
      } else {
        headers['authorization'] = 'Bearer $apiKey';
      }
    }
    http.Response res;
    try {
      res = await http.get(uri, headers: headers).timeout(
            const Duration(seconds: 15),
          );
    } on TimeoutException {
      throw const FormatException('Timed out reaching that endpoint.');
    } catch (e) {
      throw FormatException('Cannot reach that endpoint ($e).');
    }
    if (res.statusCode >= 400) {
      throw FormatException('Endpoint answered ${res.statusCode} for /models.');
    }
    return parseCustomModelList(res.body);
  }
}

/// Parse an OpenAI/Anthropic-style `/models` body into catalog models.
/// Pure, so the shapes are unit-testable.
List<CatalogModel> parseCustomModelList(String body) {
  final v = jsonDecode(body);
  final List<dynamic> items;
  if (v is Map && v['data'] is List) {
    items = v['data'] as List;
  } else if (v is Map && v['models'] is List) {
    items = v['models'] as List;
  } else if (v is List) {
    items = v;
  } else {
    throw const FormatException('No model list in that response.');
  }
  final out = <CatalogModel>[];
  for (final item in items) {
    if (item is String && item.isNotEmpty) {
      out.add(CatalogModel(id: item));
    } else if (item is Map) {
      final m = CatalogModel.fromJson(item.cast<String, dynamic>());
      if (m.id.isNotEmpty) out.add(m);
    }
  }
  if (out.isEmpty) {
    throw const FormatException('That endpoint listed no models.');
  }
  return out;
}
