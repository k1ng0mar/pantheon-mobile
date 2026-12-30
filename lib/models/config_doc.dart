/// Config document from `GET /api/config`:
/// {"path": "...", "values": {...}, "raw": "...toml..."}.
class ConfigDoc {
  final String path;
  final Map<String, dynamic> values;
  final String raw;

  ConfigDoc({required this.path, required this.values, required this.raw});

  factory ConfigDoc.fromJson(Map<String, dynamic> j) => ConfigDoc(
        path: j['path'] as String? ?? '',
        values: j['values'] is Map
            ? (j['values'] as Map).cast<String, dynamic>()
            : {},
        raw: j['raw'] as String? ?? '',
      );

  /// The `[agents]` table: agent profile declarations, name -> fields.
  Map<String, Map<String, dynamic>> get agents {
    final a = values['agents'];
    if (a is! Map) return {};
    return a.map((k, v) => MapEntry(k.toString(),
        v is Map ? v.cast<String, dynamic>() : <String, dynamic>{}));
  }

  /// The active profile selector: the top-level `agent` key, if set.
  String? get activeAgent {
    final a = values['agent'];
    return a is String && a.isNotEmpty ? a : null;
  }

  /// Declared agents plus the built-in Default profile. The runtime
  /// always has a default (anonymous) profile: a fresh install with no
  /// `[agents]` table still runs work as "Default", and declaring other
  /// agents does not remove it. It counts as an agent instead of the
  /// list ever showing an empty state. The `_default` marker keeps the
  /// UI from offering mutations the server would reject for an
  /// undeclared profile. A declared profile actually named "default"
  /// (any case) stands in for it, so it is never listed twice.
  Map<String, Map<String, dynamic>> get agentsWithDefault {
    final declared = agents;
    if (declared.keys.any((k) => k.toLowerCase() == 'default')) {
      return declared;
    }
    return {
      'Default': {'display_name': 'Default', '_default': true},
      ...declared,
    };
  }

  /// Who runs work when nothing says otherwise: the declared selector,
  /// else the built-in Default profile.
  String get effectiveActiveAgent => activeAgent ?? 'Default';
}

/// One flattened schema field from `GET /api/config/schema`:
/// {"path": "model.provider", "type": "string", "value": ..., "enum"?}.
class ConfigField {
  final String path;
  final String type;
  final dynamic value;
  final dynamic defaultValue;
  final String? description;
  final bool set;
  final List<String>? enumValues;

  ConfigField({
    required this.path,
    required this.type,
    this.value,
    this.defaultValue,
    this.description,
    this.set = false,
    this.enumValues,
  });

  factory ConfigField.fromJson(Map<String, dynamic> j) => ConfigField(
        path: j['path'] as String? ?? '',
        type: j['type'] as String? ?? 'unknown',
        value: j['value'],
        defaultValue: j['default'],
        description: j['description'] as String?,
        set: j['set'] == true,
        enumValues: (j['enum'] as List?)?.map((e) => e.toString()).toList(),
      );
}

/// A model slot: the default `[model]` table or an auxiliary table
/// (`[judge]`, `[embeddings]`, ...) that pins provider/model.
class ModelSlot {
  final String section; // e.g. "model", "judge"
  final String title; // display label
  final String? provider;
  final String? model;
  final String? apiKeyEnv;

  ModelSlot({
    required this.section,
    required this.title,
    this.provider,
    this.model,
    this.apiKeyEnv,
  });
}
