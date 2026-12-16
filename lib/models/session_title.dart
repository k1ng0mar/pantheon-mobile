/// Human title for a session row. Backend swarm children arrive as
/// "swarm sw_1795... · Code Reviewer"; the raw id never reaches UI.
String readableSessionTitle(String title, {String id = ''}) {
  var t = title.trim();
  final swarm =
      RegExp(r'^swarm\s+sw_[A-Za-z0-9_-]+\s*(?:·|-)?\s*(.*)$').firstMatch(t);
  if (swarm != null) {
    final rest = swarm.group(1)?.trim() ?? '';
    return rest.isEmpty ? 'Team session' : 'Team session · $rest';
  }
  if (t.startsWith('sw_')) return 'Team session';
  if (t.isEmpty || t.startsWith('session_') || t == id) {
    return id.startsWith('sw_') ? 'Team session' : 'New session';
  }
  // Strip any embedded swarm id, keep the readable remainder.
  t = t.replaceAll(RegExp(r'\bsw_[A-Za-z0-9_-]+\b\s*(?:·|-)?\s*'), '').trim();
  return t.isEmpty ? 'Team session' : t;
}
