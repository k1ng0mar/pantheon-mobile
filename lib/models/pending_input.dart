/// One quick-pick option on a clarification question.
///
/// The dashboard sends plain strings today (`ask_user` options are
/// `Vec<String>` server-side). Object options
/// (`{label, description, recommended}`) parse too, so a backend that
/// starts marking a recommendation renders it without an app update.
/// The app never invents a recommendation the backend did not send,
/// and a recommended option is never pre-selected.
class ClarifyOption {
  final String label;
  final String? description;
  final bool recommended;

  const ClarifyOption({
    required this.label,
    this.description,
    this.recommended = false,
  });

  factory ClarifyOption.fromJson(dynamic raw) {
    if (raw is Map) {
      final label =
          (raw['label'] ?? raw['value'] ?? raw['text'] ?? '').toString();
      final description = raw['description']?.toString();
      return ClarifyOption(
        label: label,
        description:
            (description == null || description.isEmpty) ? null : description,
        recommended: raw['recommended'] == true,
      );
    }
    return ClarifyOption(label: raw.toString());
  }
}

/// A parked `ask_user` question: one entry of `pending_inputs` on the
/// run detail (the legacy `pending_input` object is its first entry).
/// {call_id, question, options}.
class PendingInput {
  final String callId;
  final String question;
  final List<ClarifyOption> options;

  PendingInput({
    required this.callId,
    required this.question,
    this.options = const [],
  });

  factory PendingInput.fromJson(Map<String, dynamic> j) => PendingInput(
        callId: j['call_id'] as String? ?? '',
        question: j['question'] as String? ?? '',
        options: (j['options'] as List?)
                ?.map(ClarifyOption.fromJson)
                .where((o) => o.label.isNotEmpty)
                .toList() ??
            [],
      );
}
