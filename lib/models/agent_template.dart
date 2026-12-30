/// An agent template from `GET /api/agent-templates`: a ready-made
/// starting point for a new `[agents.<name>]` profile.
///
/// ```json
/// {"templates":[{
///   "id": "researcher",
///   "display_name": "Researcher",
///   "description": "Digs sources, cites claims, flags weak evidence.",
///   "persona": "A careful researcher...",
///   "instructions": "Check primary sources..."
/// }]}
/// ```
///
/// The server is the source of truth; the app keeps its own bundled copy
/// for an older dashboard that 404s the route.
class AgentTemplate {
  final String id;
  final String displayName;
  final String description;

  /// SOUL.md content the new profile starts with.
  final String persona;

  /// AGENTS.md content the new profile starts with.
  final String instructions;

  const AgentTemplate({
    required this.id,
    required this.displayName,
    required this.description,
    required this.persona,
    required this.instructions,
  });

  factory AgentTemplate.fromJson(Map<String, dynamic> j) => AgentTemplate(
        id: j['id'] as String? ?? '',
        displayName: j['display_name'] as String? ?? '',
        description: j['description'] as String? ?? '',
        persona: j['persona'] as String? ?? '',
        instructions: j['instructions'] as String? ?? '',
      );
}
