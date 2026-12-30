/// Design studios from `GET /api/design` (the dashboard's read-only view
/// of `design.db`): each studio with the artboards under it, the newest
/// version behind each artboard, and the gate's last word.
///
/// ```json
/// {"studios":[{"id":1,"root":"...","name":"...","artifact_type":"website",
///   "brief":"...","system":"...","outstanding":0,
///   "artboards":[{"name":"home","versions":3,"latest":3,"updated_ms":0,
///     "gate":{"verdict":"pass","must":1,"version":3,"ts_ms":0},
///     "state":"pass"}]}],
///  "totals":{...}}
/// ```
library;

/// The gate's last verdict on one artboard version.
class DesignGate {
  final String verdict;
  final int must;
  final int version;
  final int tsMs;

  const DesignGate({
    required this.verdict,
    this.must = 0,
    this.version = 0,
    this.tsMs = 0,
  });

  factory DesignGate.fromJson(Map<String, dynamic> j) => DesignGate(
        verdict: j['verdict'] as String? ?? '',
        must: (j['must'] as num?)?.toInt() ?? 0,
        version: (j['version'] as num?)?.toInt() ?? 0,
        tsMs: (j['ts_ms'] as num?)?.toInt() ?? 0,
      );
}

/// One artboard (a screen, a page, a deck slide) inside a studio.
class DesignArtboard {
  final String name;
  final int versions;
  final int latest;
  final int updatedMs;
  final DesignGate? gate;

  /// `pass` | `failing` | `stale` | `ungated`, as the server computed it.
  final String state;

  const DesignArtboard({
    required this.name,
    this.versions = 0,
    this.latest = 0,
    this.updatedMs = 0,
    this.gate,
    this.state = 'ungated',
  });

  factory DesignArtboard.fromJson(Map<String, dynamic> j) {
    final g = j['gate'];
    return DesignArtboard(
      name: j['name'] as String? ?? '',
      versions: (j['versions'] as num?)?.toInt() ?? 0,
      latest: (j['latest'] as num?)?.toInt() ?? 0,
      updatedMs: (j['updated_ms'] as num?)?.toInt() ?? 0,
      gate: g is Map ? DesignGate.fromJson(g.cast<String, dynamic>()) : null,
      state: j['state'] as String? ?? 'ungated',
    );
  }

  String get stateLabel => switch (state) {
        'pass' => 'Passed',
        'failing' => 'Failing',
        'stale' => 'Stale',
        'ungated' => 'Ungated',
        _ => state,
      };
}

/// One design studio: a named piece of work (a website, a deck, a phone
/// app) with the artboards built for it.
class DesignStudio {
  final int id;
  final String root;
  final String name;
  final String artifactType;
  final String brief;
  final String system;
  final List<DesignArtboard> artboards;

  /// Artboards whose gate is ungated, stale or failing.
  final int outstanding;

  const DesignStudio({
    required this.id,
    this.root = '',
    this.name = '',
    this.artifactType = '',
    this.brief = '',
    this.system = '',
    this.artboards = const [],
    this.outstanding = 0,
  });

  factory DesignStudio.fromJson(Map<String, dynamic> j) => DesignStudio(
        id: (j['id'] as num?)?.toInt() ?? 0,
        root: j['root'] as String? ?? '',
        name: j['name'] as String? ?? '',
        artifactType: j['artifact_type'] as String? ?? '',
        brief: j['brief'] as String? ?? '',
        system: j['system'] as String? ?? '',
        artboards: ((j['artboards'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => DesignArtboard.fromJson(e.cast<String, dynamic>()))
            .toList(),
        outstanding: (j['outstanding'] as num?)?.toInt() ?? 0,
      );
}
