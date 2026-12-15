import 'package:flutter/material.dart';

import '../theme.dart';

/// True when [text] would be cut by the collapsed approval preview.
/// Same rule the Expo approval card used: over six lines or 360 chars.
bool approvalDetailTruncatable(String text) =>
    text.split('\n').length > 6 || text.length > 360;

/// Full approval request detail, collapsed to a preview until expanded.
///
/// Approval is a decision: the full tool input must be readable before
/// granting, not cut at six lines with no way to see the rest. Callers
/// gate their grant actions on [onExpandedChanged] (grant stays inert
/// while a truncatable detail is collapsed); deny is never gated.
class ApprovalDetail extends StatefulWidget {
  const ApprovalDetail({
    super.key,
    required this.text,
    this.onExpandedChanged,
  });

  /// Tool name plus arguments, exactly as the backend sent them.
  final String text;

  /// Fires with the new expanded state whenever the toggle is tapped.
  final ValueChanged<bool>? onExpandedChanged;

  @override
  State<ApprovalDetail> createState() => _ApprovalDetailState();
}

class _ApprovalDetailState extends State<ApprovalDetail> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final truncatable = approvalDetailTruncatable(widget.text);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: P.bg,
            borderRadius: BorderRadius.circular(P.r12),
            border: Border.all(color: P.border),
          ),
          child: SelectableText(
            widget.text,
            style: PT.mono.copyWith(fontSize: 12),
            maxLines: _expanded ? null : 6,
          ),
        ),
        if (truncatable)
          Semantics(
            button: true,
            expanded: _expanded,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                setState(() => _expanded = !_expanded);
                widget.onExpandedChanged?.call(_expanded);
              },
              child: Container(
                constraints: const BoxConstraints(minHeight: 44),
                alignment: Alignment.centerLeft,
                child: Text(
                  _expanded ? 'Show less' : 'Show full request',
                  style: PT.label.copyWith(color: P.accent),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Whether grant may proceed for a detail of [text] in its current
/// expanded state: short details grant straight away, long ones only
/// once the full request has been opened.
bool approvalGrantReady(String text, bool expanded) =>
    !approvalDetailTruncatable(text) || expanded;
