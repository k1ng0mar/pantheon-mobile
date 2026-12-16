import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Global agent-profile scope: null means all agents together,
/// otherwise one named profile. Persisted across launches and
/// listened to by Home, Sessions, Tasks and approvals surfaces.
class ProfileScope {
  ProfileScope._();
  static final ProfileScope instance = ProfileScope._();

  static const _key = 'app.profile_scope';

  /// null = All agents. '__default__' = unnamed default profile.
  final ValueNotifier<String?> scope = ValueNotifier<String?>(null);
  bool _loaded = false;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final v = prefs.getString(_key);
      // Joint view is the default. A persisted Default scope from
      // earlier builds must not masquerade as the unscoped state;
      // Default stays selectable for the session.
      if (v == '__default__') {
        await prefs.remove(_key);
      } else if (v != null && v.isNotEmpty) {
        scope.value = v;
      }
    } catch (_) {}
  }

  Future<void> set(String? value) async {
    scope.value = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (value == null) {
        await prefs.remove(_key);
      } else {
        await prefs.setString(_key, value);
      }
    } catch (_) {}
  }

  String get label => switch (scope.value) {
        null => 'All agents',
        '__default__' => 'Default',
        final name => name,
      };

  /// Whether a row bound to [agent] is inside the current scope.
  bool includes(String? agent) {
    final s = scope.value;
    if (s == null) return true;
    if (s == '__default__') return agent == null || agent.isEmpty;
    return agent == s;
  }
}
