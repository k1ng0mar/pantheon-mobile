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
    // Design 07: the request itself is plain mono text on the card, no
    // nested box. Expanding animates the height so the buttons below
    // slide instead of jumping (storyboard frame 88).
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AnimatedSize(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topLeft,
          child: SelectableText(
            widget.text,
            style: PT.mono.copyWith(fontSize: 12.5, height: 1.5),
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
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _expanded ? 'Show less' : 'Show full request',
                      style: PT.label.copyWith(
                          color: P.accent, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(width: 4),
                    AnimatedRotation(
                      turns: _expanded ? 0.5 : 0,
                      duration: const Duration(milliseconds: 200),
                      child: Icon(Icons.expand_more_rounded,
                          size: 18, color: P.accent),
                    ),
                  ],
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
